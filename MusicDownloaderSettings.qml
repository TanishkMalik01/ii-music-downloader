import QtQuick
import QtQuick.Dialogs
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.modules.settings.configs.windows

WindowsSubPage {
    id: page
    required property var extension
    title: Translation.tr("Music Downloader")

    readonly property var cfg: page.extension.config
    readonly property string installerPath: page.extension.resolve("scripts/install-music-downloader.py")
    readonly property string diskProbePath: page.extension.resolve("scripts/disk_space.py")
    readonly property string defaultDownloadPath: FileUtils.trimFileProtocol(`${Directories.home}/Music/ii-music`)
    readonly property string effectiveDownloadPath: String(page.cfg?.path || "").trim() || page.defaultDownloadPath
    readonly property string mediaType: page.cfg?.mediaType === "video" ? "video" : "audio"
    readonly property string audioFormat: String(page.cfg?.audioFormat || "mp3")
    readonly property bool isLossy: ["mp3", "m4a", "opus", "ogg"].includes(page.audioFormat)

    property var installStatus: null
    property bool actionBusy: false
    property string actionError: ""
    property real freeBytes: -1
    property string mountPoint: ""

    readonly property bool isInstalled: Boolean(page.installStatus?.installed)
    readonly property bool needsUpdate: Boolean(page.installStatus?.needsUpdate)
    readonly property var missingTools: page.installStatus?.missing ?? []
    readonly property var conflicts: page.installStatus?.conflicts ?? []

    function formatBytes(bytes) {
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

    function refreshStatus() {
        if (!statusProc.running)
            statusProc.running = true;
    }

    function refreshDiskSpace() {
        if (diskProc.running) {
            diskTimer.restart();
            return;
        }
        diskProc.command = ["python3", page.diskProbePath, page.effectiveDownloadPath];
        diskProc.running = true;
    }

    function runInstaller(flag) {
        if (page.actionBusy || actionProc.running)
            return;
        page.actionError = "";
        page.actionBusy = true;
        actionProc.command = ["python3", page.installerPath, flag];
        actionProc.running = true;
    }

    function setDownloadPath(path) {
        const clean = String(path || "").trim();
        if (!clean || !page.cfg)
            return;
        page.cfg.path = clean;
        if (downloadPathField.textField.text !== clean)
            downloadPathField.textField.text = clean;
        diskTimer.restart();
    }

    function pickDownloadFolder() {
        if (folderPick.running)
            return;
        folderPick.command = [
            "python3",
            `${Directories.scriptPath}/portal_pick.py`,
            "--title",
            Translation.tr("Choose music download folder"),
            "--directory",
            "--folder",
            page.effectiveDownloadPath
        ];
        folderPick.running = true;
    }

    function openDownloadFolder() {
        Quickshell.execDetached(["sh", "-c", 'mkdir -p -- "$1" && xdg-open "$1"', "sh", page.effectiveDownloadPath]);
    }

    onEffectiveDownloadPathChanged: diskTimer.restart()
    Component.onCompleted: {
        page.refreshStatus();
        page.refreshDiskSpace();
    }

    Timer {
        id: diskTimer
        interval: 300
        repeat: false
        onTriggered: page.refreshDiskSpace()
    }

    Process {
        id: statusProc
        command: ["python3", page.installerPath, "--status-json"]
        stdout: StdioCollector { id: statusOut }
        onExited: code => {
            if (code === 0) {
                try {
                    const parsed = JSON.parse(String(statusOut.text || "").trim());
                    if (parsed.status === "ok")
                        page.installStatus = parsed;
                } catch (_) {}
            }
        }
    }

    Process {
        id: actionProc
        stdout: StdioCollector { id: actionOut }
        stderr: StdioCollector { id: actionErr }
        onExited: code => {
            page.actionBusy = false;
            try {
                const parsed = JSON.parse(String(actionOut.text || "").trim());
                if (parsed.status === "ok") {
                    page.installStatus = parsed;
                    page.actionError = "";
                    return;
                }
                page.actionError = String(parsed.error || Translation.tr("Action failed"));
            } catch (_) {
                if (code !== 0)
                    page.actionError = String(actionErr.text || actionOut.text || Translation.tr("Action failed")).trim();
            }
            page.refreshStatus();
        }
    }

    Process {
        id: diskProc
        stdout: StdioCollector { id: diskOut }
        onExited: code => {
            if (code === 0) {
                try {
                    const parsed = JSON.parse(String(diskOut.text || "").trim());
                    if (parsed && parsed.ok) {
                        page.freeBytes = Number(parsed.freeBytes);
                        page.mountPoint = String(parsed.mountPoint || "");
                        return;
                    }
                } catch (_) {}
            }
            page.freeBytes = -1;
            page.mountPoint = "";
        }
    }

    Process {
        id: folderPick
        stdout: StdioCollector { id: folderPickOut }
        onExited: code => {
            if (code === 2) {
                folderFallback.open();
                return;
            }
            if (code === 0)
                page.setDownloadPath(String(folderPickOut.text).split("\n")[0].trim());
        }
    }

    FolderDialog {
        id: folderFallback
        title: Translation.tr("Choose music download folder")
        onAccepted: page.setDownloadPath(decodeURIComponent(String(selectedFolder).replace(/^file:\/\//, "")))
    }

    ContentSection {
        icon: "extension"
        title: Translation.tr("ii Music integration")

        StyledText {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            color: Appearance.colors.colOnSurfaceVariant
            text: page.isInstalled
                ? (page.needsUpdate
                    ? Translation.tr("Installed in ii Music (update available). Re-apply and restart ii Music to update.")
                    : Translation.tr("Installed in ii Music. Restart ii Music after applying or removing hooks."))
                : Translation.tr("Adds Download song to the player overflow menu, Download album / playlist to collection right-click menus, and a first-time setup dialog with disk-space estimation.")
        }

        NoticeBox {
            Layout.fillWidth: true
            visible: page.actionError.length > 0
            materialIcon: "error"
            text: page.actionError
        }

        NoticeBox {
            Layout.fillWidth: true
            visible: page.conflicts.length > 0
            materialIcon: "warning"
            text: Translation.tr("Could not match expected hooks in: %1").arg(page.conflicts.join(", "))
        }

        NoticeBox {
            Layout.fillWidth: true
            visible: page.missingTools.length > 0
            materialIcon: "warning"
            text: Translation.tr("Missing required tools: %1").arg(page.missingTools.join(", "))
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            RippleButton {
                implicitHeight: 40
                implicitWidth: installRow.implicitWidth + 32
                buttonRadius: Appearance.rounding.full
                enabled: !page.actionBusy && (page.installStatus === null || page.installStatus.compatible || page.isInstalled)
                colBackground: Appearance.colors.colPrimary
                colBackgroundHover: Appearance.colors.colPrimaryHover
                colRipple: Appearance.colors.colPrimaryActive
                onClicked: page.runInstaller("--apply")
                contentItem: RowLayout {
                    id: installRow
                    anchors.centerIn: parent
                    spacing: 8
                    MaterialSymbol {
                        text: page.isInstalled ? (page.needsUpdate ? "update" : "check_circle") : "download"
                        iconSize: 18
                        color: Appearance.colors.colOnPrimary
                    }
                    StyledText {
                        text: page.actionBusy
                            ? Translation.tr("Applying…")
                            : page.isInstalled
                                ? (page.needsUpdate ? Translation.tr("Update hooks") : Translation.tr("Re-apply hooks"))
                                : Translation.tr("Install into ii Music")
                        color: Appearance.colors.colOnPrimary
                        font.weight: Font.Medium
                    }
                }
            }

            RippleButton {
                visible: page.isInstalled || Boolean(page.installStatus?.partial)
                implicitHeight: 40
                implicitWidth: removeRow.implicitWidth + 28
                buttonRadius: Appearance.rounding.full
                enabled: !page.actionBusy
                colBackground: Appearance.colors.colErrorContainer
                colBackgroundHover: Appearance.colors.colErrorContainerHover
                colRipple: Appearance.colors.colErrorContainerActive
                onClicked: page.runInstaller("--remove")
                contentItem: RowLayout {
                    id: removeRow
                    anchors.centerIn: parent
                    spacing: 8
                    MaterialSymbol {
                        text: "delete"
                        iconSize: 18
                        color: Appearance.colors.colOnErrorContainer
                    }
                    StyledText {
                        text: Translation.tr("Remove hooks")
                        color: Appearance.colors.colOnErrorContainer
                        font.weight: Font.Medium
                    }
                }
            }
        }
    }

    ContentSection {
        icon: "download_for_offline"
        title: Translation.tr("Download preferences")

        ConfigTextField {
            id: downloadPathField
            icon: "folder"
            text: Translation.tr("Download folder")
            tooltip: Translation.tr("Where songs, albums, and playlists downloaded from ii Music are saved.")
            inputText: page.effectiveDownloadPath
            placeholderText: page.defaultDownloadPath
            textField.onTextEdited: {
                if (page.cfg)
                    page.cfg.path = textField.text;
            }
            rightAction: Component {
                RowLayout {
                    spacing: 6
                    RippleButton {
                        implicitWidth: 36
                        implicitHeight: 36
                        buttonRadius: Appearance.rounding.full
                        colBackground: Appearance.colors.colSecondaryContainer
                        colBackgroundHover: Appearance.colors.colSecondaryContainerHover
                        colRipple: Appearance.colors.colSecondaryContainerActive
                        onClicked: page.pickDownloadFolder()
                        StyledToolTip { text: Translation.tr("Choose folder") }
                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: "folder_open"
                            iconSize: 18
                            color: Appearance.colors.colOnSecondaryContainer
                        }
                    }
                    RippleButton {
                        implicitWidth: 36
                        implicitHeight: 36
                        buttonRadius: Appearance.rounding.full
                        colBackground: Appearance.colors.colLayer3
                        colBackgroundHover: Appearance.colors.colLayer3Hover
                        colRipple: Appearance.colors.colLayer3Active
                        onClicked: page.openDownloadFolder()
                        StyledToolTip { text: Translation.tr("Open folder") }
                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: "open_in_new"
                            iconSize: 18
                            color: Appearance.colors.colOnLayer3
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 12
            Layout.rightMargin: 12
            visible: page.freeBytes >= 0
            spacing: 6

            MaterialSymbol {
                text: page.freeBytes < 200 * 1024 * 1024 ? "warning" : "hard_drive"
                iconSize: 16
                color: page.freeBytes < 200 * 1024 * 1024
                    ? Appearance.colors.colError
                    : Appearance.colors.colSubtext
            }

            StyledText {
                Layout.fillWidth: true
                text: page.mountPoint
                    ? Translation.tr("%1 available on %2").arg(page.formatBytes(page.freeBytes)).arg(page.mountPoint)
                    : Translation.tr("%1 available").arg(page.formatBytes(page.freeBytes))
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: page.freeBytes < 200 * 1024 * 1024
                    ? Appearance.colors.colError
                    : Appearance.colors.colSubtext
            }
        }

        ContentSubsection {
            title: Translation.tr("Download mode")
            icon: "perm_media"
            tooltip: Translation.tr("Download audio only or the full music video as MP4.")
            Layout.fillWidth: true

            ConfigSelectionArray {
                currentValue: page.mediaType
                onSelected: newValue => {
                    if (page.cfg)
                        page.cfg.mediaType = newValue;
                }
                options: [
                    { displayName: Translation.tr("Audio only"), icon: "audiotrack", value: "audio" },
                    { displayName: Translation.tr("Video (MP4)"), icon: "movie", value: "video" }
                ]
            }
        }

        ContentSubsection {
            visible: page.mediaType === "audio"
            title: Translation.tr("Audio format")
            icon: "audio_file"
            tooltip: Translation.tr("Output container/codec for audio downloads. Best keeps the original YouTube audio stream without lossy re-encoding.")
            Layout.fillWidth: true

            ConfigSelectionArray {
                currentValue: page.audioFormat
                onSelected: newValue => {
                    if (page.cfg)
                        page.cfg.audioFormat = newValue;
                }
                options: [
                    { displayName: "MP3", value: "mp3" },
                    { displayName: "M4A", value: "m4a" },
                    { displayName: "Opus", value: "opus" },
                    { displayName: "OGG", value: "ogg" },
                    { displayName: "FLAC", value: "flac" },
                    { displayName: Translation.tr("Best"), value: "best" }
                ]
            }
        }

        ContentSubsection {
            visible: page.mediaType === "audio"
            title: Translation.tr("Audio quality")
            icon: "high_quality"
            tooltip: Translation.tr("Target bitrate for lossy formats. FLAC and Best ignore bitrate limits.")
            Layout.fillWidth: true

            ConfigSelectionArray {
                enabled: page.isLossy
                opacity: page.isLossy ? 1.0 : 0.55
                currentValue: page.cfg?.audioBitrate ?? 320
                onSelected: newValue => {
                    if (page.cfg)
                        page.cfg.audioBitrate = Number(newValue);
                }
                options: [
                    { displayName: Translation.tr("Best"), value: 0 },
                    { displayName: "320 kbps", value: 320 },
                    { displayName: "192 kbps", value: 192 },
                    { displayName: "128 kbps", value: 128 }
                ]
            }

            StyledText {
                visible: !page.isLossy
                text: page.audioFormat === "flac"
                    ? Translation.tr("FLAC uses lossless compression; bitrate does not apply.")
                    : Translation.tr("Best keeps the original stream bitrate as delivered by YouTube.")
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colSubtext
            }
        }

        ContentSubsection {
            title: Translation.tr("Album & playlist folders")
            icon: "create_new_folder"
            tooltip: Translation.tr("Save each album or playlist inside its own subfolder, or place all tracks flat in the download folder.")
            Layout.fillWidth: true

            ConfigSelectionArray {
                currentValue: page.cfg?.organization || "subfolder"
                onSelected: newValue => {
                    if (page.cfg)
                        page.cfg.organization = newValue;
                }
                options: [
                    { displayName: Translation.tr("Subfolder per collection"), icon: "create_new_folder", value: "subfolder" },
                    { displayName: Translation.tr("Flat folder"), icon: "folder", value: "flat" }
                ]
            }
        }

        ConfigSwitch {
            buttonIcon: "queue_music"
            text: Translation.tr("Create .m3u playlist file")
            checked: page.cfg?.writeM3u ?? false
            onCheckedChanged: {
                if (page.cfg)
                    page.cfg.writeM3u = checked;
            }
        }

        ConfigSwitch {
            buttonIcon: "data_object"
            text: Translation.tr("Embed metadata")
            checked: page.cfg?.embedMetadata ?? true
            onCheckedChanged: {
                if (page.cfg)
                    page.cfg.embedMetadata = checked;
            }
        }

        ConfigSwitch {
            buttonIcon: "image"
            text: Translation.tr("Embed cover art")
            checked: page.cfg?.embedCoverArt ?? true
            onCheckedChanged: {
                if (page.cfg)
                    page.cfg.embedCoverArt = checked;
            }
        }

        ConfigSwitch {
            buttonIcon: "tune"
            text: Translation.tr("Skip first-time setup prompt")
            checked: page.cfg?.configured ?? false
            onCheckedChanged: {
                if (page.cfg)
                    page.cfg.configured = checked;
            }
            StyledToolTip {
                text: Translation.tr("Turn off to ask how you want to download the next time you click Download in ii Music.")
            }
        }
    }
}
