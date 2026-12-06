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

    // Plays `paths` in order (or shuffled). Replaces any previous picker-started playback.
    function playQueue(paths, shuffle) {
        if (!paths || paths.length === 0)
            return;
        if (!shuffle)
            root.addToHistory(paths[0]);
        const script = 'pkill -f "^qs-music-vlc" ; sleep 0.15; '
            + 'exec -a qs-music-vlc /usr/bin/vlc -I dummy --no-video --no-one-instance --play-and-exit '
            + (shuffle ? '--random ' : '') + '"$@"';
        Quickshell.execDetached(["bash", "-c", script, "qs-music", ...paths]);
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
        const existing = root.history.filter(item => root.library.some(l => l.path === item.path));
        if (existing.length > 0)
            root.playFrom(existing[0].path, root.library.map(item => item.path));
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
