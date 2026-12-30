// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation

func interfaceLanguage(_ tag: String) -> String {
    tag.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first == "zh" ? "zh" : "en"
}

let language = interfaceLanguage(Locale.preferredLanguages.first ?? "")
// 菜单、舞台和构建时写入的权限文字共用一份表。
let phrases: [String: (zh: String, en: String)] = [
    "person_raccoon": ("浣熊", "Raccoon"),
    "characters": ("角色", "Character"),
    "festival": ("新春版", "Lunar New Year"),
    "previous": ("上一首", "Previous Track"),
    "next": ("下一首", "Next Track"),
    "playPause": ("播放或暂停", "Play or Pause"),
    "summon": ("叫出或收回音乐车", "Show or Hide Cart"),
    "dismiss": ("收起音乐车", "Hide Cart"),
    "refresh": ("刷新资料库", "Refresh Library"),
    "audioSettings": ("音乐律动设置…", "Audio Settings…"),
    "audioSettingsTip": ("允许在本机听取「音乐」的节拍，让车灯和浣熊跟着动", "Allow audio access to sync the lights and movement."),
    "login": ("登录时打开", "Open at Login"),
    "loginTip": ("在系统设置里允许 PushPlay 登录时打开", "Allow PushPlay to open at login in System Settings."),
    "loginFailed": ("没能更改登录项", "Login change failed."),
    "about": ("关于 PushPlay", "About PushPlay"),
    "aboutIntro": ("选一盘磁带，用「音乐」播放歌单或专辑。", "Pick a tape to play a playlist or album in Music."),
    "quit": ("退出 PushPlay", "Quit PushPlay"),
    "NSAppleEventsUsageDescription": ("PushPlay 读取「音乐」里的歌单、专辑、封面、播放记录和喜爱标记，在本机选带并控制播放。播放专辑时会更新专用的 PushPlay 歌单。", "PushPlay reads playlists, albums, artwork, play history and favorites from Music to rank tapes on this Mac and control playback. It updates its own PushPlay playlist to play albums."),
    "NSAudioCaptureUsageDescription": ("PushPlay 只在本机分析「音乐」的播放声音，让车灯和浣熊跟上节拍。不录音、不上传声音。", "PushPlay analyzes Music audio on this Mac only to sync the lights and raccoon to the beat. Audio is never recorded or uploaded."),
    // 旧版中英文标记都要认，不能凭名字清空歌单。
    "playlistMark": ("PushPlay 软件换专辑用的歌单，里面的歌会自动更换", "PushPlay replaces the songs in this playlist when you play an album."),
    "reading": ("正在读资料库", "Reading library…"),
    "loading": ("载入中", "Loading…"),
    "greeting": ("新年快乐", "Happy New Year!"),
    "songs": ("# 首", "# songs"),
    "oneSong": ("1 首", "1 song"),
    "unknown": ("未命名", "Untitled"),
    "empty": ("资料库为空，试试登录或加歌", "Sign in or add songs."),
    "emptyShelf": ("还没有磁带", "No tapes yet"),
    "noTapes": ("建个歌单，或加一张专辑吧", "Add a playlist or album."),
    "starting": ("正在打开「音乐」", "Opening Music…"),
    "openToRead": ("打开「音乐」即可选带", "Open Music to see tapes."),
    "missing": ("没找到「音乐」，请检查安装", "Music wasn’t found."),
    "launch": ("没能打开「音乐」", "Music didn’t open."),
    "denied": ("请允许 PushPlay 控制「音乐」", "Allow control of Music."),
    "listenDenied": ("允许访问声音，浣熊就能跟上节拍", "Allow audio for beat sync."),
    "audioLost": ("没接上声音，暂时无法跟拍", "Can’t hear Music yet."),
    "offline": ("网络断开了，还能听本地歌曲", "Offline. Try downloads."),
    "readFailed": ("没读到资料库", "Couldn’t read your library."),
    "timeout": ("这盘载入超时了", "Loading timed out."),
    "readTimeout": ("等了太久，没读到资料库", "Library timed out."),
    "removed": ("这盘已经空了或被移除了", "Tape empty or missing."),
    "ambiguous": ("有多个专用歌单，请将多余的改名", "Rename extra PushPlay lists."),
    "edited": ("专用歌单被改过，已保留", "Playlist changed. Kept it."),
    "tooLarge": ("资料库过大，无法读取", "Library too large."),
    "clearArt": ("清除封面缓存", "Clear Artwork Cache"),
    "failed": ("这盘放不了，请检查登录", "Can’t play. Try signing in."),
    "controlFailed": ("没能控制「音乐」", "Can’t control playback."),
    "slow": ("还在载入中…", "Still loading…"),
    "finished": ("这盘放完了", "Tape finished."),
    "external": ("已切到「音乐」里选的歌", "Switched to Music."),
    "shortcuts": ("# 不可用，请用菜单栏", "# in use. Try the menu."),
    "stageFailed": ("音乐车没能打开，点一下重试", "Click to reload the cart."),
    "settingsFailed": ("没能打开系统设置", "Settings didn’t open."),
    "open": ("打开音乐", "Open Music"),
    "again": ("重试", "Retry"),
    "settings": ("去设置", "Settings"),
    "ok": ("好", "OK"),
    "choose": ("换一盘", "Pick a tape"),
    "check": ("检查网络", "Network"),
    "reload": ("刷新", "Refresh")
]

func L(_ key: String) -> String {
    guard let text = phrases[key] else { return key }
    return language == "zh" ? text.zh : text.en
}

let playlistMarks: [String] = {
    let text = phrases["playlistMark"]!
    return language == "zh" ? [text.zh, text.en] : [text.en, text.zh]
}()

#if LOCALIZE
// 仅构建时执行。系统找不到对应翻译时用英文。
private let writePermissions: Void = try {
    let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let descriptions = phrases.filter { $0.key.hasSuffix("UsageDescription") }
    for tag in ["en", "zh-Hans", "zh-Hant"] {
        let folder = root.appendingPathComponent(tag + ".lproj")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let table = descriptions.mapValues { tag == "en" ? $0.en : $0.zh }
        let data = try PropertyListSerialization.data(fromPropertyList: table, format: .xml, options: 0)
        try data.write(to: folder.appendingPathComponent("InfoPlist.strings"))
    }
}()
#endif
