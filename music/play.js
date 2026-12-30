// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
// 在下达播放前记住实际歌单和曲目。随机和循环都沿用「音乐」的设置。
function run(argv) {
  const M = Application('Music');
  if (!M.running()) return 'launch';
  const playlist = argv[0];
  const matches = M.playlists.whose({ persistentID: playlist });
  if (!matches.length) return 'removed';
  const p = matches[0];
  if (p.persistentID() !== playlist || !p.tracks.length) return 'removed';
  const tracks = p.tracks.persistentID().filter(id => typeof id === 'string' && /^[0-9a-f]{1,32}$/i.test(id));
  if (!tracks.length || p.persistentID() !== playlist) return 'removed';
  if (!permitted()) return 'cancelled';
  p.play();
  return JSON.stringify({ playlist, tracks });
}


// 只读准备结束，向父进程要一次许可。管道关闭或未收到许可就不播放。
function permitted() {
  ObjC.import('Foundation');
  $.NSFileHandle.fileHandleWithStandardOutput.writeData($('>').dataUsingEncoding($.NSUTF8StringEncoding));
  const data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
  return ObjC.unwrap($.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding)) === '1';
}
