pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.modules.common.functions
import qs.services
import qs.music

// Direct download manager for ii Music (single songs, albums, and playlists).
// Reads and writes shared preferences directly in the extension's own config file:
// ~/.config/illogical-impulse/extensions/music-downloader.json (edited in Settings -> Hyprland -> Extensions).
Singleton {
    id: root

    readonly property string configDir: FileUtils.trimFileProtocol(`${Directories.shellConfig}/extensions`)
    readonly property string configPath: `${root.configDir}/music-downloader.json`
    readonly property string defaultPath: FileUtils.trimFileProtocol(`${Directories.home}/Music/ii-music`)
    readonly property string toastGroup: "music-download"
    readonly property int maxCollectionPages: 25
    readonly property int maxCollectionTracks: 1000
    readonly property real lowSpaceReserveBytes: 200 * 1024 * 1024
    readonly property real defaultTrackSeconds: 210

    property var _extPrefs: ({})
    property string _pendingSaveJson: ""
    property bool _savingConfig: false

    readonly property var rawPrefs: root._extPrefs ?? ({})
    readonly property bool configured: Boolean(rawPrefs.configured)
    readonly property string path: String(rawPrefs.path || "").trim() || defaultPath
    readonly property string mediaType: rawPrefs.mediaType === "video" ? "video" : "audio"
    readonly property string audioFormat: ["mp3", "m4a", "opus", "ogg", "flac", "best"].includes(rawPrefs.audioFormat)
        ? rawPrefs.audioFormat : "mp3"
    readonly property int audioBitrate: [0, 128, 192, 320].includes(Number(rawPrefs.audioBitrate))
        ? Number(rawPrefs.audioBitrate) : 320
    readonly property string organization: rawPrefs.organization === "flat" ? "flat" : "subfolder"
    readonly property bool writeM3u: Boolean(rawPrefs.writeM3u)
    readonly property bool embedMetadata: rawPrefs.embedMetadata === undefined ? true : Boolean(rawPrefs.embedMetadata)
    readonly property bool embedCoverArt: rawPrefs.embedCoverArt === undefined ? true : Boolean(rawPrefs.embedCoverArt)

    property var pendingSetupItem: null
    property var pendingSetupTracks: null
    property int _setupSeq: 0
    property var jobQueue: []
    property var activeJob: null
    property bool resolving: false
    property bool isDownloading: false
    property int currentIndex: 0
    property int totalTracks: 0
    property int trackPercent: 0
    property string currentTrackTitle: ""
    property string lastTargetDir: ""
    property real lastEstimatedBytes: 0
    property real lastFreeBytes: -1
    property string lastSpaceStatus: "unknown"
    property int _jobSeq: 0

    // Internal tracking for the running worker process
    property string _activeTargetDir: ""
    property int _activeDownloaded: 0
    property int _activeSkipped: 0
    property int _activeFailed: 0
    property real _activeTotalBytes: 0
    property bool _activeCancelled: false
    property bool _activeGotTerminalEvent: false
    property string _activePayload: ""

    // Disk probe queue (single lightweight stdlib Process, never drops overlapping probes)
    property var _diskCallback: null
    property var _pendingDiskProbe: null

    readonly property bool busy: resolving || isDownloading
    readonly property int queuedCount: jobQueue.length
    readonly property int activeCount: (isDownloading ? 1 : 0) + jobQueue.length
    readonly property string historyPath: FileUtils.trimFileProtocol(`${Directories.appsState}/music-downloads-history.json`)
    readonly property int maxHistoryEntries: 200

    property var history: []
    property string _pendingHistoryJson: ""

    signal setupRequested(var item, var prefs, var initialTracks, bool resolvingTracks)
    signal setupTracksReady(var tracks, bool failed)
    signal panelRequested()
    signal downloadFinished()

    function openPanel(): void {
        root.panelRequested();
    }

    function _loadHistoryText(raw: string): void {
        if (!raw || !raw.trim()) {
            root.history = [];
            return;
        }
        try {
            const parsed = JSON.parse(raw);
            if (Array.isArray(parsed))
                root.history = parsed.slice(0, root.maxHistoryEntries);
        } catch (_) {}
    }

    function _saveHistory(): void {
        root._pendingHistoryJson = JSON.stringify(root.history.slice(0, root.maxHistoryEntries), null, 2) + "\n";
        if (!historyDirProc.running)
            historyDirProc.running = true;
    }

    function _recordHistory(job, status, downloaded, skipped, failed, total, bytes, targetDir, error): void {
        if (!job) return;
        const entry = {
            id: job.id || Date.now(),
            kind: String(job.kind || "song"),
            title: String(job.title || ""),
            status: String(status || "done"),
            downloaded: Number(downloaded || 0),
            skipped: Number(skipped || 0),
            failed: Number(failed || 0),
            total: Number(total || (job.tracks ? job.tracks.length : 1)),
            bytes: Number(bytes || 0),
            targetDir: String(targetDir || root._activeTargetDir || root.path),
            format: job.prefs?.mediaType === "video" ? "MP4" : String(job.prefs?.audioFormat || "mp3").toUpperCase(),
            error: String(error || ""),
            at: Date.now()
        };
        root.history = [entry].concat(root.history).slice(0, root.maxHistoryEntries);
        root._saveHistory();
    }

    function clearHistory(): void {
        root.history = [];
        root._saveHistory();
    }

    readonly property FileView historyFile: FileView {
        id: historyFile
        path: root.historyPath
        blockLoading: true
        atomicWrites: true
        printErrors: false
        onLoaded: root._loadHistoryText(text())
        onLoadFailed: root.history = []
    }

    readonly property Process historyDirProc: Process {
        id: historyDirProc
        command: ["sh", "-c", 'exec 9>&-; mkdir -p -- "$1"', "sh", FileUtils.trimFileProtocol(Directories.appsState)]
        onExited: code => {
            if (code === 0 && root._pendingHistoryJson.length > 0) {
                historyFile.setText(root._pendingHistoryJson);
                root._pendingHistoryJson = "";
            }
        }
    }

    function _loadConfigText(raw: string): void {
        if (!raw || !raw.trim()) {
            root._extPrefs = ({});
            return;
        }
        try {
            const parsed = JSON.parse(raw);
            if (parsed && typeof parsed === "object")
                root._extPrefs = parsed;
        } catch (_) {}
    }

    readonly property FileView extConfigFile: FileView {
        id: extConfigFile
        path: root.configPath
        watchChanges: true
        atomicWrites: true
        blockLoading: true
        printErrors: false
        onFileChanged: if (!root._savingConfig) reload()
        onLoaded: root._loadConfigText(text())
        onLoadFailed: root._extPrefs = ({})
    }

    readonly property Process configDirProc: Process {
        id: configDirProc
        command: ["sh", "-c", 'exec 9>&-; mkdir -p -- "$1"', "sh", root.configDir]
        onExited: code => {
            if (code === 0 && root._pendingSaveJson.length > 0) {
                extConfigFile.setText(root._pendingSaveJson);
                root._pendingSaveJson = "";
            }
            root._savingConfig = false;
        }
    }

    Component.onCompleted: {
        root._loadConfigText(extConfigFile.text());
        root._loadHistoryText(historyFile.text());
    }

    function currentPrefs() {
        return {
            configured: root.configured,
            path: root.path,
            mediaType: root.mediaType,
            audioFormat: root.audioFormat,
            audioBitrate: root.audioBitrate,
            organization: root.organization,
            writeM3u: root.writeM3u,
            embedMetadata: root.embedMetadata,
            embedCoverArt: root.embedCoverArt
        };
    }

    function savePreferences(prefs): void {
        if (!prefs)
            return;
        const cleanPath = String(prefs.path || "").trim() || root.defaultPath;
        const cleanType = prefs.mediaType === "video" ? "video" : "audio";
        const cleanFormat = ["mp3", "m4a", "opus", "ogg", "flac", "best"].includes(prefs.audioFormat)
            ? prefs.audioFormat : "mp3";
        const cleanBitrate = [0, 128, 192, 320].includes(Number(prefs.audioBitrate))
            ? Number(prefs.audioBitrate) : 320;
        const cleanOrg = prefs.organization === "flat" ? "flat" : "subfolder";
        const updates = {
            configured: Boolean(prefs.configured),
            path: cleanPath,
            mediaType: cleanType,
            audioFormat: cleanFormat,
            audioBitrate: cleanBitrate,
            organization: cleanOrg,
            writeM3u: Boolean(prefs.writeM3u),
            embedMetadata: Boolean(prefs.embedMetadata),
            embedCoverArt: Boolean(prefs.embedCoverArt)
        };
        root._extPrefs = updates;
        root._pendingSaveJson = JSON.stringify(updates, null, 2) + "\n";
        root._savingConfig = true;
        if (!configDirProc.running)
            configDirProc.running = true;
    }

    function setPreference(key: string, value): void {
        const next = root.currentPrefs();
        switch (key) {
        case "configured":
        case "writeM3u":
        case "embedMetadata":
        case "embedCoverArt":
            next[key] = Boolean(value);
            break;
        case "path":
            next.path = String(value || "").trim() || root.defaultPath;
            break;
        case "mediaType":
            next.mediaType = value === "video" ? "video" : "audio";
            break;
        case "audioFormat":
            next.audioFormat = ["mp3", "m4a", "opus", "ogg", "flac", "best"].includes(value) ? value : "mp3";
            break;
        case "audioBitrate":
            next.audioBitrate = [0, 128, 192, 320].includes(Number(value)) ? Number(value) : 320;
            break;
        case "organization":
            next.organization = value === "flat" ? "flat" : "subfolder";
            break;
        default:
            return;
        }
        root.savePreferences(next);
    }

    function isOnlineVideoId(id): bool {
        const s = String(id || "").trim();
        return /^[A-Za-z0-9_-]{11}$/.test(s);
    }

    function canDownloadTrack(item): bool {
        if (!item) return false;
        const vid = String(item.videoId || "").trim();
        return isOnlineVideoId(vid) && MusicSources.sourceKindOf(vid) === "online";
    }

    function canDownloadCollection(item): bool {
        if (!item || item.videoId) return false;
        const id = String(item.browseId || item.playlistId || item.id || "").trim();
        if (!id) return false;
        if (id.startsWith("local:") || id.startsWith("jf-") || id.startsWith("pl:") || id.startsWith("m3u:"))
            return false;
        if (!MusicSources.online)
            return false;
        if (item.type === "album" && !!item.browseId)
            return true;
        if (item.type === "playlist" && !!(item.playlistId || item.id))
            return true;
        return !!item.playlistId && item.type !== "artist" && item.type !== "podcast";
    }

    function formatBytes(bytes): string {
        const b = Number(bytes);
        if (!isFinite(b) || b <= 0) return "0 B";
        const units = ["B", "KB", "MB", "GB", "TB"];
        let val = b;
        let idx = 0;
        while (val >= 1024 && idx < units.length - 1) {
            val /= 1024;
            idx++;
        }
        if (idx === 0) return Math.round(val) + " B";
        const decimals = val >= 100 || idx === 1 ? 0 : (val >= 10 ? 1 : 2);
        return val.toFixed(decimals) + " " + units[idx];
    }

    function trackDurationSeconds(track): real {
        if (!track) return 0;
        if (typeof track.duration === "number" && track.duration > 0)
            return track.duration;
        if (typeof track.durationSeconds === "number" && track.durationSeconds > 0)
            return track.durationSeconds;
        if (typeof track.durationMs === "number" && track.durationMs > 0)
            return track.durationMs / 1000;
        if (typeof track.duration === "string" && track.duration.indexOf(":") >= 0) {
            const parts = track.duration.trim().split(":").map(Number);
            if (parts.every(n => isFinite(n) && n >= 0)) {
                let sec = 0;
                for (let i = 0; i < parts.length; i++)
                    sec = sec * 60 + parts[i];
                return sec;
            }
        }
        return 0;
    }

    function estimateTrackBytes(track, prefs): real {
        const p = prefs || root.currentPrefs();
        const mediaType = p.mediaType === "video" ? "video" : "audio";
        const audioFormat = String(p.audioFormat || "mp3");
        const audioBitrate = Number(p.audioBitrate ?? 320);
        const embedCover = p.embedCoverArt === undefined ? true : Boolean(p.embedCoverArt);
        const dur = root.trackDurationSeconds(track);
        const seconds = dur > 0 ? dur : root.defaultTrackSeconds;

        let bytesPerSec = 40000;
        let margin = 1.02;
        if (mediaType === "video") {
            bytesPerSec = 225000; // ~1.8 Mbps typical MP4 music video + audio
            margin = 1.1;
        } else if (audioFormat === "flac") {
            bytesPerSec = 112500; // ~900 kbps average lossless music
            margin = 1.08;
        } else if (audioFormat === "best") {
            bytesPerSec = 20000; // ~160 kbps typical YouTube Opus/AAC
            margin = 1.08;
        } else if (audioBitrate > 0) {
            bytesPerSec = (audioBitrate * 1000) / 8;
            margin = 1.02;
        } else {
            // Best VBR estimate per lossy codec
            switch (audioFormat) {
            case "mp3": bytesPerSec = 30625; break; // ~245 kbps
            case "m4a": bytesPerSec = 24000; break; // ~192 kbps
            case "ogg": bytesPerSec = 24000; break; // ~192 kbps
            case "opus": bytesPerSec = 20000; break; // ~160 kbps
            default: bytesPerSec = 24000; break;
            }
            margin = 1.08;
        }
        const overhead = embedCover ? 262144 : 16384;
        return Math.round((seconds * bytesPerSec + overhead) * margin);
    }

    function estimateTracks(tracks, prefs) {
        const list = Array.isArray(tracks) ? tracks : [];
        let totalBytes = 0;
        let totalSeconds = 0;
        let unknownCount = 0;
        for (let i = 0; i < list.length; i++) {
            const d = root.trackDurationSeconds(list[i]);
            if (d > 0) totalSeconds += d;
            else {
                totalSeconds += root.defaultTrackSeconds;
                unknownCount++;
            }
            totalBytes += root.estimateTrackBytes(list[i], prefs);
        }
        return {
            bytes: totalBytes,
            trackCount: list.length,
            totalSeconds: totalSeconds,
            unknownCount: unknownCount,
            hasUnknownDuration: unknownCount > 0
        };
    }

    function spaceStatus(estimatedBytes, freeBytes): string {
        const est = Number(estimatedBytes);
        const free = Number(freeBytes);
        if (!isFinite(free) || free < 0) return "unknown";
        if (est > free) return "insufficient";
        if (free - est < root.lowSpaceReserveBytes) return "low";
        return "ok";
    }

    function probeDisk(dirPath, cb): void {
        const target = String(dirPath || root.path).trim() || root.defaultPath;
        const callback = typeof cb === "function" ? cb : null;
        if (diskProc.running) {
            root._pendingDiskProbe = { path: target, cb: callback };
            return;
        }
        root._diskCallback = callback;
        diskProc.command = ["sh", "-c", 'exec 9>&-; exec python3 "$1" "$2"', "sh", Directories.scriptPath + "/ytmusic/disk_space.py", target];
        diskProc.running = true;
    }

    function requestDownload(item): void {
        if (!canDownloadTrack(item) && !canDownloadCollection(item)) {
            MusicStore.toast(Translation.tr("This item cannot be downloaded."), "error", "error", "", null, root.toastGroup);
            return;
        }
        if (!root.configured) {
            root._openSetupDialog(item, root.currentPrefs(), null);
            return;
        }
        root._enqueueItem(item, null, false);
    }

    function _openSetupDialog(item, prefs, knownTracks): void {
        const seq = ++root._setupSeq;
        root.pendingSetupItem = item;
        const isTrack = canDownloadTrack(item);
        const initialTracks = isTrack ? [item] : (Array.isArray(knownTracks) ? knownTracks : []);
        const needResolve = !isTrack && initialTracks.length === 0;
        root.pendingSetupTracks = needResolve ? null : initialTracks;
        root.setupRequested(item, prefs || root.currentPrefs(), initialTracks, needResolve);
        if (!needResolve)
            return;
        const kind = item.type === "album" ? "album" : "playlist";
        const collectionId = String(kind === "album" ? item.browseId : (item.playlistId || item.id || "")).trim();
        const title = String(item.title || (kind === "album" ? Translation.tr("Album") : Translation.tr("Playlist"))).trim();
        root._fetchAllTracks(kind, collectionId, title, "", [], 0, tracks => {
            if (seq !== root._setupSeq)
                return;
            root.pendingSetupTracks = Array.isArray(tracks) ? tracks : [];
            root.setupTracksReady(root.pendingSetupTracks, false);
        }, true, () => {
            if (seq !== root._setupSeq)
                return;
            root.pendingSetupTracks = [];
            root.setupTracksReady([], true);
        });
    }

    function confirmSetup(prefs): void {
        const item = root.pendingSetupItem;
        const knownTracks = root.pendingSetupTracks;
        root._setupSeq++;
        root.pendingSetupItem = null;
        root.pendingSetupTracks = null;
        root.savePreferences(Object.assign({}, prefs, { configured: true }));
        if (item)
            root._enqueueItem(item, knownTracks, true);
    }

    function cancelSetup(): void {
        root._setupSeq++;
        root.pendingSetupItem = null;
        root.pendingSetupTracks = null;
    }

    function openFolder(dirPath): void {
        const target = String(dirPath || root.lastTargetDir || root.path).trim();
        if (!target) return;
        Quickshell.execDetached(["sh", "-c", 'exec 9>&-; mkdir -p -- "$1" && xdg-open "$1"', "sh", target]);
    }

    function cancel(): void {
        root.jobQueue = [];
        if (worker.running) {
            root._activeCancelled = true;
            worker.signal(2); // SIGINT -> download_music.py cleans up .part files and exits
        } else if (root.activeJob) {
            root.activeJob = null;
            root.isDownloading = false;
        }
    }

    function shutdown(): void {
        root.cancel();
    }

    function _trackPayload(item, index, total, fallbackAlbum) {
        const artists = Array.isArray(item.artists)
            ? item.artists.map(a => typeof a === "string" ? a : (a?.name || "")).filter(Boolean).join(", ")
            : "";
        const artistText = String(item.artistsText || artists || item.artist || "").trim();
        const albumName = typeof item.album === "string"
            ? item.album
            : String(item.album?.name || fallbackAlbum || "").trim();
        return {
            videoId: String(item.videoId || "").trim(),
            title: String(item.title || "").trim(),
            artist: artistText,
            album: albumName,
            duration: Math.round(root.trackDurationSeconds(item)),
            trackNumber: index + 1,
            totalTracks: total
        };
    }

    function _checkSpaceAndEnqueue(item, kind, title, tracks, prefs, skipLowPrompt): void {
        const est = root.estimateTracks(tracks, prefs);
        root.probeDisk(prefs.path, disk => {
            const freeBytes = disk?.ok ? Number(disk.freeBytes) : -1;
            const status = root.spaceStatus(est.bytes, freeBytes);
            root.lastEstimatedBytes = est.bytes;
            root.lastFreeBytes = freeBytes;
            root.lastSpaceStatus = status;

            const pushNow = () => {
                const payloadTracks = tracks.map((t, idx) => root._trackPayload(t, idx, tracks.length, kind === "album" ? title : ""));
                root._pushJob({
                    id: ++root._jobSeq,
                    kind: kind,
                    title: title,
                    tracks: payloadTracks,
                    prefs: prefs,
                    estimatedBytes: est.bytes,
                    freeBytes: freeBytes
                });
            };

            if (status === "insufficient") {
                const shortBy = Math.max(0, est.bytes - freeBytes);
                MusicStore.confirm({
                    icon: "sd_storage",
                    danger: true,
                    title: Translation.tr("Not enough storage space"),
                    body: Translation.tr("Downloading “%1” needs about %2, but only %3 is available. Free up space, lower the quality, or choose another folder.")
                        .arg(title)
                        .arg(root.formatBytes(est.bytes))
                        .arg(root.formatBytes(freeBytes)),
                    extraText: Translation.tr("Need about %1 more · %2").arg(root.formatBytes(shortBy)).arg(prefs.path),
                    action: Translation.tr("Change settings"),
                    actionIcon: "tune",
                    run: () => root._openSetupDialog(item, prefs, kind === "song" ? null : tracks)
                });
                return;
            }
            if (status === "low" && !skipLowPrompt) {
                const remaining = Math.max(0, freeBytes - est.bytes);
                MusicStore.confirm({
                    icon: "warning",
                    danger: false,
                    title: Translation.tr("Low storage space"),
                    body: Translation.tr("Downloading “%1” needs about %2 out of %3 available, leaving roughly %4 free. Continue anyway?")
                        .arg(title)
                        .arg(root.formatBytes(est.bytes))
                        .arg(root.formatBytes(freeBytes))
                        .arg(root.formatBytes(remaining)),
                    action: Translation.tr("Download anyway"),
                    actionIcon: "download",
                    run: pushNow
                });
                return;
            }
            pushNow();
        });
    }

    function _enqueueItem(item, knownTracks, skipLowPrompt): void {
        const prefsSnapshot = root.currentPrefs();
        if (canDownloadTrack(item)) {
            const title = String(item.title || item.videoId).trim();
            root._checkSpaceAndEnqueue(item, "song", title, [item], prefsSnapshot, Boolean(skipLowPrompt));
            return;
        }

        const kind = item.type === "album" ? "album" : "playlist";
        const collectionId = String(kind === "album" ? item.browseId : (item.playlistId || item.id || "")).trim();
        const title = String(item.title || (kind === "album" ? Translation.tr("Album") : Translation.tr("Playlist"))).trim();
        if (Array.isArray(knownTracks) && knownTracks.length > 0) {
            root._checkSpaceAndEnqueue(item, kind, title, knownTracks, prefsSnapshot, Boolean(skipLowPrompt));
            return;
        }
        root.resolving = true;
        MusicStore.toast(Translation.tr("Preparing download of “%1”…").arg(title), "download", "info", "", null, root.toastGroup);
        root._fetchAllTracks(kind, collectionId, title, "", [], 0, tracks => {
            root.resolving = false;
            if (!tracks || tracks.length === 0) {
                MusicStore.toast(
                    Translation.tr("Could not download “%1”: no downloadable songs found").arg(title),
                    "error", "error", "", null, root.toastGroup
                );
                return;
            }
            root._checkSpaceAndEnqueue(item, kind, title, tracks, prefsSnapshot, Boolean(skipLowPrompt));
        }, false, null);
    }

    function _fetchAllTracks(kind, collectionId, title, cursor, acc, pageNum, doneCb, silent, failCb): void {
        if (pageNum >= root.maxCollectionPages || acc.length >= root.maxCollectionTracks) {
            doneCb(acc);
            return;
        }
        MusicStore.backend.browse(kind, { id: collectionId }, "", cursor, result => {
            if (!result?.ok) {
                if (acc.length > 0) {
                    doneCb(acc);
                } else {
                    if (!silent) {
                        const reason = MusicPlayer.describeError({ kind: result?.error || "" }) || Translation.tr("could not load track list");
                        MusicStore.toast(
                            Translation.tr("Could not download “%1”: %2").arg(title).arg(reason),
                            "error", "error", "", null, root.toastGroup
                        );
                        root.resolving = false;
                    }
                    if (typeof failCb === "function")
                        failCb();
                }
                return;
            }
            const data = result.data;
            const list = Array.isArray(data) ? data : (data?.tracks || data?.items || []);
            const nextAcc = acc.slice();
            for (const row of list) {
                if (row && root.isOnlineVideoId(row.videoId) && MusicSources.sourceKindOf(row.videoId) === "online") {
                    nextAcc.push(row);
                    if (nextAcc.length >= root.maxCollectionTracks)
                        break;
                }
            }
            const nextCursor = String(result.cursor || data?.cursor || "").trim();
            const hasMore = data?.hasMore !== false && nextCursor.length > 0 && nextCursor !== cursor;
            if (hasMore && nextAcc.length < root.maxCollectionTracks && pageNum + 1 < root.maxCollectionPages) {
                root._fetchAllTracks(kind, collectionId, title, nextCursor, nextAcc, pageNum + 1, doneCb);
            } else {
                doneCb(nextAcc);
            }
        });
    }

    function _pushJob(job): void {
        if (root.activeJob) {
            root.jobQueue = root.jobQueue.concat([job]);
            MusicStore.toast(
                Translation.tr("Queued “%1” for download").arg(job.title),
                "download", "info", "", null, root.toastGroup
            );
            return;
        }
        root._startJob(job);
    }

    function _startJob(job): void {
        root.activeJob = job;
        root.isDownloading = true;
        root.currentIndex = 0;
        root.totalTracks = job.tracks.length;
        root.trackPercent = 0;
        root.currentTrackTitle = job.tracks[0]?.title || job.title;
        root._activeTargetDir = job.prefs.path;
        root._activeDownloaded = 0;
        root._activeSkipped = 0;
        root._activeFailed = 0;
        root._activeTotalBytes = 0;
        root._activeCancelled = false;
        root._activeGotTerminalEvent = false;
        root._activePayload = JSON.stringify({
            kind: job.kind,
            title: job.title,
            tracks: job.tracks,
            prefs: job.prefs
        }) + "\n";

        const sizeNote = (job.estimatedBytes > 0)
            ? (job.freeBytes >= 0
                ? " (~" + root.formatBytes(job.estimatedBytes) + " · " + Translation.tr("%1 free").arg(root.formatBytes(job.freeBytes)) + ")"
                : " (~" + root.formatBytes(job.estimatedBytes) + ")")
            : "";

        if (job.kind === "song") {
            MusicStore.toast(
                Translation.tr("Downloading “%1”%2…").arg(job.title).arg(sizeNote),
                "downloading", "info",
                Translation.tr("Cancel"), () => root.cancel(),
                root.toastGroup
            );
        } else {
            MusicStore.toast(
                Translation.tr("Downloading %1 songs from “%2”%3…").arg(job.tracks.length).arg(job.title).arg(sizeNote),
                "downloading", "info",
                Translation.tr("Cancel"), () => root.cancel(),
                root.toastGroup
            );
        }
        worker.running = true;
    }

    function _startNextIfQueued(): void {
        if (root.jobQueue.length === 0)
            return;
        const nextJob = root.jobQueue[0];
        root.jobQueue = root.jobQueue.slice(1);
        root._startJob(nextJob);
    }

    function _errorLabel(reason: string): string {
        switch (reason) {
        case "age_restricted": return Translation.tr("age-restricted");
        case "unavailable": return Translation.tr("unavailable");
        case "network": return Translation.tr("network error");
        case "no_space": return Translation.tr("not enough disk space");
        case "mkdir_failed": return Translation.tr("cannot create download folder");
        default: return Translation.tr("download failed");
        }
    }

    function _handleEvent(line: string): void {
        let msg;
        try {
            msg = JSON.parse(line);
        } catch (_) {
            return;
        }
        const ev = msg?.event;
        const job = root.activeJob;
        if (!ev || !job) return;

        if (ev === "start") {
            root._activeTargetDir = String(msg.targetDir || root._activeTargetDir);
            root.lastTargetDir = root._activeTargetDir;
            root.totalTracks = Number(msg.total || root.totalTracks);
        } else if (ev === "trackStart") {
            root.currentIndex = Number(msg.index || 0);
            root.totalTracks = Number(msg.total || root.totalTracks);
            root.trackPercent = 0;
            root.currentTrackTitle = String(msg.title || job.title);
            if (job.kind !== "song" && root.totalTracks > 1) {
                MusicStore.toast(
                    Translation.tr("Downloading %1/%2: %3").arg(root.currentIndex + 1).arg(root.totalTracks).arg(root.currentTrackTitle),
                    "downloading", "info",
                    Translation.tr("Cancel"), () => root.cancel(),
                    root.toastGroup
                );
            }
        } else if (ev === "progress") {
            root.trackPercent = Number(msg.percent || 0);
        } else if (ev === "trackDone") {
            if (msg.skipped) root._activeSkipped++;
            else {
                root._activeDownloaded++;
                if (Number(msg.bytes) > 0)
                    root._activeTotalBytes += Number(msg.bytes);
            }
        } else if (ev === "trackError") {
            root._activeFailed++;
            if (job.kind === "song" || msg.reason === "no_space") {
                MusicStore.toast(
                    Translation.tr("Could not download “%1” (%2)").arg(job.title).arg(root._errorLabel(String(msg.reason || ""))),
                    "error", "error", "", null, root.toastGroup
                );
            }
        } else if (ev === "done") {
            root._activeGotTerminalEvent = true;
            const targetDir = String(msg.targetDir || root._activeTargetDir || root.path);
            root.lastTargetDir = targetDir;
            const dl = Number(msg.downloaded || 0);
            const sk = Number(msg.skipped || 0);
            const fl = Number(msg.failed || 0);
            const tot = Number(msg.total || job.tracks.length);
            const savedBytes = Number(msg.totalBytes ?? root._activeTotalBytes ?? 0);
            const savedNote = savedBytes > 0 ? " (" + root.formatBytes(savedBytes) + ")" : "";
            const okCount = dl + sk;
            const histStatus = okCount === 0 ? "failed" : (fl > 0 ? "partial" : (sk > 0 && dl === 0 ? "skipped" : "done"));
            root._recordHistory(job, histStatus, dl, sk, fl, tot, savedBytes, targetDir, "");
            if (dl > 0)
                root.downloadFinished();

            if (job.kind === "song") {
                if (dl > 0) {
                    MusicStore.toast(
                        Translation.tr("Downloaded “%1”%2").arg(job.title).arg(savedNote),
                        "download_done", "info",
                        Translation.tr("Open folder"), () => root.openFolder(targetDir),
                        root.toastGroup
                    );
                } else if (sk > 0) {
                    MusicStore.toast(
                        Translation.tr("“%1” is already downloaded").arg(job.title),
                        "download_done", "info",
                        Translation.tr("Open folder"), () => root.openFolder(targetDir),
                        root.toastGroup
                    );
                }
            } else {
                const ok = dl + sk;
                if (ok > 0) {
                    let summary = fl > 0
                        ? Translation.tr("Downloaded %1 of %2 from “%3”%4 (%5 failed)").arg(ok).arg(tot).arg(job.title).arg(savedNote).arg(fl)
                        : (sk > 0 && dl === 0
                            ? Translation.tr("All %1 songs from “%2” are already downloaded").arg(sk).arg(job.title)
                            : Translation.tr("Downloaded %1 songs from “%2”%3").arg(ok).arg(job.title).arg(savedNote));
                    MusicStore.toast(
                        summary,
                        "download_done", "info",
                        Translation.tr("Open folder"), () => root.openFolder(targetDir),
                        root.toastGroup
                    );
                } else {
                    MusicStore.toast(
                        Translation.tr("Could not download “%1”").arg(job.title),
                        "error", "error", "", null, root.toastGroup
                    );
                }
            }
        } else if (ev === "cancelled") {
            root._activeGotTerminalEvent = true;
            root._recordHistory(job, "cancelled", root._activeDownloaded, root._activeSkipped, root._activeFailed, root.totalTracks, root._activeTotalBytes, root._activeTargetDir, "");
            if (root._activeDownloaded > 0)
                root.downloadFinished();
            MusicStore.toast(
                Translation.tr("Download cancelled"),
                "cancel", "info", "", null, root.toastGroup
            );
        } else if (ev === "error") {
            root._activeGotTerminalEvent = true;
            const errText = root._errorLabel(String(msg.reason || ""));
            root._recordHistory(job, "failed", root._activeDownloaded, root._activeSkipped, Math.max(1, root._activeFailed), root.totalTracks, root._activeTotalBytes, root._activeTargetDir, errText);
            MusicStore.toast(
                Translation.tr("Could not download “%1” (%2)").arg(job.title).arg(errText),
                "error", "error", "", null, root.toastGroup
            );
        }
    }

    readonly property Process diskProc: Process {
        id: diskProc
        stdout: StdioCollector { id: diskOut }
        onExited: code => {
            let result = { ok: false, freeBytes: -1, totalBytes: -1, checkedPath: "", mountPoint: "" };
            if (code === 0) {
                try {
                    const parsed = JSON.parse(String(diskOut.text || "").trim());
                    if (parsed && parsed.ok)
                        result = parsed;
                } catch (_) {}
            }
            const cb = root._diskCallback;
            root._diskCallback = null;
            if (typeof cb === "function")
                cb(result);
            if (root._pendingDiskProbe) {
                const next = root._pendingDiskProbe;
                root._pendingDiskProbe = null;
                Qt.callLater(() => root.probeDisk(next.path, next.cb));
            }
        }
    }

    readonly property Process worker: Process {
        id: worker
        command: [Directories.scriptPath + "/ytmusic/worker", "--download"]
        stdinEnabled: true
        stdout: SplitParser { onRead: data => root._handleEvent(data) }
        onStarted: {
            if (root._activePayload.length > 0) {
                worker.write(root._activePayload);
                root._activePayload = "";
            }
        }
        onExited: code => {
            const job = root.activeJob;
            const gotTerminal = root._activeGotTerminalEvent;
            const cancelled = root._activeCancelled;
            root.activeJob = null;
            root.isDownloading = false;
            root._activePayload = "";
            root._activeCancelled = false;
            root._activeGotTerminalEvent = false;
            if (job && !gotTerminal) {
                if (cancelled) {
                    MusicStore.toast(Translation.tr("Download cancelled"), "cancel", "info", "", null, root.toastGroup);
                } else if (code !== 0) {
                    MusicStore.toast(
                        Translation.tr("Could not download “%1”").arg(job.title),
                        "error", "error", "", null, root.toastGroup
                    );
                }
            }
            Qt.callLater(() => root._startNextIfQueued());
        }
    }
}
