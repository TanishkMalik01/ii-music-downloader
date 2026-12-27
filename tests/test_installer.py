#!/usr/bin/env python3
"""Tests for scripts/install-music-downloader.py against isolated copies of ii files."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

EXT_ROOT = Path(__file__).resolve().parents[1]
INSTALLER = EXT_ROOT / "scripts" / "install-music-downloader.py"
MANIFEST = EXT_ROOT / "extension.json"


def run_installer(ii_dir: Path, state_dir: Path, *flags: str) -> tuple[int, dict]:
    proc = subprocess.run(
        [sys.executable, str(INSTALLER), "--ii-dir", str(ii_dir), "--state-dir", str(state_dir), *flags],
        capture_output=True,
        text=True,
        check=False,
    )
    return proc.returncode, json.loads(proc.stdout)


def make_clean_fixture(base: Path) -> dict[str, bytes]:
    """Build a minimal ii tree from real upstream files if available via /tmp/up_*."""
    mapping = {
        "apps/music/qmldir": (
            "module qs.music\n"
            "singleton MusicCatalogIndex 1.0 MusicCatalogIndex.qml\n"
            "LikedPage 1.0 pages/LikedPage.qml\n"
            "MusicDialog 1.0 overlays/MusicDialog.qml\n"
        ),
        "apps/music/chrome/MusicPlayerOverflowMenu.qml": (
            "QtObject {\n"
            "    property bool showStop: true\n"
            "    readonly property bool canLike: true\n"
            '        && (root.playingSourceKind !== "online" || !!MusicStore.caps?.like)\n'
            "    function popupFrom(target) {\n"
            "        if (root.showModes) {\n"
            "        }\n"
            "    }\n"
            "}\n"
        ),
        "apps/music/chrome/MusicPlayerBar.qml": (
            "Rectangle {\n"
            "    readonly property bool moreShown: !root.modesShown || !root.sliderShown || root.sourceDiffers\n"
            "}\n"
        ),
        "apps/music/overlays/MusicMenu.qml": (
            "Item {\n"
            "    function buildGroups(s) {\n"
            '            g1.push({ icon: "open_in_new", label: Translation.tr("Open"), run: () => MusicStore.activate(it, null, 0, it.title) });\n'
            '        if (ctx === "player") {\n'
            '            g2.push({ icon: kept ? "library_add_check" : "library_add", label: kept ? Translation.tr("Remove from library") : Translation.tr("Save to library"), run: () => MusicStore.toggleSongSaved(it) });\n'
            "        }\n"
            '            g4.push({ icon: "bedtime", label: MusicStore.sleepAtTrackEnd ? Translation.tr("Keep playing after this track") : Translation.tr("Stop at the end of this track"), run: () => MusicStore.setSleepTimer(MusicStore.sleepAtTrackEnd ? 0 : -1) });\n'
            "    }\n"
            "}\n"
        ),
        "apps/music/chrome/MusicShell.qml": (
            "Rectangle {\n"
            "    readonly property var pageFiles: ({\n"
            '        library: "LibraryPage", liked: "LikedPage",\n'
            "    })\n"
            '        case "liked": return Translation.tr("Liked songs");\n'
            "    MusicDialog {\n"
            "        id: dialog\n"
            "        Connections {\n"
            "            target: MusicStore\n"
            "            function onDialogRequested(spec) { dialog.show(spec); }\n"
            "        }\n"
            "    }\n"
            "}\n"
        ),
        "apps/music/chrome/MusicRail.qml": (
            "Rectangle {\n"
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
            "        ]\n"
            "}\n"
        ),
        "apps/music/chrome/MusicRailCompact.qml": (
            "Rectangle {\n"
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
            "        ]\n"
            "}\n"
        ),
        "apps/music/chrome/MusicDock.qml": (
            "ColumnLayout {\n"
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
            "    ]\n"
            "}\n"
        ),
        "apps/music/chrome/MusicDockNav.qml": (
            "RowLayout {\n"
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
            "    ]\n"
            "}\n"
        ),
        "apps/music/chrome/MusicTopBarImmersive.qml": (
            "Item {\n"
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
            "    ]\n"
            "}\n"
        ),
        "apps/music/pages/LibraryPage.qml": (
            "Item {\n"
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
            "                }\n"
            "}\n"
        ),
        "apps/music/pages/SourceLibraryView.qml": (
            "Item {\n"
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
            "        }\n"
            "}\n"
        ),
        "apps/music/pages/PreferencesPage.qml": (
            "MusicPage {\n"
            "    readonly property var tabs: [\n"
            '        { id: "audio", label: Translation.tr("Audio"), symbol: "graphic_eq" },\n'
            '        { id: "sources", label: Translation.tr("Sources and account"), symbol: "dns" },\n'
            "    ]\n"
            "                }\n"
            "            }\n"
            "            MusicStatusRow {\n"
            "}\n"
        ),
        "apps/music/MusicStore.qml": (
            "Singleton {\n"
            "    function shutdown(): void {\n"
            "        release();\n"
            "        backend.shutdown();\n"
            "    }\n"
            "}\n"
        ),
        "scripts/ytmusic/worker": (
            "#!/usr/bin/env bash\n"
            '[[ ${1:-} != --audio* && ${1:-} != --clip ]] || export NODE_OPTIONS="${NODE_OPTIONS:---max-old-space-size=384 --max-semi-space-size=4}"\n'
            'exec "$python" "$base/backend.py" "$@"\n'
        ),
        "apps/music.qml": "Scope {}\n",
    }
    originals: dict[str, bytes] = {}
    for rel, content in mapping.items():
        p = base / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        raw = content.encode("utf-8")
        p.write_bytes(raw)
        if rel == "scripts/ytmusic/worker":
            os.chmod(p, 0o755)
        originals[rel] = raw
    return originals


class InstallerTest(unittest.TestCase):
    def test_manifest_contract(self) -> None:
        data = json.loads(MANIFEST.read_text(encoding="utf-8"))
        self.assertEqual(data["api"], 1)
        self.assertEqual(data["id"], "music-downloader")
        for key in ("service", "config", "settings"):
            self.assertTrue((EXT_ROOT / data[key]).is_file(), f"missing {key}")
        self.assertIsInstance(data["cleanup"], list)

    def test_apply_idempotent_autoload_and_remove(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            ii_dir = root / "ii"
            state_dir = root / "state"
            originals = make_clean_fixture(ii_dir)

            rc, st = run_installer(ii_dir, state_dir, "--status-json")
            self.assertEqual(rc, 0)
            self.assertFalse(st["installed"])
            self.assertTrue(st["compatible"])

            # Autoload before user enables/installs is a no-op.
            rc, au = run_installer(ii_dir, state_dir, "--autoload")
            self.assertEqual(rc, 0)
            self.assertEqual(au["action"], "noop")
            self.assertFalse((ii_dir / "apps/music/MusicDownloads.qml").exists())

            # Apply hooks.
            rc, ap = run_installer(ii_dir, state_dir, "--apply")
            self.assertEqual(rc, 0, ap)
            self.assertTrue(ap["installed"])
            self.assertTrue(ap["enabled"])
            self.assertFalse(ap["needsUpdate"])
            self.assertTrue((ii_dir / "apps/music/MusicDownloads.qml").is_file())
            self.assertTrue((ii_dir / "apps/music/overlays/MusicDownloadDialog.qml").is_file())
            self.assertTrue((ii_dir / "apps/music/overlays/MusicDownloadsDialog.qml").is_file())
            self.assertTrue((ii_dir / "apps/music/pages/DownloadsPage.qml").is_file())
            self.assertTrue((ii_dir / "apps/music/pages/DownloadsPrefsPane.qml").is_file())
            self.assertTrue((ii_dir / "apps/music/pages/HistoryPage.qml").is_file())
            self.assertTrue(os.access(ii_dir / "scripts/ytmusic/download_music.py", os.X_OK))
            self.assertTrue(os.access(ii_dir / "scripts/ytmusic/disk_space.py", os.X_OK))
            self.assertTrue(os.access(ii_dir / "scripts/ytmusic/list_downloads.py", os.X_OK))

            # Second apply is idempotent (no duplicate insertions).
            first_qmldir = (ii_dir / "apps/music/qmldir").read_text(encoding="utf-8")
            rc, ap2 = run_installer(ii_dir, state_dir, "--apply")
            self.assertEqual(rc, 0, ap2)
            self.assertEqual((ii_dir / "apps/music/qmldir").read_text(encoding="utf-8"), first_qmldir)

            # Remove reverses every single modified file byte-for-byte.
            rc, rm = run_installer(ii_dir, state_dir, "--remove")
            self.assertEqual(rc, 0, rm)
            self.assertFalse(rm["installed"])
            self.assertFalse(rm["enabled"])
            self.assertFalse((ii_dir / "apps/music/MusicDownloads.qml").exists())
            self.assertFalse((ii_dir / "apps/music/overlays/MusicDownloadsDialog.qml").exists())
            self.assertFalse((ii_dir / "apps/music/pages/DownloadsPage.qml").exists())
            self.assertFalse((ii_dir / "apps/music/pages/DownloadsPrefsPane.qml").exists())
            self.assertFalse((ii_dir / "apps/music/pages/HistoryPage.qml").exists())
            self.assertFalse((ii_dir / "scripts/ytmusic/download_music.py").exists())
            self.assertFalse((ii_dir / "scripts/ytmusic/list_downloads.py").exists())
            for rel, expected in originals.items():
                self.assertEqual((ii_dir / rel).read_bytes(), expected, f"mismatch after remove: {rel}")

    def test_conflict_rolls_back_without_changes(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            ii_dir = root / "ii"
            state_dir = root / "state"
            originals = make_clean_fixture(ii_dir)
            (ii_dir / "apps/music/MusicStore.qml").write_text("Singleton {}\n", encoding="utf-8")
            rc, ap = run_installer(ii_dir, state_dir, "--apply")
            self.assertEqual(rc, 1)
            self.assertEqual(ap["status"], "error")
            self.assertFalse((ii_dir / "apps/music/MusicDownloads.qml").exists())
            self.assertEqual((ii_dir / "apps/music/qmldir").read_bytes(), originals["apps/music/qmldir"])


if __name__ == "__main__":
    unittest.main()
