#!/usr/bin/env bash
# Installs the music picker into end-4's illogical-impulse Quickshell config.
# Usage: ./install.sh [path-to-config]   (default: ~/.config/quickshell/ii)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
QS="${1:-$HOME/.config/quickshell/ii}"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}/ii-music-picker"
MEDIA="$QS/modules/ii/bar/Media.qml"
PLAYER="$QS/modules/ii/mediaControls/PlayerControl.qml"

[ -f "$MEDIA" ] && [ -f "$PLAYER" ] || { echo "error: $QS doesn't look like end-4's ii config"; exit 1; }

for dep in yt-dlp vlc ffmpeg kdialog python3; do
    command -v "$dep" >/dev/null || echo "warning: '$dep' not found (see README)"
done

# Keep pristine copies of the two files we edit, for uninstall.sh
mkdir -p "$DATA"
if ! grep -q "ii-music-picker" "$MEDIA"; then
    cp "$MEDIA" "$DATA/Media.qml.orig"
    cp "$PLAYER" "$DATA/PlayerControl.qml.orig"
fi
echo "$QS" > "$DATA/config-path"

cp "$HERE/src/services/MusicLibrary.qml" "$HERE/src/services/YtMusic.qml" "$QS/services/"
cp "$HERE/src/modules/ii/bar/MusicPickerPopup.qml" "$QS/modules/ii/bar/"

python3 - "$MEDIA" "$PLAYER" <<'PY'
import re, sys
media_path, player_path = sys.argv[1], sys.argv[2]

def sub(s, pattern, repl, what, flags=0):
    new, n = re.subn(pattern, repl, s, count=1, flags=flags)
    if n == 0:
        sys.exit(f"error: couldn't find {what}; your end-4 version may differ. Nothing in these two files was changed.")
    return new

# ── Media.qml ──
s = open(media_path).read()
if "ii-music-picker" not in s:
    if not re.search(r"^import Quickshell$", s, re.M):
        s = sub(s, r"^(import QtQuick\.Layouts\n)", r"\1import Quickshell\n", "imports", re.M)
    s = sub(s, r"StringUtils\.cleanMusicTitle\(activePlayer\?\.trackTitle\)", "MusicLibrary.titleForPlayer(activePlayer)", "cleanedTitle")
    s = sub(s, r"^([ \t]*)(Layout\.fillHeight: true\n)", r'''\1// ii-music-picker: dropdown opened from "No media" or the media controls
\1property string screenName: ""
\1Component.onCompleted: Qt.callLater(() => {
\1    root.screenName = root.QsWindow?.window?.screen?.name ?? Hyprland.focusedMonitor?.name ?? "";
\1})
\1property real pickerClosedAt: 0
\1Connections {
\1    target: MusicLibrary
\1    function onPickerOpenChanged() {
\1        if (!MusicLibrary.pickerOpen)
\1            root.pickerClosedAt = Date.now();
\1    }
\1}
\1MusicPickerPopup {
\1    anchorItem: root
\1    open: MusicLibrary.pickerOpen && (MusicLibrary.pickerScreen === "" || root.screenName === "" || MusicLibrary.pickerScreen === root.screenName)
\1    onCloseRequested: MusicLibrary.pickerOpen = false
\1}

\1\2''', "Layout.fillHeight", re.M)
    s = sub(s, r"(onPressed: \(event\) => \{\n)", r'''\1            if (!root.activePlayer) { // ii-music-picker: nothing playing → toggle picker
                if (event.button === Qt.LeftButton && Date.now() - root.pickerClosedAt > 250) {
                    if (MusicLibrary.pickerOpen)
                        MusicLibrary.pickerOpen = false;
                    else
                        MusicLibrary.openPicker(root.screenName);
                }
                return;
            }
''', "onPressed handler")
    s = sub(s, r"^([ \t]*)(GlobalStates\.mediaControlsOpen = !GlobalStates\.mediaControlsOpen)", r"\1MusicLibrary.pickerOpen = false;\n\1\2", "media controls toggle", re.M)
    open(media_path, "w").write(s)

# ── PlayerControl.qml ──
s = open(player_path).read()
if "ii-music-picker" not in s:
    if not re.search(r"^import qs$", s, re.M):
        s = sub(s, r"^(import qs\.modules\.common\n)", r"import qs\n\1", "imports", re.M)
    s = sub(s, r"StringUtils\.cleanMusicTitle\(root\.player\?\.trackTitle\)", "MusicLibrary.titleForPlayer(root.player)", "track title")
    s = sub(s, r"^([ \t]*)(RippleButton \{\s*\n\s*id: playPauseButton)", r'''\1RippleButton { // ii-music-picker: close player & free memory
\1    anchors.right: changeSongButton.left
\1    anchors.rightMargin: 2
\1    anchors.verticalCenter: playPauseButton.verticalCenter
\1    implicitWidth: 36
\1    implicitHeight: 36
\1    buttonRadius: Appearance.rounding.full
\1    colBackground: ColorUtils.transparentize(blendedColors.colSecondaryContainer, 1)
\1    colBackgroundHover: blendedColors.colSecondaryContainerHover
\1    colRipple: blendedColors.colSecondaryContainerActive
\1    onClicked: {
\1        if (MprisController.players.length <= 1)
\1            GlobalStates.mediaControlsOpen = false;
\1        MusicLibrary.closePlayer(root.player);
\1    }
\1    contentItem: MaterialSymbol {
\1        iconSize: Appearance.font.pixelSize.larger
\1        horizontalAlignment: Text.AlignHCenter
\1        verticalAlignment: Text.AlignVCenter
\1        color: blendedColors.colOnSecondaryContainer
\1        text: "delete"
\1    }
\1    StyledToolTip {
\1        text: Translation.tr("Close player & free memory")
\1    }
\1}

\1RippleButton { // ii-music-picker: change song
\1    id: changeSongButton
\1    anchors.right: playPauseButton.left
\1    anchors.rightMargin: 6
\1    anchors.verticalCenter: playPauseButton.verticalCenter
\1    implicitWidth: 36
\1    implicitHeight: 36
\1    buttonRadius: Appearance.rounding.full
\1    colBackground: ColorUtils.transparentize(blendedColors.colSecondaryContainer, 1)
\1    colBackgroundHover: blendedColors.colSecondaryContainerHover
\1    colRipple: blendedColors.colSecondaryContainerActive
\1    onClicked: {
\1        GlobalStates.mediaControlsOpen = false;
\1        MusicLibrary.openPicker(root.QsWindow?.window?.screen?.name ?? "");
\1    }
\1    contentItem: MaterialSymbol {
\1        iconSize: Appearance.font.pixelSize.larger
\1        horizontalAlignment: Text.AlignHCenter
\1        verticalAlignment: Text.AlignVCenter
\1        color: blendedColors.colOnSecondaryContainer
\1        text: "queue_music"
\1    }
\1    StyledToolTip {
\1        text: Translation.tr("Change song")
\1    }
\1}

\1\2''', "play/pause button", re.M)
    open(player_path, "w").write(s)
PY

echo "Installed. Quickshell reloads automatically; if not, restart it: pkill qs; qs -c ii &"
