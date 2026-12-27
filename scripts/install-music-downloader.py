#!/usr/bin/env python3
"""Install, check, autoload, or remove the Music Downloader integration in ii-p3drovfx.

Copies MusicDownloads.qml, MusicDownloadDialog.qml, download_music.py, and disk_space.py
into the ii shell tree and applies minimal, reversible edits to apps/music and
scripts/ytmusic/worker. Preferences live independently in
~/.config/illogical-impulse/extensions/music-downloader.json and are never deleted.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Any

EXT_ROOT = Path(__file__).resolve().parents[1]
MANIFEST_PATH = EXT_ROOT / "extension.json"

COPIED_FILES = [
    ("integrations/music/MusicDownloads.qml", "apps/music/MusicDownloads.qml", False),
    ("integrations/music/MusicDownloadDialog.qml", "apps/music/overlays/MusicDownloadDialog.qml", False),
    ("integrations/music/MusicDownloadsDialog.qml", "apps/music/overlays/MusicDownloadsDialog.qml", False),
    ("integrations/music/DownloadsPage.qml", "apps/music/pages/DownloadsPage.qml", False),
    ("integrations/music/DownloadsPrefsPane.qml", "apps/music/pages/DownloadsPrefsPane.qml", False),
    ("integrations/music/HistoryPage.qml", "apps/music/pages/HistoryPage.qml", False),
    ("scripts/download_music.py", "scripts/ytmusic/download_music.py", True),
    ("scripts/disk_space.py", "scripts/ytmusic/disk_space.py", True),
    ("scripts/list_downloads.py", "scripts/ytmusic/list_downloads.py", True),
]

# Each patch entry: (relative_path, list of (anchor_old, replacement_new))
# Every anchor_old must match uniquely in clean upstream ii-p3drovfx; applying is
# idempotent when replacement_new is already present, and removal reverses cleanly.
PATCHES: list[tuple[str, list[tuple[str, str]]]] = [
    (
        "apps/music/qmldir",
        [
            (
                "singleton MusicCatalogIndex 1.0 MusicCatalogIndex.qml\n",
                "singleton MusicCatalogIndex 1.0 MusicCatalogIndex.qml\n"
                "singleton MusicDownloads 1.0 MusicDownloads.qml\n",
            ),
            (
                "LikedPage 1.0 pages/LikedPage.qml\n",
                "LikedPage 1.0 pages/LikedPage.qml\n"
                "DownloadsPage 1.0 pages/DownloadsPage.qml\n"
                "DownloadsPrefsPane 1.0 pages/DownloadsPrefsPane.qml\n"
                "HistoryPage 1.0 pages/HistoryPage.qml\n",
            ),
            (
                "MusicDialog 1.0 overlays/MusicDialog.qml\n",
                "MusicDialog 1.0 overlays/MusicDialog.qml\n"
                "MusicDownloadDialog 1.0 overlays/MusicDownloadDialog.qml\n"
                "MusicDownloadsDialog 1.0 overlays/MusicDownloadsDialog.qml\n",
            ),
        ],
    ),
    (
        "apps/music/chrome/MusicPlayerOverflowMenu.qml",
        [
            (
                "    property bool showStop: true\n",
                "    property bool showStop: true\n"
                "    property bool showDownload: true\n",
            ),
            (
                '        && (root.playingSourceKind !== "online" || !!MusicStore.caps?.like)\n',
                '        && (root.playingSourceKind !== "online" || !!MusicStore.caps?.like)\n'
                "    readonly property bool canDownload: root.showDownload && MusicDownloads.canDownloadTrack(root.track)\n",
            ),
            (
                "        if (root.showModes) {\n",
                "        if (root.canDownload) {\n"
                "            gTrack.push({\n"
                '                icon: "download",\n'
                '                label: Translation.tr("Download song"),\n'
                '                badge: MusicDownloads.isDownloading ? Translation.tr("Queue") : "",\n'
                "                run: () => MusicDownloads.requestDownload(root.track)\n"
                "            });\n"
                "        }\n"
                "        if (root.showDownload) {\n"
                "            gTrack.push({\n"
                '                icon: "download_for_offline",\n'
                '                label: Translation.tr("Downloads"),\n'
                '                badge: MusicDownloads.activeCount > 0 ? String(MusicDownloads.activeCount) : "",\n'
                "                run: () => MusicDownloads.openPanel()\n"
                "            });\n"
                "        }\n"
                "        if (MusicDownloads.isDownloading) {\n"
                "            gTrack.push({\n"
                '                icon: "cancel",\n'
                '                label: Translation.tr("Cancel download"),\n'
                "                danger: true,\n"
                "                run: () => MusicDownloads.cancel()\n"
                "            });\n"
                "        }\n"
                "        if (root.showModes) {\n",
            ),
        ],
    ),
    (
        "apps/music/chrome/MusicPlayerBar.qml",
        [
            (
                "    readonly property bool moreShown: !root.modesShown || !root.sliderShown || root.sourceDiffers\n",
                "    readonly property bool moreShown: !root.modesShown || !root.sliderShown || root.sourceDiffers || !!root.cur\n",
            ),
        ],
    ),
    (
        "apps/music/overlays/MusicMenu.qml",
        [
            (
                '            g1.push({ icon: "open_in_new", label: Translation.tr("Open"), run: () => MusicStore.activate(it, null, 0, it.title) });\n',
                '            g1.push({ icon: "open_in_new", label: Translation.tr("Open"), run: () => MusicStore.activate(it, null, 0, it.title) });\n'
                "            if (MusicDownloads.canDownloadCollection(it))\n"
                "                g1.push({\n"
                '                    icon: "download",\n'
                '                    label: it.type === "album" ? Translation.tr("Download album") : Translation.tr("Download playlist"),\n'
                '                    badge: MusicDownloads.isDownloading ? Translation.tr("Queue") : "",\n'
                "                    run: () => MusicDownloads.requestDownload(it)\n"
                "                });\n",
            ),
            (
                '            g2.push({ icon: kept ? "library_add_check" : "library_add", label: kept ? Translation.tr("Remove from library") : Translation.tr("Save to library"), run: () => MusicStore.toggleSongSaved(it) });\n'
                "        }\n",
                '            g2.push({ icon: kept ? "library_add_check" : "library_add", label: kept ? Translation.tr("Remove from library") : Translation.tr("Save to library"), run: () => MusicStore.toggleSongSaved(it) });\n'
                "        }\n"
                "        if (track && MusicDownloads.canDownloadTrack(it)) {\n"
                "            g2.push({\n"
                '                icon: "download",\n'
                '                label: Translation.tr("Download song"),\n'
                '                badge: MusicDownloads.isDownloading ? Translation.tr("Queue") : "",\n'
                "                run: () => MusicDownloads.requestDownload(it)\n"
                "            });\n"
                "        }\n",
            ),
            (
                '            g4.push({ icon: "bedtime", label: MusicStore.sleepAtTrackEnd ? Translation.tr("Keep playing after this track") : Translation.tr("Stop at the end of this track"), run: () => MusicStore.setSleepTimer(MusicStore.sleepAtTrackEnd ? 0 : -1) });\n',
                '            g4.push({ icon: "bedtime", label: MusicStore.sleepAtTrackEnd ? Translation.tr("Keep playing after this track") : Translation.tr("Stop at the end of this track"), run: () => MusicStore.setSleepTimer(MusicStore.sleepAtTrackEnd ? 0 : -1) });\n'
                "            g4.push({\n"
                '                icon: "download_for_offline",\n'
                '                label: Translation.tr("Downloads"),\n'
                '                badge: MusicDownloads.activeCount > 0 ? String(MusicDownloads.activeCount) : "",\n'
                "                run: () => MusicDownloads.openPanel()\n"
                "            });\n"
                "            if (MusicDownloads.isDownloading) {\n"
                "                g4.push({\n"
                '                    icon: "cancel",\n'
                '                    label: Translation.tr("Cancel download"),\n'
                "                    danger: true,\n"
                "                    run: () => MusicDownloads.cancel()\n"
                "                });\n"
                "            }\n",
            ),
        ],
    ),
    (
        "apps/music/chrome/MusicShell.qml",
        [
            (
                '        library: "LibraryPage", liked: "LikedPage",\n',
                '        library: "LibraryPage", liked: "LikedPage", downloads: "DownloadsPage",\n'
                '        history: "HistoryPage",\n',
            ),
            (
                '        case "liked": return Translation.tr("Liked songs");\n',
                '        case "liked": return Translation.tr("Liked songs");\n'
                '        case "downloads": return Translation.tr("Downloads");\n'
                '        case "history": return Translation.tr("History");\n',
            ),
            (
                "    MusicDialog {\n"
                "        id: dialog\n"
                "        Connections {\n"
                "            target: MusicStore\n"
                "            function onDialogRequested(spec) { dialog.show(spec); }\n"
                "        }\n"
                "    }\n",
                "    MusicDialog {\n"
                "        id: dialog\n"
                "        Connections {\n"
                "            target: MusicStore\n"
                "            function onDialogRequested(spec) { dialog.show(spec); }\n"
                "        }\n"
                "    }\n"
                "\n"
                "    MusicDownloadDialog {\n"
                "        id: downloadDialog\n"
                "        Connections {\n"
                "            target: MusicDownloads\n"
                "            function onSetupRequested(item, prefs, initialTracks, resolvingTracks) {\n"
                "                downloadDialog.show(item, prefs, initialTracks, resolvingTracks);\n"
                "            }\n"
                "            function onSetupTracksReady(tracks, failed) {\n"
                "                downloadDialog.setTracks(tracks, failed);\n"
                "            }\n"
                "        }\n"
                "    }\n"
                "\n"
                "    MusicDownloadsDialog {\n"
                "        id: downloadsDialog\n"
                "        Connections {\n"
                "            target: MusicDownloads\n"
                "            function onPanelRequested() { downloadsDialog.show(); }\n"
                "        }\n"
                "    }\n",
            ),
        ],
    ),
    (
        "apps/music/chrome/MusicRail.qml",
        [
            (
                "    readonly property var navItems: (!MusicSources.online || MusicStore.signedIn)\n"
                "        ? [\n"
                '            { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '            { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '            { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '            { id: "liked", label: Translation.tr("Liked"), symbol: "favorite" }\n'
                "        ]\n"
                "        : [\n"
                '            { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '            { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '            { id: "library", label: Translation.tr("Library"), symbol: "library_music" }\n'
                "        ]\n",
                "    readonly property var navItems: (!MusicSources.online || MusicStore.signedIn)\n"
                "        ? [\n"
                '            { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '            { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '            { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '            { id: "liked", label: Translation.tr("Liked"), symbol: "favorite" },\n'
                '            { id: "history", label: Translation.tr("History"), symbol: "history" }\n'
                "        ]\n"
                "        : [\n"
                '            { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '            { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '            { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '            { id: "history", label: Translation.tr("History"), symbol: "history" }\n'
                "        ]\n",
            ),
        ],
    ),
    (
        "apps/music/chrome/MusicRailCompact.qml",
        [
            (
                "    readonly property var navItems: (!MusicSources.online || MusicStore.signedIn)\n"
                "        ? [\n"
                '            { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '            { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '            { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '            { id: "liked", label: Translation.tr("Liked"), symbol: "favorite" }\n'
                "        ]\n"
                "        : [\n"
                '            { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '            { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '            { id: "library", label: Translation.tr("Library"), symbol: "library_music" }\n'
                "        ]\n",
                "    readonly property var navItems: (!MusicSources.online || MusicStore.signedIn)\n"
                "        ? [\n"
                '            { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '            { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '            { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '            { id: "liked", label: Translation.tr("Liked"), symbol: "favorite" },\n'
                '            { id: "history", label: Translation.tr("History"), symbol: "history" }\n'
                "        ]\n"
                "        : [\n"
                '            { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '            { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '            { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '            { id: "history", label: Translation.tr("History"), symbol: "history" }\n'
                "        ]\n",
            ),
        ],
    ),
    (
        "apps/music/chrome/MusicDock.qml",
        [
            (
                "    readonly property var navItems: (!MusicSources.online || MusicStore.signedIn) ? [\n"
                '        { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '        { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '        { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '        { id: "liked", label: Translation.tr("Liked"), symbol: "favorite" }\n'
                "    ] : [\n"
                '        { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '        { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '        { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '        { id: "signin", label: Translation.tr("Sign in"), symbol: "login", accent: true }\n'
                "    ]\n",
                "    readonly property var navItems: (!MusicSources.online || MusicStore.signedIn) ? [\n"
                '        { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '        { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '        { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '        { id: "liked", label: Translation.tr("Liked"), symbol: "favorite" },\n'
                '        { id: "history", label: Translation.tr("History"), symbol: "history" }\n'
                "    ] : [\n"
                '        { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '        { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '        { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '        { id: "history", label: Translation.tr("History"), symbol: "history" },\n'
                '        { id: "signin", label: Translation.tr("Sign in"), symbol: "login", accent: true }\n'
                "    ]\n",
            ),
        ],
    ),
    (
        "apps/music/chrome/MusicDockNav.qml",
        [
            (
                "    readonly property var allItems: (!MusicSources.online || MusicStore.signedIn) ? [\n"
                '        { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '        { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '        { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '        { id: "liked", label: Translation.tr("Liked"), symbol: "favorite" }\n'
                "    ] : [\n"
                '        { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '        { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '        { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '        { id: "signin", label: Translation.tr("Sign in"), symbol: "login", accent: true }\n'
                "    ]\n",
                "    readonly property var allItems: (!MusicSources.online || MusicStore.signedIn) ? [\n"
                '        { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '        { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '        { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '        { id: "liked", label: Translation.tr("Liked"), symbol: "favorite" },\n'
                '        { id: "history", label: Translation.tr("History"), symbol: "history" }\n'
                "    ] : [\n"
                '        { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '        { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '        { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '        { id: "history", label: Translation.tr("History"), symbol: "history" },\n'
                '        { id: "signin", label: Translation.tr("Sign in"), symbol: "login", accent: true }\n'
                "    ]\n",
            ),
        ],
    ),
    (
        "apps/music/chrome/MusicTopBarImmersive.qml",
        [
            (
                "    readonly property var navItems: (!MusicSources.online || MusicStore.signedIn) ? [\n"
                '        { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '        { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '        { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '        { id: "liked", label: Translation.tr("Liked"), symbol: "favorite" }\n'
                "    ] : [\n"
                '        { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '        { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '        { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '        { id: "liked", label: Translation.tr("Liked"), symbol: "favorite" }\n'
                "    ]\n",
                "    readonly property var navItems: (!MusicSources.online || MusicStore.signedIn) ? [\n"
                '        { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '        { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '        { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '        { id: "liked", label: Translation.tr("Liked"), symbol: "favorite" },\n'
                '        { id: "history", label: Translation.tr("History"), symbol: "history" }\n'
                "    ] : [\n"
                '        { id: "home", label: Translation.tr("Home"), symbol: "home" },\n'
                '        { id: "explore", label: Translation.tr("Explore"), symbol: "explore" },\n'
                '        { id: "library", label: Translation.tr("Library"), symbol: "library_music" },\n'
                '        { id: "liked", label: Translation.tr("Liked"), symbol: "favorite" },\n'
                '        { id: "history", label: Translation.tr("History"), symbol: "history" }\n'
                "    ]\n",
            ),
        ],
    ),
    (
        "apps/music/pages/LibraryPage.qml",
        [
            (
                "                MusicHero {\n"
                "                    width: parent.width\n"
                "                    spec: MusicStyle.heroSpec.library\n"
                '                    caption: Translation.tr("Your library")\n'
                '                    title: Translation.tr("Library")\n'
                "                    side: RowLayout {\n"
                "                        spacing: MusicStyle.gap\n"
                "                        MusicShortcutCard {\n"
                "                            Layout.fillWidth: true\n"
                "                            Layout.preferredWidth: 1\n"
                '                            title: Translation.tr("Liked songs")\n'
                '                            subtitle: Translation.tr("Automatic playlist")\n'
                '                            symbol: "favorite"\n'
                '                            shape: "Sunny"\n'
                "                            fill: MusicStyle.colPrimaryContainer\n"
                "                            foreground: MusicStyle.colOnPrimaryContainer\n"
                '                            onClicked: MusicNav.go("liked")\n'
                "                        }\n"
                "                    }\n"
                "                    MusicButton {\n"
                "                        visible: MusicStore.signedIn\n"
                '                        kind: "filled"\n'
                '                        symbol: "add"\n'
                '                        label: Translation.tr("New playlist")\n'
                '                        onClicked: MusicStore.openSheet("playlistEdit", {})\n'
                "                    }\n"
                "                }\n",
                "                MusicHero {\n"
                "                    id: libHero\n"
                "                    width: parent.width\n"
                "                    spec: MusicStyle.heroSpec.library\n"
                '                    caption: Translation.tr("Your library")\n'
                '                    title: Translation.tr("Library")\n'
                "                    side: GridLayout {\n"
                "                        columns: width < 360 ? 1 : 2\n"
                "                        columnSpacing: MusicStyle.gap\n"
                "                        rowSpacing: MusicStyle.gap\n"
                "                        MusicShortcutCard {\n"
                "                            Layout.fillWidth: true\n"
                "                            Layout.preferredWidth: 1\n"
                '                            title: Translation.tr("Liked songs")\n'
                '                            subtitle: Translation.tr("Automatic playlist")\n'
                '                            symbol: "favorite"\n'
                '                            shape: "Sunny"\n'
                "                            fill: MusicStyle.colPrimaryContainer\n"
                "                            foreground: MusicStyle.colOnPrimaryContainer\n"
                '                            onClicked: MusicNav.go("liked")\n'
                "                        }\n"
                "                        MusicShortcutCard {\n"
                "                            Layout.fillWidth: true\n"
                "                            Layout.preferredWidth: 1\n"
                '                            title: Translation.tr("Downloads")\n'
                "                            subtitle: MusicDownloads.activeCount > 0\n"
                '                                ? Translation.tr("%1 downloading").arg(MusicDownloads.activeCount)\n'
                '                                : Translation.tr("Saved offline")\n'
                '                            symbol: MusicDownloads.activeCount > 0 ? "downloading" : "download_done"\n'
                '                            shape: "Cookie9Sided"\n'
                "                            fill: MusicStyle.colSecondaryContainer\n"
                "                            foreground: MusicStyle.colOnSecondaryContainer\n"
                '                            onClicked: MusicNav.go("downloads")\n'
                "                        }\n"
                "                    }\n"
                "                    MusicButton {\n"
                "                        visible: MusicStore.signedIn\n"
                '                        kind: "filled"\n'
                '                        symbol: "add"\n'
                '                        label: Translation.tr("New playlist")\n'
                '                        onClicked: MusicStore.openSheet("playlistEdit", {})\n'
                "                    }\n"
                "                    MusicButton {\n"
                "                        visible: libHero.narrow\n"
                '                        kind: "tonal"\n'
                '                        symbol: MusicDownloads.activeCount > 0 ? "downloading" : "download_done"\n'
                "                        label: MusicDownloads.activeCount > 0\n"
                '                            ? Translation.tr("Downloads (%1)").arg(MusicDownloads.activeCount)\n'
                '                            : Translation.tr("Downloads")\n'
                '                        onClicked: MusicNav.go("downloads")\n'
                "                    }\n"
                "                }\n",
            ),
        ],
    ),
    (
        "apps/music/pages/SourceLibraryView.qml",
        [
            (
                "        MusicHero {\n"
                "            width: parent.width\n"
                "            spec: MusicStyle.heroSpec.library\n"
                '            caption: MusicSources.local ? Translation.tr("Local library") : MusicSources.name\n'
                '            title: Translation.tr("Library")\n'
                "            side: RowLayout {\n"
                "                spacing: MusicStyle.gap\n"
                "                MusicShortcutCard {\n"
                "                    Layout.fillWidth: true\n"
                "                    Layout.preferredWidth: 1\n"
                '                    title: Translation.tr("Liked songs")\n'
                '                    subtitle: MusicSources.local ? Translation.tr("Saved in this app") : Translation.tr("Favorites on server")\n'
                '                    symbol: "favorite"\n'
                '                    shape: "Sunny"\n'
                "                    fill: MusicStyle.colPrimaryContainer\n"
                "                    foreground: MusicStyle.colOnPrimaryContainer\n"
                '                    onClicked: MusicNav.go("liked")\n'
                "                }\n"
                "            }\n"
                "            MusicButton {\n"
                '                kind: "filled"\n'
                '                symbol: "add"\n'
                "                isEnabled: root.canRemoteMutate\n"
                '                label: Translation.tr("New playlist")\n'
                "                onClicked: {\n"
                "                    if (!root.canRemoteMutate) return;\n"
                "                    root.creatingPlaylist = !root.creatingPlaylist;\n"
                "                    if (root.creatingPlaylist) newPlField.forceActiveFocus();\n"
                "                }\n"
                "            }\n"
                "            MusicButton {\n"
                "                visible: MusicSources.local\n"
                '                kind: "tonal"\n'
                '                symbol: "create_new_folder"\n'
                '                label: Translation.tr("Add folder")\n'
                "                onClicked: MusicSources.addFolder()\n"
                "            }\n"
                "        }\n",
                "        MusicHero {\n"
                "            id: sourceLibHero\n"
                "            width: parent.width\n"
                "            spec: MusicStyle.heroSpec.library\n"
                '            caption: MusicSources.local ? Translation.tr("Local library") : MusicSources.name\n'
                '            title: Translation.tr("Library")\n'
                "            side: GridLayout {\n"
                "                columns: width < 360 ? 1 : 2\n"
                "                columnSpacing: MusicStyle.gap\n"
                "                rowSpacing: MusicStyle.gap\n"
                "                MusicShortcutCard {\n"
                "                    Layout.fillWidth: true\n"
                "                    Layout.preferredWidth: 1\n"
                '                    title: Translation.tr("Liked songs")\n'
                '                    subtitle: MusicSources.local ? Translation.tr("Saved in this app") : Translation.tr("Favorites on server")\n'
                '                    symbol: "favorite"\n'
                '                    shape: "Sunny"\n'
                "                    fill: MusicStyle.colPrimaryContainer\n"
                "                    foreground: MusicStyle.colOnPrimaryContainer\n"
                '                    onClicked: MusicNav.go("liked")\n'
                "                }\n"
                "                MusicShortcutCard {\n"
                "                    Layout.fillWidth: true\n"
                "                    Layout.preferredWidth: 1\n"
                '                    title: Translation.tr("Downloads")\n'
                "                    subtitle: MusicDownloads.activeCount > 0\n"
                '                        ? Translation.tr("%1 downloading").arg(MusicDownloads.activeCount)\n'
                '                        : Translation.tr("Saved offline")\n'
                '                    symbol: MusicDownloads.activeCount > 0 ? "downloading" : "download_done"\n'
                '                    shape: "Cookie9Sided"\n'
                "                    fill: MusicStyle.colSecondaryContainer\n"
                "                    foreground: MusicStyle.colOnSecondaryContainer\n"
                '                    onClicked: MusicNav.go("downloads")\n'
                "                }\n"
                "            }\n"
                "            MusicButton {\n"
                '                kind: "filled"\n'
                '                symbol: "add"\n'
                "                isEnabled: root.canRemoteMutate\n"
                '                label: Translation.tr("New playlist")\n'
                "                onClicked: {\n"
                "                    if (!root.canRemoteMutate) return;\n"
                "                    root.creatingPlaylist = !root.creatingPlaylist;\n"
                "                    if (root.creatingPlaylist) newPlField.forceActiveFocus();\n"
                "                }\n"
                "            }\n"
                "            MusicButton {\n"
                "                visible: MusicSources.local\n"
                '                kind: "tonal"\n'
                '                symbol: "create_new_folder"\n'
                '                label: Translation.tr("Add folder")\n'
                "                onClicked: MusicSources.addFolder()\n"
                "            }\n"
                "            MusicButton {\n"
                "                visible: sourceLibHero.narrow\n"
                '                kind: "tonal"\n'
                '                symbol: MusicDownloads.activeCount > 0 ? "downloading" : "download_done"\n'
                "                label: MusicDownloads.activeCount > 0\n"
                '                    ? Translation.tr("Downloads (%1)").arg(MusicDownloads.activeCount)\n'
                '                    : Translation.tr("Downloads")\n'
                '                onClicked: MusicNav.go("downloads")\n'
                "            }\n"
                "        }\n",
            ),
        ],
    ),
    (
        "apps/music/pages/PreferencesPage.qml",
        [
            (
                '        { id: "audio", label: Translation.tr("Audio"), symbol: "graphic_eq" },\n'
                '        { id: "sources", label: Translation.tr("Sources and account"), symbol: "dns" },\n',
                '        { id: "audio", label: Translation.tr("Audio"), symbol: "graphic_eq" },\n'
                '        { id: "downloads", label: Translation.tr("Downloads"), symbol: "download" },\n'
                '        { id: "sources", label: Translation.tr("Sources and account"), symbol: "dns" },\n',
            ),
            (
                "                }\n"
                "            }\n"
                "            MusicStatusRow {\n",
                "                }\n"
                "            }\n"
                "            DownloadsPrefsPane {\n"
                "                Layout.fillWidth: true\n"
                '                visible: root.tab === "downloads"\n'
                "            }\n"
                "            MusicStatusRow {\n",
            ),
        ],
    ),
    (
        "apps/music/MusicStore.qml",
        [
            (
                "    function shutdown(): void {\n"
                "        release();\n"
                "        backend.shutdown();\n"
                "    }\n",
                "    function shutdown(): void {\n"
                "        release();\n"
                "        MusicDownloads.shutdown();\n"
                "        backend.shutdown();\n"
                "    }\n",
            ),
        ],
    ),
    (
        "scripts/ytmusic/worker",
        [
            (
                '[[ ${1:-} != --audio* && ${1:-} != --clip ]] || export NODE_OPTIONS="${NODE_OPTIONS:---max-old-space-size=384 --max-semi-space-size=4}"\n',
                '[[ ${1:-} != --audio* && ${1:-} != --clip && ${1:-} != --download ]] || export NODE_OPTIONS="${NODE_OPTIONS:---max-old-space-size=384 --max-semi-space-size=4}"\n',
            ),
            (
                'exec "$python" "$base/backend.py" "$@"\n',
                "if [[ ${1:-} == --download ]]; then\n"
                "    shift\n"
                '    exec "$python" "$base/download_music.py" "$@" 9>&-\n'
                "fi\n"
                'exec "$python" "$base/backend.py" "$@"\n',
            ),
        ],
    ),
]


def default_ii_dir() -> Path:
    xdg_config = os.environ.get("XDG_CONFIG_HOME")
    base = Path(xdg_config) if xdg_config else (Path.home() / ".config")
    return base / "quickshell" / "ii"


def default_state_dir() -> Path:
    xdg_data = os.environ.get("XDG_DATA_HOME")
    base = Path(xdg_data) if xdg_data else (Path.home() / ".local" / "share")
    return base / "ii" / "music-downloader"


def ext_version() -> str:
    try:
        return str(json.loads(MANIFEST_PATH.read_text(encoding="utf-8")).get("version") or "1.0.0")
    except (OSError, ValueError):
        return "1.0.0"


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def atomic_write(path: Path, content: bytes, mode: int | None = None) -> None:
    tmp = path.with_name(f".{path.name}.ii-dl.tmp")
    tmp.write_bytes(content)
    if mode is not None:
        os.chmod(tmp, mode)
    os.replace(tmp, path)


def check_deps(ii_dir: Path) -> dict[str, Any]:
    tools = {
        "python3": shutil.which("python3") is not None,
        "ffmpeg": shutil.which("ffmpeg") is not None,
        "uv": shutil.which("uv") is not None,
        "node": shutil.which("node") is not None,
        "iiMusic": (ii_dir / "apps" / "music.qml").is_file(),
    }
    missing = [name for name, ok in tools.items() if not ok and name != "node"]
    return {"tools": tools, "missing": missing}


def read_state(state_dir: Path) -> dict[str, Any]:
    sf = state_dir / "state.json"
    if not sf.is_file():
        return {}
    try:
        data = json.loads(sf.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def inspect_status(ii_dir: Path, state_dir: Path) -> dict[str, Any]:
    deps = check_deps(ii_dir)
    marker = (state_dir / "enabled").is_file()
    state = read_state(state_dir)
    version = ext_version()

    copied_ok = True
    copied_outdated = False
    for src_rel, dst_rel, _ in COPIED_FILES:
        src = EXT_ROOT / src_rel
        dst = ii_dir / dst_rel
        if not dst.is_file():
            copied_ok = False
        elif sha256_file(src) != sha256_file(dst):
            copied_outdated = True

    patched_files = 0
    partial_files = 0
    conflicts: list[str] = []
    for rel, hunks in PATCHES:
        target = ii_dir / rel
        if not target.is_file():
            conflicts.append(rel)
            continue
        text = target.read_text(encoding="utf-8")
        present = sum(1 for _, new in hunks if new in text)
        if present == len(hunks):
            patched_files += 1
        elif present > 0:
            partial_files += 1
        else:
            all_match = all(text.count(old) == 1 for old, _ in hunks)
            if not all_match:
                conflicts.append(rel)

    all_patched = patched_files == len(PATCHES)
    installed = copied_ok and all_patched
    needs_update = installed and (copied_outdated or state.get("version") != version)
    partially_installed = (not installed) and (patched_files > 0 or partial_files > 0 or any((ii_dir / d).is_file() for _, d, _ in COPIED_FILES))

    return {
        "installed": installed,
        "partial": partially_installed,
        "enabled": marker,
        "needsUpdate": needs_update,
        "installedVersion": str(state.get("version") or ""),
        "extensionVersion": version,
        "iiDir": str(ii_dir),
        "conflicts": conflicts,
        "missing": deps["missing"],
        "tools": deps["tools"],
        "compatible": len(conflicts) == 0 and deps["tools"]["iiMusic"],
    }


def apply_integration(ii_dir: Path, state_dir: Path) -> dict[str, Any]:
    deps = check_deps(ii_dir)
    if not deps["tools"]["iiMusic"]:
        return {"status": "error", "error": f"ii Music was not found under {ii_dir}"}

    backup_dir = state_dir / "backups"
    backup_dir.mkdir(parents=True, exist_ok=True)
    state_dir.mkdir(parents=True, exist_ok=True)

    # Phase 1: compute all patched file contents before modifying anything.
    planned_patches: list[tuple[Path, str, bytes, bytes, int]] = []
    for rel, hunks in PATCHES:
        target = ii_dir / rel
        if not target.is_file():
            return {"status": "error", "error": f"Missing expected file: {rel}"}
        orig_bytes = target.read_bytes()
        orig_mode = target.stat().st_mode & 0o777
        text = orig_bytes.decode("utf-8")
        new_text = text
        for old, new in hunks:
            if new in new_text:
                continue
            count = new_text.count(old)
            if count != 1:
                return {
                    "status": "error",
                    "error": f"Could not apply hook to {rel} (anchor matched {count} times; your ii version may differ)",
                }
            new_text = new_text.replace(old, new, 1)
        planned_patches.append((target, rel, orig_bytes, new_text.encode("utf-8"), orig_mode))

    # Phase 2: write backups, copy files, and patch files with rollback on failure.
    modified: list[tuple[Path, bytes, int]] = []
    created: list[Path] = []
    try:
        for src_rel, dst_rel, is_exec in COPIED_FILES:
            src = EXT_ROOT / src_rel
            dst = ii_dir / dst_rel
            dst.parent.mkdir(parents=True, exist_ok=True)
            if dst.exists():
                modified.append((dst, dst.read_bytes(), dst.stat().st_mode & 0o777))
            else:
                created.append(dst)
            mode = 0o755 if is_exec else 0o644
            atomic_write(dst, src.read_bytes(), mode)

        for target, rel, orig_bytes, new_bytes, orig_mode in planned_patches:
            if new_bytes == orig_bytes:
                continue
            bak = backup_dir / rel
            bak.parent.mkdir(parents=True, exist_ok=True)
            if not bak.exists():
                atomic_write(bak, orig_bytes, orig_mode)
            modified.append((target, orig_bytes, orig_mode))
            atomic_write(target, new_bytes, orig_mode)

        qmldir_test = ii_dir / "apps" / "music" / "tests" / "test_qmldir.py"
        if qmldir_test.is_file():
            check = subprocess.run(
                [sys.executable, str(qmldir_test)],
                capture_output=True,
                text=True,
                timeout=30,
            )
            if check.returncode != 0:
                raise RuntimeError(f"qmldir check failed: {(check.stdout + check.stderr).strip()[:300]}")
    except Exception as exc:
        for path, old_bytes, old_mode in reversed(modified):
            try:
                atomic_write(path, old_bytes, old_mode)
            except OSError:
                pass
        for path in created:
            try:
                path.unlink()
            except OSError:
                pass
        return {"status": "error", "error": str(exc)}

    state = {
        "version": ext_version(),
        "iiDir": str(ii_dir),
        "copiedFiles": [dst for _, dst, _ in COPIED_FILES],
        "patchedFiles": [rel for rel, _ in PATCHES],
    }
    atomic_write(state_dir / "state.json", (json.dumps(state, indent=2) + "\n").encode("utf-8"), 0o644)
    atomic_write(state_dir / "enabled", b"1\n", 0o644)
    return {"status": "ok", "action": "applied", **inspect_status(ii_dir, state_dir)}


def remove_integration(ii_dir: Path, state_dir: Path) -> dict[str, Any]:
    errors: list[str] = []

    for rel, hunks in PATCHES:
        target = ii_dir / rel
        if not target.is_file():
            continue
        try:
            orig_mode = target.stat().st_mode & 0o777
            text = target.read_text(encoding="utf-8")
            updated = text
            for old, new in reversed(hunks):
                if new in updated:
                    updated = updated.replace(new, old, 1)
            if updated != text:
                atomic_write(target, updated.encode("utf-8"), orig_mode)
        except OSError as exc:
            errors.append(f"{rel}: {exc}")

    for _, dst_rel, _ in COPIED_FILES:
        dst = ii_dir / dst_rel
        if dst.is_file():
            try:
                dst.unlink()
            except OSError as exc:
                errors.append(f"{dst_rel}: {exc}")

    for marker_name in ("enabled", "state.json"):
        mp = state_dir / marker_name
        if mp.exists():
            try:
                mp.unlink()
            except OSError:
                pass

    if errors:
        return {"status": "error", "error": "; ".join(errors)}
    return {"status": "ok", "action": "removed", **inspect_status(ii_dir, state_dir)}


def autoload(ii_dir: Path, state_dir: Path) -> dict[str, Any]:
    if not (state_dir / "enabled").is_file():
        return {"status": "ok", "action": "noop", "reason": "not_enabled"}
    st = inspect_status(ii_dir, state_dir)
    if st["installed"] and not st["needsUpdate"]:
        return {"status": "ok", "action": "noop", "reason": "up_to_date"}
    if not st["compatible"]:
        return {"status": "ok", "action": "skipped", "reason": "incompatible", "conflicts": st["conflicts"]}
    return apply_integration(ii_dir, state_dir)


def main() -> int:
    parser = argparse.ArgumentParser(description="Manage ii Music Downloader integration")
    parser.add_argument("--ii-dir", type=Path, default=default_ii_dir())
    parser.add_argument("--state-dir", type=Path, default=default_state_dir())
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--status-json", action="store_true")
    group.add_argument("--apply", action="store_true")
    group.add_argument("--remove", action="store_true")
    group.add_argument("--autoload", action="store_true")
    args = parser.parse_args()

    ii_dir = args.ii_dir.expanduser().resolve()
    state_dir = args.state_dir.expanduser().resolve()

    if args.status_json:
        out = {"status": "ok", **inspect_status(ii_dir, state_dir)}
    elif args.apply:
        out = apply_integration(ii_dir, state_dir)
    elif args.remove:
        out = remove_integration(ii_dir, state_dir)
    else:
        out = autoload(ii_dir, state_dir)

    print(json.dumps(out))
    return 0 if out.get("status") == "ok" else 1


if __name__ == "__main__":
    sys.exit(main())
