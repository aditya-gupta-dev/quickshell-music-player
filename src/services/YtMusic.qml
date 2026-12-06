pragma Singleton
pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.functions
import QtQuick
import Quickshell
import Quickshell.Io

/**
 * YouTube search + audio download through yt-dlp, for the bar's music picker.
 * All heavy work runs in separate, niced processes; QML only parses small JSON lines.
 */
Singleton {
    id: root

    readonly property string downloadDir: FileUtils.trimFileProtocol(`${Directories.home}/Music/YouTube`)
    readonly property int maxResults: 15

    // ── Search ──────────────────────────────────────────────────────────────
    property string query: ""
    property var results: [] // [{ id, title, channel, duration, views, url }]
    readonly property bool searching: searchProc.running || searchProc.pendingTarget.length > 0
    property string searchError: ""

    // ── Formats ─────────────────────────────────────────────────────────────
    property var formatCache: ({}) // id -> [{ id, ext, codec, abr, asr, size, note }]
    property string formatsFor: ""
    readonly property bool loadingFormats: formatsProc.running || formatsProc.pendingId.length > 0
    property string formatsError: ""

    // ── Downloads ───────────────────────────────────────────────────────────
    // [{ key, id, title, label, percent, speed, eta, status: "downloading"|"processing"|"done"|"error"|"cancelled", path, error }]
    property var downloads: []
    readonly property int activeDownloads: downloads.filter(d => d.status === "downloading" || d.status === "processing").length
    property var _procs: ({})
    property int _keyCounter: 0

    readonly property var presets: [
        { "key": "best", "label": "Best quality", "detail": "Original stream (Opus/M4A), no re-encode", "args": ["-f", "bestaudio/best", "-x"] },
        { "key": "mp3-320", "label": "MP3 · 320 kbps", "detail": "Max compatibility, larger file", "args": ["-f", "bestaudio/best", "-x", "--audio-format", "mp3", "--audio-quality", "320K", "--embed-thumbnail"] },
        { "key": "mp3-192", "label": "MP3 · 192 kbps", "detail": "Good balance", "args": ["-f", "bestaudio/best", "-x", "--audio-format", "mp3", "--audio-quality", "192K", "--embed-thumbnail"] },
        { "key": "mp3-128", "label": "MP3 · 128 kbps", "detail": "Smaller file", "args": ["-f", "bestaudio/best", "-x", "--audio-format", "mp3", "--audio-quality", "128K", "--embed-thumbnail"] },
        { "key": "small", "label": "Data saver", "detail": "Lowest bitrate stream (~50 kbps)", "args": ["-f", "worstaudio/worst", "-x"] }
    ]

    function isUrl(text) {
        return /^(https?:\/\/)?(www\.|m\.|music\.)?(youtube\.com|youtu\.be)\//i.test(text.trim());
    }

    function videoUrl(id) {
        return `https://www.youtube.com/watch?v=${id}`;
    }

    function thumbnailUrl(id) {
        return `https://i.ytimg.com/vi/${id}/mqdefault.jpg`;
    }

    function formatDuration(seconds) {
        if (!seconds || seconds <= 0)
            return "";
        seconds = Math.round(seconds);
        const h = Math.floor(seconds / 3600);
        const m = Math.floor((seconds % 3600) / 60);
        const s = seconds % 60;
        const pad = n => n.toString().padStart(2, "0");
        return h > 0 ? `${h}:${pad(m)}:${pad(s)}` : `${m}:${pad(s)}`;
    }

    function formatCount(n) {
        if (!n)
            return "";
        if (n >= 1e9)
            return (n / 1e9).toFixed(1).replace(/\.0$/, "") + "B";
        if (n >= 1e6)
            return (n / 1e6).toFixed(1).replace(/\.0$/, "") + "M";
        if (n >= 1e3)
            return (n / 1e3).toFixed(1).replace(/\.0$/, "") + "K";
        return n.toString();
    }

    function formatSize(bytes) {
        if (!bytes)
            return "";
        if (bytes >= 1024 * 1024)
            return (bytes / 1024 / 1024).toFixed(1) + " MB";
        return Math.round(bytes / 1024) + " KB";
    }

    // ── Search ──────────────────────────────────────────────────────────────
    function search(text) {
        text = text.trim();
        if (text.length === 0)
            return;
        root.query = text;
        root.results = [];
        root.searchError = "";
        const target = root.isUrl(text) ? text : `ytsearch${root.maxResults}:${text}`;
        if (searchProc.running) {
            searchProc.pendingTarget = target; // restart after the old one dies
            searchProc.running = false;
        } else {
            searchProc.target = target;
            searchProc.running = true;
        }
    }

    function _parseFormats(json) {
        let list;
        try {
            list = JSON.parse(json);
        } catch (e) {
            return null;
        }
        if (!Array.isArray(list))
            return null;
        const audio = list.filter(f => f.vcodec === "none" && f.acodec && f.acodec !== "none").map(f => ({
            "id": f.format_id,
            "ext": f.ext,
            "codec": (f.acodec || "").split(".")[0],
            "abr": Math.round(f.abr || 0),
            "asr": f.asr || 0,
            "size": f.filesize || f.filesize_approx || 0,
            "note": [f.format_note, f.language].filter(x => x && x !== "NA").join(" · ")
        }));
        audio.sort((a, b) => b.abr - a.abr);
        return audio;
    }

    function _cacheFormats(id, formats) {
        let cache = Object.assign({}, root.formatCache);
        cache[id] = formats;
        root.formatCache = cache;
    }

    Process {
        id: searchProc
        property string target: ""
        property string pendingTarget: ""
        property string lastId: ""
        command: ["nice", "-n", "10", "yt-dlp", "--flat-playlist", "--no-playlist", "--no-warnings", "--socket-timeout", "15",
            "-O", "%(.{id,title,channel,uploader,duration,view_count})j",
            "-O", "%(formats.:.{format_id,ext,acodec,vcodec,abr,asr,filesize,filesize_approx,format_note,language})j",
            searchProc.target]
        stdout: SplitParser {
            onRead: line => {
                if (line.startsWith("[")) { // formats of the previous entry (only for direct links)
                    const formats = root._parseFormats(line);
                    if (formats && formats.length > 0 && searchProc.lastId)
                        root._cacheFormats(searchProc.lastId, formats);
                    return;
                }
                if (!line.startsWith("{"))
                    return;
                try {
                    const d = JSON.parse(line);
                    if (!d.id)
                        return;
                    searchProc.lastId = d.id;
                    root.results = root.results.concat([{
                        "id": d.id,
                        "title": d.title || d.id,
                        "channel": d.channel || d.uploader || "",
                        "duration": d.duration || 0,
                        "views": d.view_count || 0
                    }]);
                } catch (e) {}
            }
        }
        stderr: StdioCollector {
            id: searchErr
        }
        onExited: (exitCode, exitStatus) => {
            if (searchProc.pendingTarget.length > 0) {
                searchProc.target = searchProc.pendingTarget;
                searchProc.pendingTarget = "";
                searchProc.running = true;
                return;
            }
            if (exitCode !== 0 && root.results.length === 0) {
                const lines = searchErr.text.trim().split("\n").filter(l => l.startsWith("ERROR"));
                root.searchError = lines.length > 0 ? lines[lines.length - 1].replace(/^ERROR:\s*/, "") : Translation.tr("Search failed");
            }
        }
    }

    // ── Formats ─────────────────────────────────────────────────────────────
    function fetchFormats(id) {
        root.formatsFor = id;
        root.formatsError = "";
        if (root.formatCache[id] !== undefined)
            return;
        if (formatsProc.running) {
            formatsProc.pendingId = id;
            formatsProc.running = false;
        } else {
            formatsProc.videoId = id;
            formatsProc.running = true;
        }
    }

    Process {
        id: formatsProc
        property string videoId: ""
        property string pendingId: ""
        command: ["nice", "-n", "10", "yt-dlp", "--no-playlist", "--no-warnings", "--socket-timeout", "15",
            "-O", "%(formats.:.{format_id,ext,acodec,vcodec,abr,asr,filesize,filesize_approx,format_note,language})j",
            root.videoUrl(formatsProc.videoId)]
        stdout: StdioCollector {
            id: formatsOut
        }
        stderr: StdioCollector {
            id: formatsErr
        }
        onExited: (exitCode, exitStatus) => {
            if (formatsProc.pendingId.length > 0) {
                formatsProc.videoId = formatsProc.pendingId;
                formatsProc.pendingId = "";
                formatsProc.running = true;
                return;
            }
            const formats = exitCode === 0 ? root._parseFormats(formatsOut.text.trim()) : null;
            if (formats) {
                root._cacheFormats(formatsProc.videoId, formats);
            } else if (root.formatsFor === formatsProc.videoId) {
                const lines = formatsErr.text.trim().split("\n").filter(l => l.startsWith("ERROR"));
                root.formatsError = lines.length > 0 ? lines[lines.length - 1].replace(/^ERROR:\s*/, "") : Translation.tr("Couldn't load streams");
            }
        }
    }

    // ── Downloads ───────────────────────────────────────────────────────────
    // option: a preset from `presets`, or { label, formatId } for a specific stream
    function download(entry, option) {
        const key = `dl${++root._keyCounter}`;
        const args = option.formatId ? ["-f", option.formatId, "-x"] : option.args;
        const command = ["nice", "-n", "10", "yt-dlp", "--no-playlist", "--no-warnings", "--socket-timeout", "15",
            "--newline", "--progress", "--progress-delta", "0.5",
            "--progress-template", "download:QSPROG %(progress._percent_str)s|%(progress._speed_str)s|%(progress._eta_str)s",
            "--print", "after_move:QSDONE %(filepath)s",
            "--embed-metadata",
            "-o", `${root.downloadDir}/%(title)s:::%(id)s.%(ext)s`,
            ...args, root.videoUrl(entry.id)];

        root.downloads = [{
            "key": key,
            "id": entry.id,
            "title": entry.title,
            "label": option.label,
            "percent": 0,
            "speed": "",
            "eta": "",
            "status": "downloading",
            "path": "",
            "error": ""
        }].concat(root.downloads);

        const proc = downloadProc.createObject(root, {
            "key": key,
            "command": command
        });
        let procs = root._procs;
        procs[key] = proc;
        proc.running = true;
    }

    function cancelDownload(key) {
        const proc = root._procs[key];
        if (proc) {
            proc.cancelled = true;
            proc.running = false;
        }
    }

    function dismissDownload(key) {
        root.cancelDownload(key);
        root.downloads = root.downloads.filter(d => d.key !== key);
    }

    function clearFinished() {
        root.downloads = root.downloads.filter(d => d.status === "downloading" || d.status === "processing");
    }

    function _update(key, changes) {
        root.downloads = root.downloads.map(d => d.key === key ? Object.assign({}, d, changes) : d);
    }

    function _onLine(key, line) {
        if (line.startsWith("QSPROG ")) {
            const parts = line.slice(7).split("|").map(s => s.trim());
            const percent = parseFloat(parts[0]) || 0;
            root._update(key, {
                "percent": percent / 100,
                "speed": parts[1] && parts[1] !== "NA" && !parts[1].startsWith("Unknown") ? parts[1] : "",
                "eta": parts[2] && parts[2] !== "NA" && !parts[2].startsWith("Unknown") ? parts[2] : "",
                "status": percent >= 100 ? "processing" : "downloading"
            });
        } else if (line.startsWith("QSDONE ")) {
            root._update(key, {
                "path": line.slice(7).trim()
            });
        }
    }

    function _onExit(key, exitCode, cancelled, errText) {
        const item = root.downloads.find(d => d.key === key);
        let procs = root._procs;
        delete procs[key];
        if (!item)
            return;
        if (cancelled) {
            root._update(key, { "status": "cancelled" });
        } else if (exitCode === 0 && item.path) {
            root._update(key, { "status": "done", "percent": 1 });
            MusicLibrary.rescan();
            Quickshell.execDetached(["notify-send", "-a", "Music", "-i", "audio-x-generic", Translation.tr("Download complete"), item.title]);
        } else {
            const lines = errText.trim().split("\n").filter(l => l.startsWith("ERROR"));
            root._update(key, {
                "status": "error",
                "error": lines.length > 0 ? lines[lines.length - 1].replace(/^ERROR:\s*/, "") : Translation.tr("Download failed")
            });
        }
    }

    Component {
        id: downloadProc
        Process {
            id: proc
            property string key
            property bool cancelled: false
            stdout: SplitParser {
                onRead: line => root._onLine(proc.key, line)
            }
            stderr: StdioCollector {
                id: dlErr
            }
            onExited: (exitCode, exitStatus) => {
                root._onExit(proc.key, exitCode, proc.cancelled, dlErr.text);
                proc.destroy();
            }
        }
    }
}
