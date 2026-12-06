#!/usr/bin/env bash
# Removes the music picker and restores the two edited files.
set -euo pipefail

DATA="${XDG_DATA_HOME:-$HOME/.local/share}/ii-music-picker"
QS="${1:-$(cat "$DATA/config-path" 2>/dev/null || echo "$HOME/.config/quickshell/ii")}"

[ -f "$DATA/Media.qml.orig" ] || { echo "error: no saved originals in $DATA"; exit 1; }

cp "$DATA/Media.qml.orig" "$QS/modules/ii/bar/Media.qml"
cp "$DATA/PlayerControl.qml.orig" "$QS/modules/ii/mediaControls/PlayerControl.qml"
rm -f "$QS/services/MusicLibrary.qml" "$QS/services/YtMusic.qml" "$QS/modules/ii/bar/MusicPickerPopup.qml"
pkill -f '^qs-music-vlc' 2>/dev/null || true
rm -rf "$DATA"
echo "Uninstalled. Your history (~/.local/state/quickshell/user/music-history.json) and downloads were kept."
