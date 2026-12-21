# mpv XMB

A PS3 XMB-inspired look for [mpv](https://mpv.io) on Windows: a twisting silk wave, the green PS3 movie-player seek bar, chunky white icons, a slide-out options menu, a "Recently Watched" home screen and a Netflix-style "next episode" countdown.

![Control bar](screenshots/bar-2.png)

| Home screen | Options menu |
|---|---|
| ![Home screen](screenshots/home.png) | ![Menu](screenshots/menu-2.png) |

| Pause screensaver | Next episode |
|---|---|
| ![Screensaver](screenshots/screensaver.png) | ![Next up](screenshots/nextup-2.png) |

## Features

- **XMB control bar**: animated twisting wave ribbon, PS3-style green seek bar with the time either side, title and clock along the top. Sparkles drift across the wave while paused.
- **Home screen**: open mpv with nothing loaded and get the XMB background, clock and a **Recently Watched** row with thumbnails. Right-click a video to resume it, play it from the beginning or remove it from the list.
- **Options menu** (right-click): Audio, Subtitles, Quality, Speed, Chapters, Playlist, Episodes, Go to Time, Screenshot, Fullscreen, Last Played, History, Open File Location, Information, Exit to Menu and Close Player. Works with the mouse or the arrow keys. Right-click twice quickly for mpv's own menu.
- **Episodes list**: every video in the current folder, with a tick on the ones you've finished and how far you got through the rest
- **Go to Time**: PS3-style hours / minutes / seconds boxes. Press G, click the time on the left of the seek bar, or pick it from the menu.
- **XMB sound effects** for the menu, pop-ups and the home screen (bring your own sound pack, see below)
- **Pause screensaver**: after 5 minutes on pause the video dims and the wave drifts over it with the clock
- **PS3-style notifications** that slide in at the top right for subtitle and audio changes, screenshots, speed, chapters and hardware decoding. Messages from the other scripts use them too.
- **Information panel**: resolution, HDR, codecs, audio channels (incl. Atmos), bitrate, file size and more
- **Seek bar thumbnails** with a soft glow (thumbfast)
- **Next-episode countdown** with a thumbnail of the next file. It starts at the credits chapter when there is one.
- **Skip buttons go through chapters first**, then to the next or previous file. Chapter names show when you hover the seek bar.
- **Subtitles and messages move out of the way** of the bar while it's showing
- **Loading spinner** while streams buffer
- **Resume where you left off**, plus watch history (H) and Ctrl+L to reopen the last thing you watched
- **Streams and YouTube/Kick links** with on-the-fly quality switching and a 1.5 GB rewind buffer for live streams
- Extras: SponsorBlock skipping, a closed-caption fix for TV rips, paste-to-play, contact sheets and a couple of mini games

## Install

### Option 1: ready-to-go download (easiest)
1. Grab the zip from the [Releases](../../releases) page. It includes mpv and yt-dlp.
2. Extract it anywhere, e.g. `C:\mpv`.
3. Run `mpv.exe` or drag a video onto it.
4. Optional: run `installer\mpv-install.bat` as admin so mpv shows up in "Open with" and can be the default player.

To keep mpv and yt-dlp up to date, run `updater.bat` every now and then. yt-dlp especially needs updating, or YouTube and Kick links stop working.

### Option 2: add it to an mpv you already have
Copy the contents of `portable_config` into your mpv config folder:
- **Portable mpv:** the `portable_config` folder next to `mpv.exe`
- **Installed mpv:** `%APPDATA%\mpv`

Back up your own `mpv.conf` and `input.conf` first, because these replace them. You'll need a recent mpv build. yt-dlp is needed for online videos.

## Controls

| Key / action | Does |
|---|---|
| Click video | Pause / play |
| Double-click | Fullscreen |
| Right-click | Options menu (twice quickly for mpv's own menu) |
| Scroll wheel | Volume |
| J / Shift+J | Next / previous subtitle track |
| # | Next audio track |
| V | Show / hide subtitles |
| S / Shift+S / Ctrl+S | Screenshot with subtitles / without / of the whole window |
| [ ] { } Backspace | Slower / faster / half / double / normal speed |
| Page Up / Page Down | Next / previous chapter |
| Ctrl+L | Play the last thing you watched |
| H | Watch history |
| Ctrl+V / Ctrl+Shift+V | Play / queue a link or file path from the clipboard |
| G | Go to a time: type into the boxes, arrows to move / nudge, Enter to jump, Esc to cancel |
| Ctrl+T | Contact sheet of the video |
| Ctrl+P | Mini games |
| F / Alt+F | Video / audio quality for online videos |

In the options menu, arrow keys move, Enter or Right picks, Left or Backspace goes back and Esc closes.

On the home screen, Left / Right choose a video and Enter plays it. Right-click a video for more options.

## Settings

Open these with Notepad:

**`portable_config\script-opts\xmb.conf`**: the theme

| Setting | Options |
|---|---|
| `theme` | `blue`, `purple`, `green`, `red`, `gold`, `month` (changes colour each month like the PS3), or any `#hex` colour |
| `layout` | `top` (title by the clock), `wave` (title on the wave), `classic` (title above the seek bar) |
| `seekbar` | `ps3` (green bar) or `line` (thin glowing line) |
| `clock` | `yes` / `no` |
| `ribbon` | `yes` / `no`, plus `ribbon_speed` |
| `jump` | seconds skipped by the rewind / fast-forward buttons |
| `sounds` | `yes` / `no`, plus `sound_volume` (0-100) and `launch_sound` |
| `screensaver` | `yes` / `no`, plus `screensaver_minutes` |

**Sound effects**: no sounds are included. Drop your own XMB-style `.wav` files into `portable_config\xmb-sounds`. The `README.txt` in that folder lists the file names mpv looks for. Any that are missing just stay silent.

**`portable_config\scripts\nextup.lua`**: by default the next-episode countdown runs everywhere. To limit it to your TV folders, add them to `ALLOWED_FOLDERS` at the top of the file.

**`portable_config\scripts\autoload.lua`**: add folders to `NO_AUTOLOAD_FOLDERS` (e.g. your movies folder) so a movie just stops at the end instead of rolling into the next file in the folder.

**`portable_config\mpv.conf`**: general mpv settings (screenshots go to the desktop, streams are capped at 1440p, and so on).

Anything inside a folder called `Private` is kept out of the watch history.

## Credits

This setup bundles these scripts by other people. All credit to them, and each keeps its own licence:

- [memo](https://github.com/po5/memo) by po5: watch history
- [thumbfast](https://github.com/po5/thumbfast) by po5: seek bar thumbnails
- [quality-menu](https://github.com/christoph-heinrich/mpv-quality-menu) by christoph-heinrich: stream quality menu
- autoload from the [mpv project](https://github.com/mpv-player/mpv): loads the rest of the folder as a playlist

Built for [mpv](https://mpv.io). Online videos use [yt-dlp](https://github.com/yt-dlp/yt-dlp).

Not affiliated with or endorsed by Sony. All icons and graphics are drawn from scratch in code; no Sony assets are used.
