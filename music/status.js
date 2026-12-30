// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
// 查状态不唤醒「音乐」。退出前核对两轮，中途换盘或缺字段就放弃。
function run(argv) {
  const M = Application('Music');
  function read(get) {
    try { return get(); }
    catch (e) {
      if ([-1743, -1744, -1712].includes(e.errorNumber)) throw e;
    }
  }
  function snapshot() {
    const info = { state: M.running() ? M.playerState() : 'stopped' };
    if (!argv.length && ['fastForwarding', 'fast forwarding', 'rewinding'].includes(info.state)) info.state = 'playing';
    if (info.state === 'playing' || info.state === 'paused') {
      info.playlist = read(() => M.currentPlaylist.persistentID());
      info.track = read(() => M.currentTrack.persistentID());
    }
    return info;
  }
  function matches(info) {
    return info.state === 'playing' && info.playlist && info.track &&
      info.playlist === argv[0] && info.track === argv[1];
  }
  const info = snapshot();
  if (argv.length === 2 && matches(info) && matches(snapshot()) &&
      M.running() && M.playerState() === 'playing' &&
      read(() => M.currentTrack.persistentID()) === argv[1] &&
      read(() => M.currentPlaylist.persistentID()) === argv[0]) {
    M.stop();
  } else if (!argv.length && (info.state === 'playing' || info.state === 'paused')) {
    info.title = read(() => M.currentTrack.name());
    info.artist = read(() => M.currentTrack.artist());
    info.position = read(() => M.playerPosition()) || 0;
  }
  return JSON.stringify(info);
}
