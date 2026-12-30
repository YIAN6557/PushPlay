// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit

#if T3_CHECK
try MainActor.assumeIsolated { try runChecks() }
#elseif T3_STUB
// 独立替身只跑内存里的模拟流程，不注册快捷键，不接触资料库或声音。
try MainActor.assumeIsolated { try smokeTest() }
#else
MainActor.assumeIsolated {
    let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PushPlay")
    let instance = InstanceLock()
    guard instance.acquire(in: directory) else { exit(0) }
    let root = Bundle.main.resourceURL!
    let stage = Stage(root: root)
    let audio = MusicAudio { [weak stage] pulse in stage?.receive(pulse) }
    let delegate = App(stage: stage, music: Music(resources: root), audio: audio,
                       appearance: Appearance(), store: directory.appendingPathComponent("library.json"))
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime((delegate, instance)) { app.run() }
}
#endif
