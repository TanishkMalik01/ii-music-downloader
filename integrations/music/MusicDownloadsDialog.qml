pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.services
import qs.music

// Downloads manager dialog: shows active & queued downloads plus persistent download history.
// Matches MusicDialog / MusicDownloadDialog M3E styling.
Item {
    id: root
    property bool open: false

    anchors.fill: parent
    z: 41
    visible: root.open

    function show(): void {
        root.open = true;
        Qt.callLater(() => closeButton.forceActiveFocus());
    }

    function close(): void {
        root.open = false;
    }

    function statusSymbol(status): string {
        switch (status) {
        case "done": return "download_done";
        case "skipped": return "check_circle";
        case "partial": return "warning";
        case "cancelled": return "cancel";
        default: return "error";
        }
    }

    function statusColor(status): color {
        switch (status) {
        case "done":
        case "skipped": return MusicStyle.colPrimary;
        case "partial": return MusicStyle.colOnTertiaryContainer;
        case "cancelled": return MusicStyle.colSubtext;
        default: return MusicStyle.colError;
        }
    }

    function kindLabel(kind): string {
        if (kind === "album") return Translation.tr("Album");
        if (kind === "playlist") return Translation.tr("Playlist");
        return Translation.tr("Song");
    }

    function formatTime(ts): string {
        const d = new Date(Number(ts || 0));
        if (isNaN(d.getTime())) return "";
        return d.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
    }

    Rectangle {
        anchors.fill: parent
        color: MusicStyle.colScrim
        MouseArea {
            anchors.fill: parent
            onClicked: root.close()
        }
    }

    Rectangle {
        id: box
        anchors.centerIn: parent
        width: Math.min(580, root.width - MusicStyle.windowPadding * 2)
        readonly property real maxH: Math.max(280, root.height - MusicStyle.windowPadding * 2)
        height: Math.min(Math.max(360, contentCol.implicitHeight + MusicStyle.dialogPadding * 2), maxH)
        radius: MusicStyle.bannerRadius
        color: MusicStyle.colFloatingSurface
        Accessible.role: Accessible.Dialog
        Accessible.name: Translation.tr("Downloads")
        Keys.onEscapePressed: root.close()
        MouseArea { anchors.fill: parent }

        ColumnLayout {
            id: contentCol
            anchors.fill: parent
            anchors.margins: MusicStyle.dialogPadding
            spacing: MusicStyle.gap

            // Header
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
                        text: Translation.tr("Downloads")
                        color: MusicStyle.colOnSurface
                        font.pixelSize: MusicStyle.dialogTitleSize
                        font.weight: MusicStyle.textCardTitleWeight
                        lineHeightMode: Text.FixedHeight
                        lineHeight: MusicStyle.dialogTitleLineHeight
                    }
                    MusicText {
                        Layout.fillWidth: true
                        text: MusicDownloads.activeCount > 0
                            ? Translation.tr("%1 active · %2 in history").arg(MusicDownloads.activeCount).arg(MusicDownloads.history.length)
                            : Translation.tr("%1 in history").arg(MusicDownloads.history.length)
                        color: MusicStyle.colSubtext
                        font.pixelSize: MusicStyle.textSmallSize
                    }
                }

                MusicIconButton {
                    symbol: "folder_open"
                    label: Translation.tr("Open download folder")
                    kind: "tonal"
                    size: MusicStyle.iconButtonMedium
                    onClicked: MusicDownloads.openFolder(MusicDownloads.path)
                }
            }

            Flickable {
                id: flick
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: width
                contentHeight: listCol.implicitHeight
                interactive: contentHeight > height
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: MusicScrollBar {
                    visible: flick.contentHeight > flick.height
                }

                ColumnLayout {
                    id: listCol
                    width: flick.width
                    spacing: MusicStyle.gap

                    // Current downloads
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: MusicStyle.gapSmall

                        MusicText {
                            text: Translation.tr("Current downloads")
                            color: MusicStyle.colSubtext
                            font.pixelSize: MusicStyle.textCaptionSize
                            font.weight: Font.Bold
                            font.letterSpacing: MusicStyle.textCaptionTracking
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            visible: !MusicDownloads.activeJob && MusicDownloads.jobQueue.length === 0
                            implicitHeight: emptyCur.implicitHeight + MusicStyle.gap * 2
                            radius: MusicStyle.trackGroupRadius
                            color: MusicStyle.colFieldOnSheet
                            MusicText {
                                id: emptyCur
                                anchors.centerIn: parent
                                text: Translation.tr("No active downloads")
                                color: MusicStyle.colSubtext
                                font.pixelSize: MusicStyle.textSmallSize
                            }
                        }

                        // Active job card
                        Rectangle {
                            Layout.fillWidth: true
                            visible: !!MusicDownloads.activeJob
                            implicitHeight: activeCol.implicitHeight + MusicStyle.gap * 2
                            radius: MusicStyle.trackGroupRadius
                            color: MusicStyle.colFieldOnSheet

                            ColumnLayout {
                                id: activeCol
                                anchors.fill: parent
                                anchors.margins: MusicStyle.gap
                                spacing: MusicStyle.gapTiny

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: MusicStyle.gapSmall
                                    MusicIcon {
                                        symbol: "downloading"
                                        size: MusicStyle.iconNormal
                                        color: MusicStyle.colPrimary
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 0
                                        MusicText {
                                            Layout.fillWidth: true
                                            text: MusicDownloads.activeJob?.title || ""
                                            elide: Text.ElideRight
                                            color: MusicStyle.colOnSurface
                                            font.pixelSize: MusicStyle.textLabelSize
                                            font.weight: Font.DemiBold
                                        }
                                        MusicText {
                                            Layout.fillWidth: true
                                            text: MusicDownloads.totalTracks > 1
                                                ? Translation.tr("Track %1/%2 · %3").arg(MusicDownloads.currentIndex + 1).arg(MusicDownloads.totalTracks).arg(MusicDownloads.currentTrackTitle)
                                                : Translation.tr("Downloading…")
                                            elide: Text.ElideRight
                                            color: MusicStyle.colSubtext
                                            font.pixelSize: MusicStyle.textSmallSize
                                        }
                                    }
                                    MusicText {
                                        text: Math.max(0, Math.min(100, MusicDownloads.trackPercent)) + "%"
                                        color: MusicStyle.colPrimary
                                        font.pixelSize: MusicStyle.textSmallSize
                                        font.weight: Font.DemiBold
                                        font.features: MusicStyle.tabular
                                    }
                                    MusicIconButton {
                                        symbol: "cancel"
                                        label: Translation.tr("Cancel download")
                                        kind: "text-surface"
                                        size: MusicStyle.iconButtonSmall
                                        onClicked: MusicDownloads.cancel()
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    height: 4
                                    radius: 2
                                    color: MusicStyle.colSurfaceHighest
                                    Rectangle {
                                        width: parent.width * (Math.max(0, Math.min(100, MusicDownloads.trackPercent)) / 100)
                                        height: parent.height
                                        radius: 2
                                        color: MusicStyle.colPrimary
                                    }
                                }
                            }
                        }

                        // Queued jobs
                        Repeater {
                            model: MusicDownloads.jobQueue
                            Rectangle {
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: qRow.implicitHeight + MusicStyle.gapSmall * 2
                                radius: MusicStyle.trackGroupRadius
                                color: MusicStyle.colFieldOnSheet

                                RowLayout {
                                    id: qRow
                                    anchors.fill: parent
                                    anchors.margins: MusicStyle.gapSmall
                                    anchors.leftMargin: MusicStyle.gap
                                    anchors.rightMargin: MusicStyle.gap
                                    spacing: MusicStyle.gapSmall
                                    MusicIcon {
                                        symbol: "schedule"
                                        size: MusicStyle.iconNormal
                                        color: MusicStyle.colSubtext
                                    }
                                    MusicText {
                                        Layout.fillWidth: true
                                        text: modelData.title || ""
                                        elide: Text.ElideRight
                                        color: MusicStyle.colOnSurface
                                        font.pixelSize: MusicStyle.textLabelSize
                                    }
                                    MusicText {
                                        text: Translation.tr("Queued") + " · " + root.kindLabel(modelData.kind)
                                        color: MusicStyle.colSubtext
                                        font.pixelSize: MusicStyle.textCaptionSize
                                    }
                                }
                            }
                        }
                    }

                    // History
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: MusicStyle.gapSmall

                        RowLayout {
                            Layout.fillWidth: true
                            MusicText {
                                Layout.fillWidth: true
                                text: Translation.tr("History")
                                color: MusicStyle.colSubtext
                                font.pixelSize: MusicStyle.textCaptionSize
                                font.weight: Font.Bold
                                font.letterSpacing: MusicStyle.textCaptionTracking
                            }
                            MusicButton {
                                visible: MusicDownloads.history.length > 0
                                kind: "text-surface"
                                size: 30
                                symbol: "delete_sweep"
                                label: Translation.tr("Clear history")
                                onClicked: MusicDownloads.clearHistory()
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            visible: MusicDownloads.history.length === 0
                            implicitHeight: emptyHist.implicitHeight + MusicStyle.gap * 2
                            radius: MusicStyle.trackGroupRadius
                            color: MusicStyle.colFieldOnSheet
                            MusicText {
                                id: emptyHist
                                anchors.centerIn: parent
                                text: Translation.tr("No download history yet")
                                color: MusicStyle.colSubtext
                                font.pixelSize: MusicStyle.textSmallSize
                            }
                        }

                        Repeater {
                            model: MusicDownloads.history
                            Rectangle {
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: hRow.implicitHeight + MusicStyle.gapSmall * 2
                                radius: MusicStyle.trackGroupRadius
                                color: MusicStyle.colFieldOnSheet

                                RowLayout {
                                    id: hRow
                                    anchors.fill: parent
                                    anchors.margins: MusicStyle.gapSmall
                                    anchors.leftMargin: MusicStyle.gap
                                    anchors.rightMargin: MusicStyle.gapSmall
                                    spacing: MusicStyle.gapSmall

                                    MusicIcon {
                                        symbol: root.statusSymbol(modelData.status)
                                        size: MusicStyle.iconNormal
                                        color: root.statusColor(modelData.status)
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 0
                                        MusicText {
                                            Layout.fillWidth: true
                                            text: modelData.title || ""
                                            textFormat: Text.PlainText
                                            elide: Text.ElideRight
                                            color: MusicStyle.colOnSurface
                                            font.pixelSize: MusicStyle.textLabelSize
                                            font.weight: Font.Medium
                                        }
                                        MusicText {
                                            Layout.fillWidth: true
                                            text: {
                                                const parts = [root.kindLabel(modelData.kind)];
                                                if (modelData.format) parts.push(modelData.format);
                                                if (modelData.bytes > 0) parts.push(MusicDownloads.formatBytes(modelData.bytes));
                                                if (modelData.status === "skipped") parts.push(Translation.tr("Already downloaded"));
                                                else if (modelData.status === "cancelled") parts.push(Translation.tr("Cancelled"));
                                                else if (modelData.status === "failed") parts.push(modelData.error || Translation.tr("Failed"));
                                                else if (modelData.status === "partial") parts.push(Translation.tr("%1/%2 done").arg(modelData.downloaded + modelData.skipped).arg(modelData.total));
                                                const t = root.formatTime(modelData.at);
                                                if (t) parts.push(t);
                                                return parts.join(" · ");
                                            }
                                            textFormat: Text.PlainText
                                            elide: Text.ElideRight
                                            color: MusicStyle.colSubtext
                                            font.pixelSize: MusicStyle.textCaptionSize
                                            font.features: MusicStyle.tabular
                                        }
                                    }

                                    MusicIconButton {
                                        visible: !!modelData.targetDir
                                        symbol: "folder_open"
                                        label: Translation.tr("Open folder")
                                        kind: "text-surface"
                                        size: MusicStyle.iconButtonSmall
                                        onClicked: MusicDownloads.openFolder(modelData.targetDir)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Footer
            RowLayout {
                Layout.fillWidth: true
                spacing: MusicStyle.gapSmall
                Item { Layout.fillWidth: true }
                MusicButton {
                    id: closeButton
                    kind: "tonal"
                    label: Translation.tr("Close")
                    onClicked: root.close()
                }
            }
        }
    }
}
