# ii-music-picker

A music picker for the bar in [end-4's illogical-impulse](https://github.com/end-4/dots-hyprland) Quickshell config (Hyprland). It uses the bar's existing colors, so it follows your wallpaper theme.

| Home | YouTube | Quality |
|---|---|---|
| ![home](screenshots/home.png) | ![youtube](screenshots/youtube.png) | ![quality](screenshots/quality.png) |

## Install

Requires `yt-dlp`, `vlc`, `ffmpeg`, `kdialog` and `python3`.

```sh
sudo pacman -S --needed yt-dlp vlc ffmpeg kdialog python
git clone https://github.com/<you>/ii-music-picker
cd ii-music-picker
./install.sh            # or: ./install.sh /path/to/quickshell/ii
```

Quickshell reloads on its own. To remove it, run `./uninstall.sh`, which restores the two files the installer edited.

## How it works

- **Click the media widget** ("No media") to open the dropdown. While something is playing, open it from the ♫ button in the media controls.
- **Play / Recent / Open file:** resume your last song, shuffle `~/Music`, replay a recent song (right-click removes it), or pick a file with the file dialog.
- **YouTube:** type a search or paste a link, choose a result, then a quality: the original stream, MP3 at 320, 192 or 128 kbps, or a single exact stream. Downloads go to `~/Music/YouTube` with title tags, and appear with progress bars that you can cancel or play from.
- **Playback** runs through a headless VLC, which shows up in the bar and media controls like any other player. Songs without tags show their file name instead of "No media".
- **Performance:** yt-dlp runs as separate low-priority (`nice`) processes. The shell only reads small JSON lines from them, so searches and downloads don't freeze the bar.

Files: `services/MusicLibrary.qml`, `services/YtMusic.qml` and `modules/ii/bar/MusicPickerPopup.qml` are added. `Media.qml` and `PlayerControl.qml` get small, marked edits. Only the horizontal bar is supported.

**VLC tip:** if the VLC app won't open while the picker is playing, set `one-instance-when-started-from-file=0` in `~/.config/vlc/vlcrc`.
