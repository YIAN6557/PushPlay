// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation

// 同一个资料库只登记一个歌单。改写期间临时保留改写前、后的曲目编号和顺序。
enum MusicAlbum: Sendable {
    private static func valid(_ id: String) -> Bool {
        Music.valid("pl-" + id)
    }

    private static func ids(_ text: String) -> [String] {
        text.isEmpty ? [] : text.components(separatedBy: ",")
    }

    private struct Snapshot {
        let library: String, tracks: [String]
        var playlists = [String: [String]]()

        init?(_ text: String) {
            let fields = text.components(separatedBy: "|")
            guard fields.count == 4, valid(fields[0]) else { return nil }
            library = fields[0]
            tracks = ids(fields[3])
            guard !tracks.isEmpty, tracks.allSatisfy(valid) else { return nil }
            if fields[1].isEmpty && fields[2].isEmpty { return }
            let targets = ids(fields[1]), previous = fields[2].components(separatedBy: ":")
            guard targets.count == previous.count else { return nil }
            for (id, list) in zip(targets, previous) {
                let old = ids(list)
                guard valid(id), old.allSatisfy(valid), playlists[id] == nil || playlists[id] == old else { return nil }
                playlists[id] = old
            }
        }
    }

    private struct Registration {
        let target: String
        var pending: Snapshot?

        init(_ file: URL, library: String) throws {
            guard FileManager.default.fileExists(atPath: file.path) else { target = ""; return }
            let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
                  info.st_nlink == 1, info.st_size <= MusicScripts.limit,
                  let data = try handle.readToEnd(), let text = String(data: data, encoding: .utf8) else {
                throw CocoaError(.fileReadUnknown)
            }
            let fields = text.components(separatedBy: "|")
            guard fields.count >= 2, fields[0] == library, valid(fields[1]) else { throw CocoaError(.fileReadCorruptFile) }
            target = fields[1]
            if fields.count != 2 {
                guard let record = Snapshot(text) else { throw CocoaError(.fileReadCorruptFile) }
                pending = record
            }
        }

        func canReplace(_ id: String, _ tracks: [String]) -> Bool {
            guard id == target, let pending else { return true }
            // 上次可能没开始、只写了一部分，或写完未收到回执。手动改过的顺序不覆盖。
            return tracks == pending.playlists[id] || pending.tracks.starts(with: tracks)
        }
    }

    private static func save(_ text: String, to file: URL) throws {
        let temp = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close(); try? FileManager.default.removeItem(at: temp) }
        try handle.write(contentsOf: Data(text.utf8))
        try handle.synchronize()
        guard rename(temp.path, file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    static func prepare(id: String, marks: [String], scripts: URL, runner: MusicScripts,
                        token: Int, directory: URL) -> MusicScripts.Result {
        let failure = ("failed", false)
        guard marks.count == 2, !marks.contains(""), id.hasPrefix("al-"), Music.valid(id) else { return failure }
        let args = [scripts.appendingPathComponent("album.applescript").path, id] + marks
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            // 由写入进程继承锁。即便主程序超时退出，重开也不会同时改写。
            let fd = open(directory.appendingPathComponent("album.lock").path,
                          O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | O_EXLOCK, 0o600)
            guard fd >= 0 else { return errno == EWOULDBLOCK ? ("timeout", false) : failure }
            let lock = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? lock.close() }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_uid == getuid(), info.st_nlink == 1 else { return failure }
            let read = runner.run(args + ["prepare"], timeout: 20, kind: .prepare, revision: token)
            guard read.ok else { return read }
            guard runner.selection == token else { return ("cancelled", false) }
            guard let plan = Snapshot(read.out), plan.tracks.contains(String(id.dropFirst(3))) else { return failure }
            let file = directory.appendingPathComponent("album-" + plan.library + ".txt")
            let known = try Registration(file, library: plan.library)
            let target: String
            if plan.playlists.isEmpty {
                let created = runner.run(args + ["create", plan.library], timeout: 5, kind: .write,
                                         revision: token, lockedInput: lock)
                guard created.ok else { return created }
                guard valid(created.out) else { return failure }
                target = created.out
            } else if plan.playlists.count == 1, let only = plan.playlists.keys.first {
                target = only
            } else if plan.playlists[known.target] != nil {
                target = known.target
            } else { return ("ambiguous", false) }
            let old = plan.playlists[target] ?? []
            guard known.canReplace(target, old) else { return ("edited", false) }

            let record = plan.library + "|" + target
            try save(record + "|" + old.joined(separator: ",") + "|" + plan.tracks.joined(separator: ","), to: file)
            let written = runner.run(args + ["write", file.path], timeout: 20, kind: .write,
                                     revision: token, lockedInput: lock)
            guard written.ok else { return written }
            guard written.out == target else { return failure }
            try save(record, to: file)
            return written
        } catch { return failure }
    }
}
