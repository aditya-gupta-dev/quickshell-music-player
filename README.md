# ii-music-picker

A music picker for the bar in [end-4's illogical-impulse](https://github.com/end-4/dots-hyprland) Quickshell config (Hyprland). It uses the bar's existing colors, so it follows your wallpaper theme.

| Home | YouTube | Quality |
|---|---|---|
| ![home](screenshots/home.png) | ![youtube](screenshots/youtube.png) | ![quality](screenshots/quality.png) |

## Install

Requires `yt-dlp`, `vlc`, `ffmpeg`, `kdialog` and `python3`.

```sh
sudo pacman -S --needed yt-dlp vlc ffmpeg kdialog python
git clone https://github.com/aditya-gupta-dev/quickshell-music-player
cd quickshell-music-player
./install.sh            # or: ./install.sh /path/to/quickshell/ii
```

Quickshell reloads on its own. To remove it, run `./uninstall.sh`, which restores the two files the installer edited.

## How it works

- **Click the media widget** ("No media") to open the dropdown. While something is playing, open it from the ♫ button in the media controls.
- **🗑 (bin) in the media controls:** stops the current song and closes the player to free its memory. The picker's own VLC is ended outright; other apps are asked to quit, or just stopped if they don't allow quitting. No files are deleted.
- **Play / Recent / Open file:** resume your last song, shuffle `~/Music`, replay a recent song (right-click removes it), or pick a file with the file dialog.
- **YouTube:** type a search or paste a link, choose a result, then a quality: the original stream, MP3 at 320, 192 or 128 kbps, or a single exact stream. Downloads go to `~/Music/YouTube` with title tags, and appear with progress bars that you can cancel or play from.
- **Keybind / scripts:** `qs -c ii ipc call musicPicker toggle` (also `open`, `close`, `youtube`, `play <path>`), or `qs -c ii ipc call musicSearch search "artist song"`. For example: `bind = SUPER, M, exec, qs -c ii ipc call musicPicker toggle`.
- **Broken files:** every file is checked before it plays (does it exist, can you read it, does it contain audio). If the check fails, the picker shows why and removes the song from Recent; when the picker is closed you get a notification instead.
- **Playback** runs through a headless VLC, which shows up in the bar and media controls like any other player. Songs without tags show their file name instead of "No media".
- **Performance:** yt-dlp runs as separate low-priority (`nice`) processes. The shell only reads small JSON lines from them, so searches and downloads don't freeze the bar.

## Resource usage

Measured on a Ryzen 5 4600H (12 threads) with a 4-minute song. "CPU" is the average use of a single core while the job runs, so divide by 12 for whole-machine load. RAM is the peak memory of the whole process tree (yt-dlp plus its deno/ffmpeg helpers).

| Task | Time | CPU (1 core) | Peak RAM |
|---|---|---|---|
| Search (15 results) | ~3.7 s | ~43 % | ~43 MB |
| Load exact streams | ~4 s | ~45 % | ~62 MB |
| Download "Best quality" (no re-encode) | ~7 s | ~33 % | ~84 MB |
| Download MP3 320 kbps (ffmpeg re-encode) | ~12.5 s | ~84 % | ~91 MB |
| Download "Data saver" | ~6.4 s | ~37 % | ~65 MB |
| Playback (headless VLC) | — | ~1–2 % | ~41 MB RSS (~7 MB private) |

These processes exit when the job finishes, apart from VLC, which runs only while a song is playing. Inside Quickshell, the picker has no timers or polling: CPU use is ~0 % while closed and while it sits open. The open animation takes ~38 % of one core for about a second. The first open adds ~20 MB to Quickshell, kept as cache; repeated open/search/close cycles add less than 1 MB each.

Files: `services/MusicLibrary.qml`, `services/YtMusic.qml` and `modules/ii/bar/MusicPickerPopup.qml` are added. `Media.qml` and `PlayerControl.qml` get small, marked edits. Only the horizontal bar is supported.

**VLC tip:** if the VLC app won't open while the picker is playing, set `one-instance-when-started-from-file=0` in `~/.config/vlc/vlcrc`.
