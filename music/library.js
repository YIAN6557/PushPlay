// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
const dayMS = 86400000;
const validID = id => typeof id === 'string' && /^[0-9a-f]{1,32}$/i.test(id);

// 有播放记录时，次数按对数增长，15 次封顶。保留 45% 底分，另外 55% 每 60 天减半。
// 未听新歌前三天给 0.23，之后每周减半。喜爱另加 0.12。
function songScore(song, now) {
  const { plays, last, added, liked } = song;
  const decay = (time, days, grace = 0) =>
    time ? Math.pow(0.5, Math.max(0, (now - time) / dayMS - grace) / days) : 0;
  const frequency = Math.min(1, Math.log2(1 + plays) / 4);
  const heard = (0.1 + 0.9 * frequency) * (0.45 + 0.55 * decay(last, 60));
  return (plays || last ? heard : 0.23 * decay(added, 7, 3)) + (liked ? 0.12 : 0);
}

// 每首歌的热度分给专辑和歌单各一半。进了多张歌单再均分，重复收录不会多算。
// 用均值和最高分，单曲不吃亏。选盘只加少量分，约两次就封顶。
function tapeScore(tape, picks, now) {
  let total = 0, peak = 0, selected = 0;
  for (const song of tape.songs) {
    const share = 0.5 * songScore(song, now) / (tape.kind === 'playlist' ? song.lists : 1);
    total += share;
    peak = Math.max(peak, share);
  }
  for (const time of picks) selected += Math.pow(0.5, (now - time) / (7 * dayMS));
  const score = 0.7 * total / Math.max(1, tape.songs.length) + 0.3 * peak +
    (tape.favorite ? 0.09 : 0) + (tape.subscription ? 0.07 : 0) + 0.02 * Math.min(2, selected);
  // 消除长专辑求和的浮点误差，让同热度的单曲和多曲稳定并列。
  return Math.round(score * 1e9) / 1e9;
}

function rankShelf(lists, albums, picks, now, report) {
  let history = false;
  for (const tape of lists.concat(albums)) {
    const times = Array.isArray(picks[tape.id]) ? picks[tape.id].filter(t =>
      Number.isFinite(t) && t <= now && t >= now - 90 * dayMS) : [];
    let plays = 0, last = 0, liked = 0;
    tape.added = 0;
    for (const song of tape.songs) {
      plays += song.plays;
      last = Math.max(last, song.last);
      tape.added = Math.max(tape.added, song.added);
      if (song.liked) liked++;
    }
    if (plays || last || times.length) history = true;
    tape.score = tapeScore(tape, times, now);
    if (report) {
      const source = tape.kind === 'album' ? '专辑' : tape.subscription ? '订阅歌单' : '资料库歌单';
      const recent = last ? '，最近播放距今 ' + Math.floor((now - last) / dayMS) + ' 天' : '，无有效播放日期';
      tape.reason = source + (tape.favorite ? '（' + tape.favorite + '）' : '') + '，' + tape.songs.length +
        ' 首去重曲目共播 ' + plays + ' 次' + recent + '，喜爱 ' + liked + ' 首，选过 ' + times.length + ' 次';
    }
  }
  // 没有播放记录时沿用「音乐」的歌单顺序，专辑按最近加入排。同分保留原顺序。
  if (history) lists.sort((a, b) => b.score - a.score);
  albums.sort((a, b) => (history && b.score - a.score) || b.added - a.added);
  const items = [];
  let p = 0, a = 0;
  while (p < lists.length || a < albums.length) {
    const n = Math.min(lists.length - p, Math.max(3, 6 - (albums.length - a)));
    items.push(...lists.slice(p, p + n), ...albums.slice(a, a + 6 - n));
    p += n; a += 6 - n;
  }
  return items.map(({ songs, favorite, subscription, score, added, ...item }) => {
    if (report) item.reason += history ? '，得分 ' + score.toFixed(3) :
      item.kind === 'album' ? '，按加入时间排' : '，按资料库顺序排';
    return item;
  });
}

// 真实选盘记录只走标准输入，避免随进程参数显示。
function pickHistory(argv) {
  let text = argv[3];
  if (text === undefined && argv[2] === 'read') {
    ObjC.import('Foundation');
    const data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
    text = ObjC.unwrap($.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding));
  }
  try { return JSON.parse(text || '{}') || {}; }
  catch (_) { return {}; }
}

const changed = {}, closed = {};
function column(source, key, size) {
  if (!source[key] && ['mediaKind', 'playedCount', 'playedDate', 'favorited', 'duration'].includes(key)) return [];
  const col = source[key]();
  if (!Array.isArray(col) || (size !== undefined && col.length !== size)) throw changed;
  return col;
}

// 单看总数发现不了调序。紧接着名称和艺人列核对，防止下一列读取时顺序又恢复。
function checkOrder(source, ids) {
  const current = column(source, 'persistentID', ids.length);
  if (current.some((id, i) => id !== ids[i])) throw changed;
}

class ShelfReader {
  constructor(music) {
    this.music = music;
    this.now = Date.now();
    this.songs = new Map();
    this.albums = new Map();
  }

  alive() { if (!this.music.running()) throw closed; }

  // 轻查不读曲目列。小库多看一列歌单时长，能认出空歌单加歌。
  snapshot(probe = false) {
    const music = this.music;
    const P = music.playlists, ids = column(P, 'persistentID'), names = column(P, 'name', ids.length);
    if (!probe) checkOrder(P, ids);
    const T = music.libraryPlaylists.length ? music.libraryPlaylists[0].tracks : null;
    const count = T ? T.length : 0;
    const durations = ids.length <= 12 && count < 3000 ? column(P, 'duration', ids.length) : [];
    let hash = 0;
    const text = JSON.stringify([ids, names, durations]);
    for (let i = 0; i < text.length; i++) hash = (Math.imul(hash, 31) + text.charCodeAt(i)) >>> 0;
    return { P, T, ids, names, count, text, signature: count + '/' + ids.length + '/' + hash };
  }

  // 歌单只取编号，遇到未存进主库的歌才另取统计列。
  load(T, ids, library) {
    const { songs, albums, now } = this;
    const date = d => d instanceof Date && d > 0 && d <= now ? d.getTime() : 0;
    const read = key => column(T, key, ids.length);
    const media = read('mediaKind'), plays = read('playedCount'), last = read('playedDate');
    this.alive();
    const liked = read('favorited'), added = read('dateAdded');
    const names = library && read('album');
    if (library) checkOrder(T, ids);
    const artists = library && read('albumArtist');
    if (library) checkOrder(T, ids);
    const singers = library && read('artist');
    checkOrder(T, ids);
    for (let i = 0; i < ids.length; i++) {
      const id = ids[i];
      if (!validID(id) || songs.has(id)) continue;
      if (media[i] && !['song', 'musicVideo', 'music video'].includes(media[i])) {
        songs.set(id, null);
        continue;
      }
      const song = { plays: Number.isFinite(plays[i]) && plays[i] > 0 ? plays[i] : 0,
        last: date(last[i]), added: date(added[i]), liked: !!liked[i], lists: 0 };
      songs.set(id, song);
      if (!library || !names[i]) continue;
      // 与装盘脚本同一分组规则。无专辑艺人时按演唱者分开。
      const who = artists[i] || singers[i] || '', key = JSON.stringify([names[i], artists[i] || '', who]);
      if (!albums.has(key)) albums.set(key, {
        id: 'al-' + id, kind: 'album', name: names[i], artist: who, songs: [],
      });
      albums.get(key).songs.push(song);
    }
  }

  playlists({ P, ids, names }, marks) {
    const kinds = column(P, 'specialKind', ids.length), cls = column(P, 'class', ids.length);
    const favorite = column(P, 'favorited', ids.length);
    checkOrder(P, ids);
    const seen = new Set(), lists = [];
    for (let i = 0; i < ids.length; i++) {
      if (kinds[i] !== 'none' || !/^(user|subscription)Playlist$/.test(cls[i]) || !validID(ids[i])) continue;
      if (seen.has(ids[i])) continue;
      seen.add(ids[i]);
      this.alive();
      // 曲目和专用标记按编号读取，不能再按先前的行号找歌单。
      const matches = P.whose({ persistentID: ids[i] });
      if (matches.length !== 1) throw changed;
      const p = matches[0];
      if (p.persistentID() !== ids[i]) throw changed;
      if (names[i] === 'PushPlay' && marks.includes(p.description())) continue;
      const group = p.tracks, members = [];
      const keys = group.persistentID ? column(group, 'persistentID') : null;
      const size = keys ? keys.length : group.length;
      if (!size) continue;
      if (keys) {
        if (keys.some(id => validID(id) && !this.songs.has(id))) this.load(group, keys, false);
        for (const id of new Set(keys)) {
          const song = this.songs.get(id);
          if (song) { song.lists++; members.push(song); }
        }
        if (!members.length) continue;
      }
      // 没有标记时兼顾默认名。同名歌单也只加分，不改变读取与播放方式。
      const favoriteName = /^(?:喜爱(的)?歌曲|喜愛(的)?歌曲|最愛的歌曲|Favou?rite Songs)$/i.test(names[i]);
      lists.push({ id: 'pl-' + ids[i], kind: 'playlist', name: names[i] || '', count: size,
        favorite: favorite[i] ? '已标喜爱' : favoriteName ? '喜爱歌单同名' : '',
        subscription: cls[i] === 'subscriptionPlaylist', songs: members });
    }
    return lists;
  }

  read(marks, picks, report) {
    const first = this.snapshot(), { T, count, signature } = first;
    const tracks = T ? column(T, 'persistentID', count) : [];
    if (tracks.length) this.load(T, tracks, true);
    const lists = this.playlists(first, marks);
    this.alive();
    const last = this.snapshot();
    // 摘要只供轻查。全读逐项比对原始编号、名称和时长。
    if (last.count !== count || last.text !== first.text) throw changed;
    const items = rankShelf(lists, Array.from(this.albums.values()), picks, this.now, report);
    this.alive();
    return JSON.stringify({ items, tracks: tracks.length, playlists: lists.length, albums: this.albums.size, signature });
  }
}

function run(argv) {
  const music = Application('Music'), probe = argv[2] === 'probe';
  const picks = probe ? null : pickHistory(argv);
  // 全读遇到调序只重试一次。每轮独立建表，不能沿用上一轮的曲目。
  for (let attempt = 0; attempt < (probe ? 1 : 2); attempt++) {
    if (!music.running()) return 'launch';
    const reader = new ShelfReader(music);
    try {
      if (probe) return reader.snapshot(true).signature;
      return reader.read(argv.slice(0, 2), picks, argv[2] === 'report');
    } catch (e) {
      if (e === closed) return 'launch';
      if (e !== changed) throw e;
    }
  }
  return 'failed';
}
