pragma Singleton
pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.functions
import qs.services
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Hyprland

/**
 * Local music library + recently played history for the bar's music picker.
 * Playback goes through a headless VLC (tagged "qs-music-vlc") which exposes MPRIS,
 * so the regular Media widget / media controls pick it up automatically.
 */
Singleton {
    id: root

    readonly property string musicDir: FileUtils.trimFileProtocol(`${Directories.home}/Music`)
    readonly property string historyPath: FileUtils.trimFileProtocol(`${Directories.state}/user/music-history.json`)
    readonly property int maxHistory: 50
    readonly property var audioExtensions: ["mp3", "flac", "m4a", "ogg", "opus", "wav", "aac", "wma", "webm", "mka", "aiff", "alac"]

    property var library: [] // [{ path, title }] newest first
    property var history: [] // [{ path, title, playedAt }] most recent first
    property bool scanning: scanProc.running

    // Picker dropdown state, shared so the media controls can open it too.
    // pickerScreen = name of the monitor whose bar should show it ("" = any).
    property bool pickerOpen: false
    property string pickerScreen: ""
    function openPicker(screenName) {
        root.pickerScreen = screenName ?? "";
        root.pickerOpen = true;
    }

    // `qs -c ii ipc call musicPicker toggle` (handy for a Hyprland keybind)
    IpcHandler {
        target: "musicPicker"
        function toggle(): void {
            if (root.pickerOpen)
                root.pickerOpen = false;
            else
                root.openPicker(Hyprland.focusedMonitor?.name ?? "");
        }
        function open(): void {
            root.openPicker(Hyprland.focusedMonitor?.name ?? "");
        }
        function close(): void {
            root.pickerOpen = false;
        }
        function play(path: string): void { // play a file (checked like any other play)
            root.playFrom(path, [path]);
        }
        function youtube(): void { // open straight on the YouTube page
            root.pickerPage = "youtube";
            root.openPicker(Hyprland.focusedMonitor?.name ?? "");
        }
    }
    property string pickerPage: "home" // page to show when the picker opens
    IpcHandler {
        target: "musicSearch"
        function search(query: string): void { // `qs -c ii ipc call musicSearch search "artist song"`
            YtMusic.search(query);
            root.pickerPage = "youtube";
            root.openPicker(Hyprland.focusedMonitor?.name ?? "");
        }
    }

    // Track title for any MPRIS player; falls back to the file name when the
    // player sends no title (VLC does this for untagged files).
    function titleForPlayer(player) {
        if (!player)
            return "";
        const title = StringUtils.cleanMusicTitle(player.trackTitle);
        if (title)
            return title;
        const url = player.metadata?.["xesam:url"]?.toString() ?? "";
        if (url.startsWith("file://"))
            return root.titleFromPath(decodeURIComponent(FileUtils.trimFileProtocol(url)));
        return player.identity ?? "";
    }

    function isAudio(path) {
        const ext = (path.split(".").pop() || "").toLowerCase();
        return root.audioExtensions.includes(ext);
    }

    function titleFromPath(path) {
        let name = path.split("/").pop();
        name = name.normalize("NFKC").replace(/\u29F8/g, "/"); // yt-dlp fullwidth ｜＂：⧸ → ascii
        name = name.replace(/\.[^.]+$/, "");               // extension
        name = name.replace(/:::[A-Za-z0-9_-]{6,}$/, "");  // yt-dlp id suffix
        if (!name.includes(" "))
            name = name.replace(/[-_]+/g, " ");            // slug-style names
        return name.replace(/\s+/g, " ").trim();
    }

    function folderOf(path) {
        const rel = path.startsWith(root.musicDir + "/") ? path.slice(root.musicDir.length + 1) : path;
        const parts = rel.split("/");
        return parts.length > 1 ? parts[parts.length - 2] : "";
    }

    function rescan() {
        if (!scanProc.running)
            scanProc.running = true;
    }

    function addToHistory(path) {
        if (!path || !root.isAudio(path))
            return;
        let list = root.history.filter(item => item.path !== path);
        list.unshift({
            "path": path,
            "title": root.titleFromPath(path),
            "playedAt": Date.now()
        });
        if (list.length > root.maxHistory)
            list = list.slice(0, root.maxHistory);
        root.history = list;
        historyFile.setText(JSON.stringify(root.history, null, 2));
    }

    function removeFromHistory(path) {
        root.history = root.history.filter(item => item.path !== path);
        historyFile.setText(JSON.stringify(root.history, null, 2));
    }

    // ── Playback ────────────────────────────────────────────────────────────
    signal playStarted()
    signal playFailed(string path, string title, string reason)

    // Plays `paths` in order (or shuffled), replacing any previous picker-started playback.
    // Files are checked first: if the chosen song is missing / unreadable / not audio, nothing
    // plays, it is removed from Recent and playFailed() is emitted (or a notification is sent
    // when the picker is closed). Other queued songs that no longer exist are silently dropped.
    function playQueue(paths, shuffle) {
        if (!paths || paths.length === 0)
            return;
        const primary = shuffle ? "" : paths[0];
        const rest = shuffle ? paths : paths.slice(1);
        checkProc.pendingCommand = ["bash", "-c", root.checkScript, "qs-music-check", primary, ...rest];
        checkProc.pendingShuffle = shuffle;
        if (checkProc.running)
            checkProc.running = false; // onExited starts the pending check
        else
            checkProc.startPending();
    }

    readonly property string checkScript: `
f=$1; shift
if [ -n "$f" ]; then
    if [ ! -e "$f" ]; then echo "ERR missing"; exit 0; fi
    if [ ! -f "$f" ]; then echo "ERR notfile"; exit 0; fi
    if [ ! -r "$f" ]; then echo "ERR noperm"; exit 0; fi
    if ! out=$(timeout 10 ffprobe -v error -select_streams a -show_entries stream=codec_type -of csv=p=0 "$f" 2>&1); then
        echo "ERR decode \${out%%$'\n'*}"; exit 0
    fi
    case $out in *audio*) ;; *) echo "ERR noaudio"; exit 0 ;; esac
    printf 'OK\t%s\n' "$f"
fi
for g in "$@"; do
    if [ -f "$g" ] && [ -r "$g" ]; then printf 'OK\t%s\n' "$g"; else printf 'GONE\t%s\n' "$g"; fi
done
echo DONE`

    function reasonText(code, detail) {
        switch (code) {
        case "missing": return Translation.tr("This file was deleted or moved.");
        case "notfile": return Translation.tr("This isn't a regular file.");
        case "noperm": return Translation.tr("Permission denied: you can't read this file.");
        case "noaudio": return Translation.tr("This file has no audio track.");
        case "decode": return Translation.tr("Can't play this file. It may be corrupted or not audio.") + (detail ? `\n${detail.replace(/^\[[^\]]*\]\s*/, "")}` : "");
        default: return Translation.tr("Couldn't play this file.");
        }
    }

    function _launch(paths, shuffle) {
        const script = 'pkill -f "^qs-music-vlc" ; sleep 0.15; '
            + 'exec -a qs-music-vlc /usr/bin/vlc -I dummy --no-video --no-one-instance --play-and-exit '
            + (shuffle ? '--random ' : '') + '"$@"';
        Quickshell.execDetached(["bash", "-c", script, "qs-music", ...paths]);
    }

    function _fail(path, reason) {
        const title = path ? root.titleFromPath(path) : "";
        if (path)
            root.removeFromHistory(path);
        root.playFailed(path, title, reason);
        if (!root.pickerOpen)
            Quickshell.execDetached(["notify-send", "-a", "Music", "-u", "critical", "-i", "dialog-error",
                title ? Translation.tr("Can't play “%1”").arg(title) : Translation.tr("Can't play music"), reason]);
    }

    function _onChecked(output, primary, shuffle) {
        const lines = output.split("\n");
        const err = lines.find(l => l.startsWith("ERR "));
        if (err) {
            const parts = err.slice(4).split(" ");
            root._fail(primary, root.reasonText(parts[0], parts.slice(1).join(" ").trim()));
            root.rescan();
            return;
        }
        const ok = lines.filter(l => l.startsWith("OK\t")).map(l => l.slice(3));
        const gone = new Set(lines.filter(l => l.startsWith("GONE\t")).map(l => l.slice(5)));
        if (gone.size > 0) {
            root.history = root.history.filter(item => !gone.has(item.path));
            historyFile.setText(JSON.stringify(root.history, null, 2));
            root.rescan();
        }
        if (ok.length === 0) {
            root._fail("", Translation.tr("No playable songs found in ~/Music."));
            return;
        }
        if (primary)
            root.addToHistory(primary);
        root._launch(ok, shuffle);
        root.playStarted();
    }

    Process {
        id: checkProc
        property var pendingCommand: null
        property bool pendingShuffle: false
        property string primary: ""
        property bool shuffle: false
        function startPending() {
            checkProc.command = checkProc.pendingCommand;
            checkProc.primary = checkProc.pendingCommand[4];
            checkProc.shuffle = checkProc.pendingShuffle;
            checkProc.pendingCommand = null;
            checkProc.running = true;
        }
        stdout: StdioCollector {
            id: checkOut
        }
        onExited: (exitCode, exitStatus) => {
            if (checkProc.pendingCommand) { // superseded by a newer request
                checkProc.startPending();
                return;
            }
            root._onChecked(checkOut.text, checkProc.primary, checkProc.shuffle);
        }
    }

    // Stop a player and free its memory. The picker's own headless VLC is killed (found by
    // asking D-Bus for the player's PID, so other VLC windows are never touched); any other
    // app is asked to quit, or just stopped if it doesn't allow quitting.
    function closePlayer(player) {
        if (!player)
            return;
        closeProc.player = player;
        closeProc.command = ["bash", "-c", root.closeScript, "qs-music-close", player.dbusName ?? ""];
        closeProc.running = true;
    }

    readonly property string closeScript: `
pid=$(busctl --user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus GetConnectionUnixProcessID s "$1" 2>/dev/null | awk '{print $2}')
if [ -n "$pid" ] && [ "$(head -c 12 "/proc/$pid/cmdline" 2>/dev/null)" = "qs-music-vlc" ]; then
    kill "$pid" && echo killed
else
    echo other
fi`

    Process {
        id: closeProc
        property var player: null
        stdout: StdioCollector {
            id: closeOut
        }
        onExited: (exitCode, exitStatus) => {
            const p = closeProc.player;
            closeProc.player = null;
            if (closeOut.text.includes("killed") || !p)
                return;
            if (p.canQuit)
                p.quit();
            else
                p.stop();
        }
    }

    // Play one song, then continue through `context` (list of paths) after it.
    function playFrom(path, context) {
        let queue = [path];
        if (context && context.length > 0) {
            const idx = context.indexOf(path);
            const rest = idx >= 0 ? context.slice(idx + 1).concat(context.slice(0, idx)) : context.filter(p => p !== path);
            queue = queue.concat(rest);
        }
        root.playQueue(queue, false);
    }

    function shuffleAll() {
        root.playQueue(root.library.map(item => item.path), true);
    }

    function resumeLast() {
        if (root.history.length > 0)
            root.playFrom(root.history[0].path, root.library.map(item => item.path));
        else
            root.shuffleAll();
    }

    // Native (KDE) file dialog to choose a single file; plays it when chosen
    function pickFileAndPlay() {
        if (!pickProc.running)
            pickProc.running = true;
    }

    Process {
        id: pickProc
        command: ["kdialog", "--title", "Play music file", "--getopenfilename", root.musicDir,
            "Audio files (" + root.audioExtensions.map(e => "*." + e).join(" ") + ")"]
        stdout: StdioCollector {
            onStreamFinished: {
                const path = this.text.trim();
                if (path.length > 0)
                    root.playQueue([path], false);
            }
        }
    }

    // Record local files played by any MPRIS player (including the picker's VLC)
    function recordActiveTrack() {
        const url = MprisController.activePlayer?.metadata?.["xesam:url"];
        if (!url || !url.toString().startsWith("file://"))
            return;
        root.addToHistory(decodeURIComponent(FileUtils.trimFileProtocol(url.toString())));
    }

    Connections {
        target: MprisController.activePlayer
        ignoreUnknownSignals: true
        function onPostTrackChanged() {
            root.recordActiveTrack();
        }
    }

    Connections {
        target: MprisController
        function onActivePlayerChanged() {
            recordDelay.restart();
        }
    }

    Timer {
        id: recordDelay
        interval: 800 // let metadata settle after a player appears
        onTriggered: root.recordActiveTrack()
    }

    Process {
        id: scanProc
        command: ["find", "-L", root.musicDir, "-type", "f", "-printf", "%T@\t%p\n"]
        stdout: StdioCollector {
            onStreamFinished: {
                const entries = this.text.split("\n").filter(l => l.length > 0).map(line => {
                    const tab = line.indexOf("\t");
                    return {
                        "mtime": parseFloat(line.slice(0, tab)),
                        "path": line.slice(tab + 1)
                    };
                }).filter(e => root.isAudio(e.path));
                entries.sort((a, b) => b.mtime - a.mtime);
                root.library = entries.map(e => ({
                    "path": e.path,
                    "title": root.titleFromPath(e.path)
                }));
            }
        }
    }

    FileView {
        id: historyFile
        path: Qt.resolvedUrl(root.historyPath)
        onLoaded: {
            try {
                const data = JSON.parse(historyFile.text());
                root.history = Array.isArray(data) ? data : [];
            } catch (e) {
                console.log("[MusicLibrary] Bad history file, starting fresh");
                root.history = [];
            }
        }
        onLoadFailed: error => {
            if (error == FileViewError.FileNotFound) {
                root.history = [];
                historyFile.setText("[]");
            }
        }
    }

    Component.onCompleted: {
        historyFile.reload();
        root.rescan();
    }
}
