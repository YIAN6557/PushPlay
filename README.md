# PushPlay

[中文](README.zh.md)

PushPlay is a Mac desktop toy with a little raccoon and a cart of tapes to keep you company while you listen to Apple Music.

![A raccoon in a lime bucket hat riding the cassette cart](docs/listening.png)

[Watch the preview](docs/preview.mp4) · [Pick a tape](docs/selection.png) · [Lunar New Year](docs/festival.png)

## Install

Requires Apple silicon, macOS 15 or later, and the Music app. Tested only on an M5 Max Mac running macOS 27.3.

1. Download `PushPlay-1.0.2.zip` from Releases, unzip it, and move `PushPlay.app` to Applications.
2. Open PushPlay. It has an ad hoc signature and hasn’t been notarized by Apple. If macOS blocks it, confirm you downloaded it from this project, then choose **System Settings → Privacy & Security → Open Anyway** for PushPlay.

## Pick a tape

First, open Music and allow PushPlay to control it. Each tape plays a playlist or album from your library.

| Action | Control |
| --- | --- |
| Bring up the tapes | Press **⌃⌥P** (Control–Option–P) or click the cassette in the menu bar. |
| Browse and play | Scroll or press **← / →** to flip pages. Click a tape to play it. **Return** plays the highlighted tape or the first available one. |
| Control playback | From left to right, the buttons are previous track, play/pause and next track. While listening, click the cart or raccoon to pick another tape. |
| Leave it alone | After 15 seconds with no input, the raccoon puts the tapes away, parks the cart and hops on without starting any music. Click the cart or raccoon to lay the tapes out again. If a tape was already playing, it keeps playing. |
| Move the cart | Once it stops, drag the cart or raccoon. PushPlay remembers the position. |
| Tease the raccoon | While it sits listening, it watches your pointer. Shake the pointer quickly across its face for about two seconds, or circle it three times, and it gets dizzy. |
| Set off fireworks | Turn on **Lunar New Year** from the menu. If the cart is hidden, the show waits until the raccoon next sits down to listen. |
| Open the menu | Right-click the menu bar cassette for **Refresh Library**, **Lunar New Year** and **Open at Login**. |
| Hide the cart | Press **Esc** while browsing or choose **Hide Cart**. The music keeps playing. |
| Quit | Press **⌃⌥Q**. PushPlay stops playback only if the current playlist and track match what it started. If it can’t tell, the music keeps playing. |

## How the six tapes are picked

No folders to set up. Each page holds up to six tapes, usually three playlists and three albums. Either kind fills in when the other runs short. The tape you’re playing stays in the cart.

- Tapes with songs you play often tend to come first. Recent plays, favorites, new additions and past picks also count. With no history, playlists follow library order and albums sort by date added, newest first.
- Favorite Songs and Apple Music playlists you subscribe to get a boost. PushPlay can only see recommended playlists you’ve added to your library in Music.
- With Music open, PushPlay ranks tapes each time you start browsing. About every 3 seconds it checks for new, renamed or removed playlists and changes in track count. It keeps tapes in place when possible. Checks pause when the cart is parked or hidden.
- If a change hasn’t appeared, move the pointer off the tapes. Right-click the menu bar cassette and choose **Refresh Library** to open Music if needed and recheck the library and current page’s artwork.

## Permissions and local data

- **Automation** lets PushPlay control Music and read playlists, albums, artwork, play counts, last-played dates, dates added and favorites.
- **System audio** is optional. PushPlay analyzes Music’s output on your Mac to sync the lights and raccoon to the beat. It never records or uploads audio.

PushPlay caches the tape list and artwork on your Mac and logs successful picks (tape ID and time). Ranking uses up to 128 picks from the past 90 days. PushPlay never uploads this data. Right-click the menu bar cassette and choose **Clear Artwork Cache** to remove thumbnails from disk.

For albums, PushPlay creates or reuses a dedicated **PushPlay** playlist in each library. Its description says the songs will change automatically. **Switching albums replaces all tracks in that playlist, including any you added.** After an interrupted update, PushPlay checks for other edits on the next attempt. If it finds any, it preserves them and alerts you.

## Build from source

Use Xcode Command Line Tools with the macOS 15 SDK or newer. From the repository root, build `PushPlay.app` with an ad hoc signature and run the offline checks.

```sh
scripts/build.sh
scripts/check.sh
```

## Performance and known issues

On an M5 Max, an optimized debug build of version 1.0 used about **370 MB** and **7% of one CPU core** while browsing, and **286–290 MB** and **4–6% of one core** while listening with the cart parked. Memory briefly reached **385 MB** during transitions. An earlier test measured about **20 MB** with the cart hidden. These figures don’t cover the fireworks added in 1.0.1.

Streaming tracks can take a while to start. If loading times out, try a downloaded track. Dragging between displays and waking from sleep still need hardware testing.

## License

PushPlay is **source-available** for personal, non-commercial use. Keep modifications private. Redistribution is prohibited. To post screenshots or videos, credit @EianLu and link to the original repository. See the [license](LICENSE.md) and [third-party notices](THIRD_PARTY.md).

Apple Music is a trademark of Apple Inc. PushPlay is neither affiliated with nor endorsed by Apple.
