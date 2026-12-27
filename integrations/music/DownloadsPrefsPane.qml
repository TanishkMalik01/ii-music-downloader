pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Dialogs
import QtQuick.Layouts
import Quickshell.Io
import qs.modules.common
import qs.services
import qs.music

// Downloads preferences tab inside ii Music -> Preferences.
// Exposes every download option from the first-time setup dialog with instant persistence.
ColumnLayout {
    id: root
    spacing: MusicStyle.gap

    property string folderDraft: MusicDownloads.path
    property real freeBytes: -1
    property string mountPoint: ""
    property bool checkingDisk: false
    property int _probeSeq: 0

    readonly property bool isLossy: ["mp3", "m4a", "opus", "ogg"].includes(MusicDownloads.audioFormat)

    function commitFolder(rawPath): void {
        const clean = String(rawPath ?? root.folderDraft).trim() || MusicDownloads.defaultPath;
        root.folderDraft = clean;
        if (clean !== MusicDownloads.path)
            MusicDownloads.setPreference("path", clean);
        root.refreshDiskSpace(clean);
    }

    function refreshDiskSpace(targetPath): void {
        const path = String(targetPath ?? root.folderDraft ?? MusicDownloads.path).trim() || MusicDownloads.defaultPath;
        const seq = ++root._probeSeq;
        root.checkingDisk = true;
        MusicDownloads.probeDisk(path, res => {
            if (seq !== root._probeSeq) return;
            root.checkingDisk = false;
            if (res?.ok) {
                root.freeBytes = Number(res.freeBytes);
                root.mountPoint = String(res.mountPoint || "");
            } else {
                root.freeBytes = -1;
                root.mountPoint = "";
            }
        });
    }

    function pickFolder(): void {
        if (folderPick.running) return;
        const start = String(root.folderDraft || MusicDownloads.path || MusicDownloads.defaultPath).trim();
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

    Connections {
        target: MusicDownloads
        function onPathChanged() {
            if (!folderField.fieldFocused && root.folderDraft !== MusicDownloads.path)
                root.folderDraft = MusicDownloads.path;
            root.refreshDiskSpace(MusicDownloads.path);
        }
    }

    onVisibleChanged: {
        if (root.visible) {
            root.folderDraft = MusicDownloads.path;
            root.refreshDiskSpace(MusicDownloads.path);
        }
    }

    Component.onCompleted: root.refreshDiskSpace(MusicDownloads.path)

    Timer {
        id: saveFolderTimer
        interval: 400
        repeat: false
        onTriggered: root.commitFolder(root.folderDraft)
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
                if (picked) {
                    saveFolderTimer.stop();
                    root.commitFolder(picked);
                }
            }
        }
    }

    FolderDialog {
        id: folderFallback
        title: Translation.tr("Choose music download folder")
        onAccepted: {
            const picked = decodeURIComponent(String(selectedFolder).replace(/^file:\/\//, ""));
            if (picked) {
                saveFolderTimer.stop();
                root.commitFolder(picked);
            }
        }
    }

    // Format, quality, folder & collection organization
    MusicPane {
        Layout.fillWidth: true
        title: Translation.tr("Download preferences")
        description: Translation.tr("Every change applies immediately to your next download.")

        ColumnLayout {
            Layout.fillWidth: true
            spacing: MusicStyle.gapLarge

            // 1 · Mode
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
                        symbol: MusicDownloads.mediaType === "audio" ? "check" : "audiotrack"
                        label: Translation.tr("Audio only")
                        selected: MusicDownloads.mediaType === "audio"
                        onClicked: MusicDownloads.setPreference("mediaType", "audio")
                    }
                    MusicChip {
                        exclusiveRole: true
                        symbol: MusicDownloads.mediaType === "video" ? "check" : "movie"
                        label: Translation.tr("Video (MP4)")
                        selected: MusicDownloads.mediaType === "video"
                        onClicked: MusicDownloads.setPreference("mediaType", "video")
                    }
                }
            }

            // 2 · Audio format
            ColumnLayout {
                Layout.fillWidth: true
                visible: MusicDownloads.mediaType === "audio"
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
                            selected: MusicDownloads.audioFormat === modelData.id
                            onClicked: MusicDownloads.setPreference("audioFormat", modelData.id)
                        }
                    }
                }
            }

            // 3 · Audio quality / bitrate
            ColumnLayout {
                Layout.fillWidth: true
                visible: MusicDownloads.mediaType === "audio"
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
                            selected: MusicDownloads.audioBitrate === modelData.value
                            onClicked: MusicDownloads.setPreference("audioBitrate", modelData.value)
                        }
                    }
                }
                MusicText {
                    Layout.fillWidth: true
                    visible: !root.isLossy
                    text: MusicDownloads.audioFormat === "flac"
                        ? Translation.tr("FLAC uses lossless compression; bitrate does not apply.")
                        : Translation.tr("Best keeps the original stream bitrate.")
                    color: MusicStyle.colSubtext
                    font.pixelSize: MusicStyle.textSmallSize
                    wrapMode: Text.Wrap
                }
            }

            // 4 · Download folder + free space readout
            ColumnLayout {
                Layout.fillWidth: true
                spacing: MusicStyle.gapTiny
                RowLayout {
                    Layout.fillWidth: true
                    spacing: MusicStyle.gapSmall
                    MusicField {
                        id: folderField
                        Layout.fillWidth: true
                        label: Translation.tr("Download folder")
                        leadingSymbol: "folder"
                        text: root.folderDraft
                        placeholder: MusicDownloads.defaultPath
                        onTextEdited: value => {
                            root.folderDraft = value;
                            saveFolderTimer.restart();
                        }
                        onAccepted: {
                            saveFolderTimer.stop();
                            root.commitFolder(root.folderDraft);
                        }
                    }
                    MusicIconButton {
                        Layout.alignment: Qt.AlignBottom
                        symbol: "folder_open"
                        label: Translation.tr("Choose folder")
                        kind: "tonal"
                        size: MusicStyle.fieldHeight
                        onClicked: root.pickFolder()
                    }
                    MusicIconButton {
                        Layout.alignment: Qt.AlignBottom
                        symbol: "open_in_new"
                        label: Translation.tr("Open folder")
                        kind: "tonal"
                        size: MusicStyle.fieldHeight
                        onClicked: MusicDownloads.openFolder(root.folderDraft || MusicDownloads.path)
                    }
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
                        return root.freeBytes < MusicDownloads.lowSpaceReserveBytes
                            ? Translation.tr("Low storage space · %1").arg(where)
                            : where;
                    }
                    color: root.freeBytes >= 0 && root.freeBytes < MusicDownloads.lowSpaceReserveBytes
                        ? MusicStyle.colOnTertiaryContainer
                        : MusicStyle.colSubtext
                    font.pixelSize: MusicStyle.textSmallSize
                    font.features: MusicStyle.tabular
                    wrapMode: Text.Wrap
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
                        symbol: MusicDownloads.organization === "subfolder" ? "check" : "create_new_folder"
                        label: Translation.tr("Subfolder per collection")
                        selected: MusicDownloads.organization === "subfolder"
                        onClicked: MusicDownloads.setPreference("organization", "subfolder")
                    }
                    MusicChip {
                        exclusiveRole: true
                        symbol: MusicDownloads.organization === "flat" ? "check" : "folder"
                        label: Translation.tr("Flat folder")
                        selected: MusicDownloads.organization === "flat"
                        onClicked: MusicDownloads.setPreference("organization", "flat")
                    }
                }
            }
        }
    }

    // Tagging, playlist & prompt toggles
    MusicPane {
        Layout.fillWidth: true
        title: Translation.tr("Metadata & behavior")

        MusicSwitchRow {
            Layout.fillWidth: true
            last: false
            symbol: "data_object"
            title: Translation.tr("Embed metadata")
            description: Translation.tr("Writes title, artist, album, and track number tags into downloaded files.")
            checked: MusicDownloads.embedMetadata
            onToggled: value => MusicDownloads.setPreference("embedMetadata", value)
        }
        MusicSwitchRow {
            Layout.fillWidth: true
            first: false
            last: false
            symbol: "image"
            title: Translation.tr("Embed cover art")
            description: Translation.tr("Adds album artwork inside downloaded audio files.")
            checked: MusicDownloads.embedCoverArt
            onToggled: value => MusicDownloads.setPreference("embedCoverArt", value)
        }
        MusicSwitchRow {
            Layout.fillWidth: true
            first: false
            last: false
            symbol: "queue_music"
            title: Translation.tr("Create .m3u playlist file")
            description: Translation.tr("Writes an .m3u file alongside downloaded albums and playlists.")
            checked: MusicDownloads.writeM3u
            onToggled: value => MusicDownloads.setPreference("writeM3u", value)
        }
        MusicSwitchRow {
            Layout.fillWidth: true
            first: false
            symbol: "help"
            title: Translation.tr("Skip first-time setup prompt")
            description: Translation.tr("Turn off to choose format, quality, and folder again on your next download.")
            checked: MusicDownloads.configured
            onToggled: value => MusicDownloads.setPreference("configured", value)
        }
    }

    // Shortcuts
    MusicPane {
        Layout.fillWidth: true
        title: Translation.tr("Library & activity")
        MusicFormRow {
            Layout.fillWidth: true
            symbol: "download_done"
            title: Translation.tr("Downloaded songs")
            description: MusicDownloads.path
            MusicButton {
                kind: "tonal"
                size: MusicStyle.iconButtonMedium
                symbol: "folder_open"
                label: Translation.tr("Open Downloads")
                onClicked: MusicNav.go("downloads")
            }
            MusicButton {
                kind: "tonal"
                size: MusicStyle.iconButtonMedium
                symbol: "history"
                label: MusicDownloads.activeCount > 0
                    ? Translation.tr("Queue & history (%1)").arg(MusicDownloads.activeCount)
                    : Translation.tr("Queue & history")
                onClicked: MusicDownloads.openPanel()
            }
        }
    }
}
