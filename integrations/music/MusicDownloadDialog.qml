pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.services
import qs.music

// First-time download preferences dialog inside ii Music.
// Matches MusicDialog tokens (colFloatingSurface, bannerRadius, Cookie9Sided icon)
// and offers the same options available under Settings -> Media & Music.
Item {
    id: root
    property bool open: false
    property var targetItem: null

    property var tracks: []
    property bool resolvingTracks: false
    property bool tracksFailed: false
    property real freeBytes: -1
    property real totalDiskBytes: -1
    property string mountPoint: ""
    property bool checkingDisk: false
    property int _probeSeq: 0

    property string downloadPath: ""
    property string mediaType: "audio"
    property string audioFormat: "mp3"
    property int audioBitrate: 320
    property string organization: "subfolder"
    property bool writeM3u: false
    property bool embedMetadata: true
    property bool embedCoverArt: true

    readonly property bool isLossy: ["mp3", "m4a", "opus", "ogg"].includes(root.audioFormat)
    readonly property var estimate: MusicDownloads.estimateTracks(root.tracks, {
        mediaType: root.mediaType,
        audioFormat: root.audioFormat,
        audioBitrate: root.audioBitrate,
        embedCoverArt: root.embedCoverArt
    })
    readonly property string spaceState: (root.resolvingTracks || root.tracks.length === 0)
        ? "pending"
        : MusicDownloads.spaceStatus(root.estimate.bytes, root.freeBytes)
    readonly property bool insufficientSpace: root.spaceState === "insufficient"
    readonly property string targetLabel: {
        const it = root.targetItem;
        if (!it) return "";
        const title = String(it.title || "").trim();
        if (it.videoId) return title;
        const kindLabel = it.type === "album" ? Translation.tr("Album") : Translation.tr("Playlist");
        return title ? (kindLabel + " · " + title) : kindLabel;
    }

    anchors.fill: parent
    z: 42
    visible: root.open

    onDownloadPathChanged: {
        if (root.open)
            diskProbeTimer.restart();
    }

    function refreshDiskSpace(): void {
        if (!root.open) return;
        const seq = ++root._probeSeq;
        root.checkingDisk = true;
        MusicDownloads.probeDisk(root.downloadPath, res => {
            if (!root.open || seq !== root._probeSeq)
                return;
            root.checkingDisk = false;
            if (res?.ok) {
                root.freeBytes = Number(res.freeBytes);
                root.totalDiskBytes = Number(res.totalBytes);
                root.mountPoint = String(res.mountPoint || "");
            } else {
                root.freeBytes = -1;
                root.totalDiskBytes = -1;
                root.mountPoint = "";
            }
        });
    }

    function setTracks(trackList, failed): void {
        root.resolvingTracks = false;
        root.tracksFailed = Boolean(failed);
        root.tracks = Array.isArray(trackList) ? trackList : [];
    }

    function show(item, prefs, initialTracks, isResolving): void {
        const p = prefs || MusicDownloads.currentPrefs();
        root.targetItem = item || null;
        root.tracks = Array.isArray(initialTracks) ? initialTracks : (item?.videoId ? [item] : []);
        root.resolvingTracks = Boolean(isResolving);
        root.tracksFailed = false;
        root.freeBytes = -1;
        root.totalDiskBytes = -1;
        root.mountPoint = "";
        root.downloadPath = String(p.path || MusicDownloads.defaultPath);
        root.mediaType = p.mediaType === "video" ? "video" : "audio";
        root.audioFormat = String(p.audioFormat || "mp3");
        root.audioBitrate = Number(p.audioBitrate ?? 320);
        root.organization = p.organization === "flat" ? "flat" : "subfolder";
        root.writeM3u = Boolean(p.writeM3u);
        root.embedMetadata = p.embedMetadata === undefined ? true : Boolean(p.embedMetadata);
        root.embedCoverArt = p.embedCoverArt === undefined ? true : Boolean(p.embedCoverArt);
        root.open = true;
        diskProbeTimer.stop();
        root.refreshDiskSpace();
        Qt.callLater(() => (root.insufficientSpace ? cancelButton : confirmButton).forceActiveFocus());
    }

    function cancel(): void {
        if (!root.open) return;
        diskProbeTimer.stop();
        root._probeSeq++;
        root.open = false;
        root.targetItem = null;
        root.tracks = [];
        root.resolvingTracks = false;
        MusicDownloads.cancelSetup();
    }

    function confirm(): void {
        if (!root.open || root.insufficientSpace) return;
        diskProbeTimer.stop();
        root._probeSeq++;
        const cleanPath = String(root.downloadPath || "").trim() || MusicDownloads.defaultPath;
        root.open = false;
        root.targetItem = null;
        root.tracks = [];
        root.resolvingTracks = false;
        MusicDownloads.confirmSetup({
            path: cleanPath,
            mediaType: root.mediaType,
            audioFormat: root.audioFormat,
            audioBitrate: root.audioBitrate,
            organization: root.organization,
            writeM3u: root.writeM3u,
            embedMetadata: root.embedMetadata,
            embedCoverArt: root.embedCoverArt
        });
    }

    Timer {
        id: diskProbeTimer
        interval: 250
        repeat: false
        onTriggered: root.refreshDiskSpace()
    }

    function pickFolder(): void {
        if (folderPick.running) return;
        const start = String(root.downloadPath || MusicDownloads.defaultPath).trim();
        const command = [
            "python3",
            `${Directories.scriptPath}/portal_pick.py`,
            "--title",
            Translation.tr("Choose music download folder"),
            "--directory"
        ];
        if (start)
            command.push("--folder", start);
        folderPick.command = command;
        folderPick.running = true;
    }

    Process {
        id: folderPick
        stdout: StdioCollector { id: folderPickOut }
        onExited: code => {
            if (code === 2) {
                folderFallback.open();
                return;
            }
            if (code === 0) {
                const picked = String(folderPickOut.text).split("\n")[0].trim();
                if (picked) root.downloadPath = picked;
            }
        }
    }

    FolderDialog {
        id: folderFallback
        title: Translation.tr("Choose music download folder")
        onAccepted: {
            const picked = decodeURIComponent(String(selectedFolder).replace(/^file:\/\//, ""));
            if (picked) root.downloadPath = picked;
        }
    }

    Rectangle {
        anchors.fill: parent
        color: MusicStyle.colScrim
        MouseArea {
            anchors.fill: parent
            onClicked: root.cancel()
        }
    }

    Rectangle {
        id: box
        anchors.centerIn: parent
        width: Math.min(540, root.width - MusicStyle.windowPadding * 2)
        readonly property real maxH: Math.max(240, root.height - MusicStyle.windowPadding * 2)
        height: Math.min(col.implicitHeight + MusicStyle.dialogPadding * 2, maxH)
        radius: MusicStyle.bannerRadius
        color: MusicStyle.colFloatingSurface
        Accessible.role: Accessible.Dialog
        Accessible.name: Translation.tr("Choose how to download music")
        Keys.onEscapePressed: root.cancel()
        MouseArea { anchors.fill: parent }

        Flickable {
            id: flick
            anchors.fill: parent
            anchors.margins: MusicStyle.dialogPadding
            clip: true
            contentWidth: width
            contentHeight: col.implicitHeight
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: MusicScrollBar {
                visible: flick.contentHeight > flick.height
            }

            ColumnLayout {
                id: col
                width: flick.width
                spacing: MusicStyle.gap

                RowLayout {
                    Layout.fillWidth: true
                    spacing: MusicStyle.gap

                    MusicShapeIcon {
                        size: MusicStyle.dialogShape
                        iconSize: MusicStyle.dialogIcon
                        shape: "Cookie9Sided"
                        symbol: "download"
                        backgroundColor: MusicStyle.colPrimaryContainer
                        iconColor: MusicStyle.colOnPrimaryContainer
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        MusicText {
                            Layout.fillWidth: true
                            text: Translation.tr("Choose how to download music")
                            wrapMode: Text.Wrap
                            color: MusicStyle.colOnSurface
                            font.pixelSize: MusicStyle.dialogTitleSize
                            font.weight: MusicStyle.textCardTitleWeight
                            lineHeightMode: Text.FixedHeight
                            lineHeight: MusicStyle.dialogTitleLineHeight
                        }

                        MusicText {
                            Layout.fillWidth: true
                            visible: root.targetLabel.length > 0
                            text: root.targetLabel
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: MusicStyle.colPrimary
                            font.pixelSize: MusicStyle.textSmallSize
                            font.weight: Font.Medium
                        }
                    }
                }

                MusicText {
                    Layout.fillWidth: true
                    text: Translation.tr("Pick your default format, folder, and tags. You can change these anytime in Settings → Hyprland → Extensions → Music Downloader.")
                    wrapMode: Text.Wrap
                    color: MusicStyle.colSubtext
                    font.pixelSize: MusicStyle.dialogBodySize
                    lineHeightMode: Text.FixedHeight
                    lineHeight: MusicStyle.dialogBodyLineHeight
                }

                // 1 · Mode (Audio only vs Video MP4)
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: MusicStyle.gapTiny
                    MusicText {
                        text: Translation.tr("Download mode")
                        color: MusicStyle.colSubtext
                        font.pixelSize: MusicStyle.textCaptionSize
                        font.weight: Font.Bold
                        font.letterSpacing: MusicStyle.textCaptionTracking
                    }
                    Flow {
                        Layout.fillWidth: true
                        spacing: MusicStyle.gapSmall
                        MusicChip {
                            exclusiveRole: true
                            symbol: root.mediaType === "audio" ? "check" : "audiotrack"
                            label: Translation.tr("Audio only")
                            selected: root.mediaType === "audio"
                            onClicked: root.mediaType = "audio"
                        }
                        MusicChip {
                            exclusiveRole: true
                            symbol: root.mediaType === "video" ? "check" : "movie"
                            label: Translation.tr("Video (MP4)")
                            selected: root.mediaType === "video"
                            onClicked: root.mediaType = "video"
                        }
                    }
                }

                // 2 · Audio format
                ColumnLayout {
                    Layout.fillWidth: true
                    visible: root.mediaType === "audio"
                    spacing: MusicStyle.gapTiny
                    MusicText {
                        text: Translation.tr("Audio format")
                        color: MusicStyle.colSubtext
                        font.pixelSize: MusicStyle.textCaptionSize
                        font.weight: Font.Bold
                        font.letterSpacing: MusicStyle.textCaptionTracking
                    }
                    Flow {
                        Layout.fillWidth: true
                        spacing: MusicStyle.gapSmall
                        Repeater {
                            model: [
                                { id: "mp3", label: "MP3" },
                                { id: "m4a", label: "M4A" },
                                { id: "opus", label: "Opus" },
                                { id: "ogg", label: "OGG" },
                                { id: "flac", label: "FLAC" },
                                { id: "best", label: Translation.tr("Best") }
                            ]
                            MusicChip {
                                required property var modelData
                                exclusiveRole: true
                                label: modelData.label
                                selected: root.audioFormat === modelData.id
                                onClicked: root.audioFormat = modelData.id
                            }
                        }
                    }
                }

                // 3 · Audio quality / bitrate
                ColumnLayout {
                    Layout.fillWidth: true
                    visible: root.mediaType === "audio"
                    spacing: MusicStyle.gapTiny
                    MusicText {
                        text: Translation.tr("Audio quality")
                        color: MusicStyle.colSubtext
                        font.pixelSize: MusicStyle.textCaptionSize
                        font.weight: Font.Bold
                        font.letterSpacing: MusicStyle.textCaptionTracking
                    }
                    Flow {
                        Layout.fillWidth: true
                        spacing: MusicStyle.gapSmall
                        Repeater {
                            model: [
                                { value: 0, label: Translation.tr("Best") },
                                { value: 320, label: "320 kbps" },
                                { value: 192, label: "192 kbps" },
                                { value: 128, label: "128 kbps" }
                            ]
                            MusicChip {
                                required property var modelData
                                exclusiveRole: true
                                isEnabled: root.isLossy
                                label: modelData.label
                                selected: root.audioBitrate === modelData.value
                                onClicked: root.audioBitrate = modelData.value
                            }
                        }
                    }
                    MusicText {
                        Layout.fillWidth: true
                        visible: !root.isLossy
                        text: root.audioFormat === "flac"
                            ? Translation.tr("FLAC uses lossless compression; bitrate does not apply.")
                            : Translation.tr("Best keeps the original stream bitrate.")
                        color: MusicStyle.colSubtext
                        font.pixelSize: MusicStyle.textSmallSize
                        wrapMode: Text.Wrap
                    }
                }

                // 4 · Folder path
                RowLayout {
                    Layout.fillWidth: true
                    spacing: MusicStyle.gapSmall
                    MusicField {
                        Layout.fillWidth: true
                        label: Translation.tr("Download folder")
                        fill: MusicStyle.colFieldOnSheet
                        leadingSymbol: "folder"
                        text: root.downloadPath
                        placeholder: MusicDownloads.defaultPath
                        onTextEdited: value => root.downloadPath = value
                    }
                    MusicIconButton {
                        Layout.alignment: Qt.AlignBottom
                        symbol: "folder_open"
                        label: Translation.tr("Choose folder")
                        kind: "tonal"
                        size: MusicStyle.fieldHeight
                        onClicked: root.pickFolder()
                    }
                }

                // 5 · Collection organization
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: MusicStyle.gapTiny
                    MusicText {
                        text: Translation.tr("Album & playlist folders")
                        color: MusicStyle.colSubtext
                        font.pixelSize: MusicStyle.textCaptionSize
                        font.weight: Font.Bold
                        font.letterSpacing: MusicStyle.textCaptionTracking
                    }
                    Flow {
                        Layout.fillWidth: true
                        spacing: MusicStyle.gapSmall
                        MusicChip {
                            exclusiveRole: true
                            symbol: root.organization === "subfolder" ? "check" : "create_new_folder"
                            label: Translation.tr("Subfolder per collection")
                            selected: root.organization === "subfolder"
                            onClicked: root.organization = "subfolder"
                        }
                        MusicChip {
                            exclusiveRole: true
                            symbol: root.organization === "flat" ? "check" : "folder"
                            label: Translation.tr("Flat folder")
                            selected: root.organization === "flat"
                            onClicked: root.organization = "flat"
                        }
                    }
                }

                // 6 · Tagging & playlist extras
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: MusicStyle.gapTiny
                    MusicText {
                        text: Translation.tr("Metadata & extras")
                        color: MusicStyle.colSubtext
                        font.pixelSize: MusicStyle.textCaptionSize
                        font.weight: Font.Bold
                        font.letterSpacing: MusicStyle.textCaptionTracking
                    }
                    Flow {
                        Layout.fillWidth: true
                        spacing: MusicStyle.gapSmall
                        MusicChip {
                            symbol: root.embedMetadata ? "check" : "data_object"
                            label: Translation.tr("Embed metadata")
                            selected: root.embedMetadata
                            onClicked: root.embedMetadata = !root.embedMetadata
                        }
                        MusicChip {
                            symbol: root.embedCoverArt ? "check" : "image"
                            label: Translation.tr("Embed cover art")
                            selected: root.embedCoverArt
                            onClicked: root.embedCoverArt = !root.embedCoverArt
                        }
                        MusicChip {
                            symbol: root.writeM3u ? "check" : "queue_music"
                            label: Translation.tr("Create .m3u")
                            selected: root.writeM3u
                            onClicked: root.writeM3u = !root.writeM3u
                        }
                    }
                }

                // 7 · Storage estimate & available disk space check
                Rectangle {
                    id: spaceCard
                    Layout.fillWidth: true
                    implicitHeight: spaceRow.implicitHeight + MusicStyle.gap * 2
                    radius: MusicStyle.trackGroupRadius
                    color: root.spaceState === "insufficient"
                        ? MusicStyle.colErrorContainer
                        : root.spaceState === "low"
                            ? MusicStyle.colTertiaryContainer
                            : MusicStyle.colFieldOnSheet

                    readonly property color fgMain: root.spaceState === "insufficient"
                        ? MusicStyle.colOnErrorContainer
                        : root.spaceState === "low"
                            ? MusicStyle.colOnTertiaryContainer
                            : MusicStyle.colOnSurface
                    readonly property color fgSub: root.spaceState === "insufficient"
                        ? MusicStyle.colOnErrorContainer
                        : root.spaceState === "low"
                            ? MusicStyle.colOnTertiaryContainer
                            : MusicStyle.colSubtext

                    RowLayout {
                        id: spaceRow
                        anchors.fill: parent
                        anchors.margins: MusicStyle.gap
                        spacing: MusicStyle.gap

                        MusicIcon {
                            Layout.alignment: Qt.AlignVCenter
                            symbol: root.spaceState === "insufficient"
                                ? "sd_storage"
                                : root.spaceState === "low"
                                    ? "warning"
                                    : root.spaceState === "ok"
                                        ? "check_circle"
                                        : "hard_drive"
                            size: MusicStyle.iconLarge
                            color: root.spaceState === "ok" ? MusicStyle.colPrimary : spaceCard.fgMain
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            MusicText {
                                Layout.fillWidth: true
                                text: {
                                    if (root.resolvingTracks)
                                        return Translation.tr("Calculating download size…");
                                    if (root.tracksFailed)
                                        return Translation.tr("Could not calculate collection size");
                                    if (root.tracks.length === 0)
                                        return Translation.tr("No downloadable tracks found");
                                    const sizeText = "~" + MusicDownloads.formatBytes(root.estimate.bytes);
                                    if (root.tracks.length === 1)
                                        return Translation.tr("Estimated size: %1").arg(sizeText);
                                    return Translation.tr("Estimated size: %1 · %2 songs").arg(sizeText).arg(root.tracks.length);
                                }
                                textFormat: Text.PlainText
                                wrapMode: Text.Wrap
                                color: spaceCard.fgMain
                                font.pixelSize: MusicStyle.textLabelSize
                                font.weight: Font.DemiBold
                                font.features: MusicStyle.tabular
                            }

                            MusicText {
                                Layout.fillWidth: true
                                text: {
                                    if (root.checkingDisk && root.freeBytes < 0)
                                        return Translation.tr("Checking available disk space…");
                                    if (root.freeBytes < 0)
                                        return Translation.tr("Available disk space unavailable for this path");
                                    const freeText = MusicDownloads.formatBytes(root.freeBytes);
                                    const where = root.mountPoint
                                        ? Translation.tr("%1 free on %2").arg(freeText).arg(root.mountPoint)
                                        : Translation.tr("%1 free").arg(freeText);
                                    if (root.spaceState === "insufficient") {
                                        const shortBy = MusicDownloads.formatBytes(Math.max(0, root.estimate.bytes - root.freeBytes));
                                        return Translation.tr("Not enough space · %1 · need about %2 more").arg(where).arg(shortBy);
                                    }
                                    if (root.spaceState === "low") {
                                        const left = MusicDownloads.formatBytes(Math.max(0, root.freeBytes - root.estimate.bytes));
                                        return Translation.tr("Low space · %1 · ~%2 left after download").arg(where).arg(left);
                                    }
                                    if (root.spaceState === "ok")
                                        return Translation.tr("Enough space · %1").arg(where);
                                    return where;
                                }
                                textFormat: Text.PlainText
                                wrapMode: Text.Wrap
                                color: spaceCard.fgSub
                                font.pixelSize: MusicStyle.textSmallSize
                                font.features: MusicStyle.tabular
                            }
                        }
                    }
                }

                // Footer buttons
                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: MusicStyle.gapSmall
                    spacing: MusicStyle.gapSmall
                    Item { Layout.fillWidth: true }
                    MusicDashedButton {
                        id: cancelButton
                        label: Translation.tr("Cancel")
                        KeyNavigation.tab: confirmButton
                        KeyNavigation.backtab: confirmButton
                        onClicked: root.cancel()
                    }
                    MusicButton {
                        id: confirmButton
                        kind: "filled"
                        symbol: root.insufficientSpace ? "sd_storage" : "download"
                        label: root.insufficientSpace ? Translation.tr("Not enough space") : Translation.tr("Download")
                        isEnabled: !root.insufficientSpace
                        KeyNavigation.tab: cancelButton
                        KeyNavigation.backtab: cancelButton
                        onClicked: root.confirm()
                    }
                }
            }
        }
    }
}
