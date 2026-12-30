// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import Synchronization

// 两条管道独立排空。超限后只丢内容，不能堵住子进程。
private final class ScriptOutput: Sendable {
    let pipe = Pipe()
    private let result = Mutex((data: Data(), overflow: false, failed: false))

    func read(_ group: DispatchGroup, limit: Int, ready: (@Sendable () -> Void)? = nil) {
        DispatchQueue.global().async(group: group) { [self] in
            let file = pipe.fileHandleForReading
            var data = Data(), overflow = false, failed = false
            do {
                if let ready, let first = try file.read(upToCount: 1) {
                    if first == Data(">".utf8) { ready() } else { data.append(first) }
                }
                while let block = try file.read(upToCount: 65536), !block.isEmpty {
                    if data.count + block.count <= limit + 1 && !overflow { data.append(block) }
                    else { overflow = true }
                }
            } catch { failed = true }
            // osascript 自动补的换行不算入 JSON 字节数。
            if data.last == 10 { data.removeLast() }
            result.withLock { $0 = (data, overflow || data.count > limit, failed) }
        }
    }

    var overflow: Bool { result.withLock { $0.overflow } }
    var failed: Bool { result.withLock { $0.failed } }
    var text: String { result.withLock { String(decoding: $0.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) } }
}

final class MusicScripts: Sendable {
    enum Kind { case read, shelf, status, prepare, write, play, sent, ending }
    typealias Result = (out: String, ok: Bool)
    static let limit = 32 * 1024 * 1024
    private struct State {
        var running: [Process: Kind] = [:]
        var revision = 0, shelf = 0, closing = false, closed = false
    }
    private let state = Mutex(State())
    private let tool: URL

    init(tool: URL = URL(fileURLWithPath: "/usr/bin/osascript")) { self.tool = tool }
    var selection: Int { state.withLock { $0.revision } }
    var shelf: Int { state.withLock { $0.shelf } }

    func cancelShelf() {
        state.withLock { s in
            s.shelf += 1
            for (p, k) in s.running where k == .shelf && p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
    }

    // 已开始的改写必须收尾，已获准的播放要先收回执。
    @discardableResult func change() -> Int {
        state.withLock { s in
            s.revision += 1
            for (p, k) in s.running where [.prepare, .status, .play].contains(k) && p.isRunning {
                kill(p.processIdentifier, SIGKILL)
            }
            return s.revision
        }
    }

    func close(final: Bool) {
        state.withLock { s in
            s.closing = true; s.closed = s.closed || final
            for (p, k) in s.running where p.isRunning && k != .write {
                if !final && k == .ending { continue }
                if !final && k == .sent {
                    // 三秒预算中留下约一秒给复核和停歌。
                    DispatchQueue.global().asyncAfter(deadline: .now() + 1.7) {
                        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
                    }
                } else { kill(p.processIdentifier, SIGKILL) }
            }
        }
    }

    static func reason(_ error: String, selection: Bool) -> String {
        if error.contains("-1743") || error.contains("-1744") { return "denied" }
        if error.contains("-1712") { return "timeout" }
        if selection && (error.contains("-1728") || error.contains("-1719")) { return "removed" }
        return "failed"
    }

    private func start(_ p: Process, kind: Kind, revision: Int?) throws -> Bool {
        try state.withLock { s in
            let current = kind == .shelf ? s.shelf : s.revision
            guard !s.closed, (!s.closing || kind == .ending), revision == nil || revision == current else { return false }
            try p.run()
            s.running[p] = kind
            return true
        }
    }

    // 脚本查完歌单后才请求放行，退出和换盘与这一步互斥。
    private func permit(_ p: Process, _ file: FileHandle, _ token: Int?) {
        defer { try? file.close() }
        state.withLock { s in
            guard !s.closing, token == s.revision, s.running[p] == .play, p.isRunning else { return }
            do {
                try file.write(contentsOf: Data("1".utf8))
                s.running[p] = .sent
            } catch { return }
        }
    }

    func run(_ args: [String], timeout: TimeInterval, kind: Kind = .read, revision id: Int? = nil,
             input: Data? = nil, lockedInput: FileHandle? = nil) -> Result {
        let p = Process(), output = ScriptOutput(), error = ScriptOutput()
        let finished = DispatchSemaphore(value: 0), readers = DispatchGroup()
        p.executableURL = tool
        p.arguments = args
        p.standardOutput = output.pipe; p.standardError = error.pipe
        var ready: (@Sendable () -> Void)?
        if kind == .play {
            let channel = Pipe(), file = channel.fileHandleForWriting
            guard fcntl(file.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { return ("failed", false) }
            p.standardInput = channel
            ready = { [self] in permit(p, file, id) }
        } else if let lockedInput { p.standardInput = lockedInput }
        else if let input {
            guard input.count <= 8192 else { return ("failed", false) }
            let pipe = Pipe()
            do {
                try pipe.fileHandleForWriting.write(contentsOf: input)
                try pipe.fileHandleForWriting.close()
            } catch { return ("failed", false) }
            p.standardInput = pipe.fileHandleForReading
        } else { p.standardInput = FileHandle.nullDevice }
        p.terminationHandler = { _ in finished.signal() }
        do {
            guard try start(p, kind: kind, revision: id) else { return ("cancelled", false) }
        } catch { return ("failed", false) }
        defer { _ = state.withLock { $0.running.removeValue(forKey: p) } }
        output.read(readers, limit: Self.limit, ready: ready)
        error.read(readers, limit: 64 * 1024)
        let timedOut = finished.wait(timeout: .now() + timeout) == .timedOut
        // 写入超时只结束等待。子进程继承了文件锁，管道读者继续排空回执。
        if timedOut && kind == .write { return ("timeout", false) }
        if timedOut && p.isRunning {
            p.terminate()
            if finished.wait(timeout: .now() + 0.12) == .timedOut && p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
        guard readers.wait(timeout: .now() + 0.25) == .success, !timedOut else { return ("timeout", false) }
        guard p.terminationReason == .exit else { return ("cancelled", false) }
        guard p.terminationStatus == 0 else {
            return (Self.reason(error.text, selection: [.play, .prepare, .write].contains(kind)), false)
        }
        if output.overflow { return ("tooLarge", false) }
        guard !output.failed else { return ("failed", false) }
        let text = output.text
        if ["removed", "launch", "failed", "timeout", "denied", "cancelled", "ambiguous", "edited", "tooLarge"].contains(text) {
            return (text, false)
        }
        if kind == .play && !state.withLock({ $0.running[p] == .sent }) { return ("failed", false) }
        return (text, true)
    }
}
