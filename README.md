# ii-music-downloader (`Music Downloader & History` v1.2.1)

`ii-p3drovfx` extension that adds direct downloads for songs, albums, and playlists inside **ii Music**, with a first-time setup dialog, persistent settings in the Settings app, download size estimation, free disk-space checks, a Library **Downloads** folder, and a unified **History** tab (Listening + Downloads).

## Features

- **Single song downloads:** Adds **Download song** (plus **Downloads** and **Cancel download** while active) to both the bottom player overflow menu (`⋮`) and the Now Playing / track menus.
- **Album & playlist downloads:** Adds **Download album** / **Download playlist** to collection right-click menus (online YouTube Music items only).
- **Unified History tab:** Adds a **History** tab across all navigation layouts (`MusicRail`, `MusicRailCompact`, `MusicDock`, `MusicDockNav`, `MusicTopBarImmersive`) opening `HistoryPage.qml` with:
  - **Listening:** Online YouTube Music account history (`op: "page", section: "history"`) or local/server history (`MusicCatalogIndex.history()`) with **Play**, **Shuffle**, and **Add to queue**.
  - **Downloads:** Active download progress, queued jobs, and persistent download history with **Open Downloads**, **Open folder**, and **Clear history**.
- **Downloads queue & history dialog:** Adds a **Downloads** manager dialog showing active download progress, queued jobs, and persistent download history (`done`, `skipped`, `partial`, `cancelled`, `failed`) with **Open folder** and **Clear history** actions.
- **Library Downloads folder:** Adds a dedicated **Downloads** shortcut card in **Library** (online and local/server sources, plus a narrow-width action button) opening a browsable offline page for downloaded subfolders and tracks with metadata/cover hydration, **Play all** / **Shuffle**, video playback via `xdg-open`, active progress banner, and automatic refresh.
- **First-time setup dialog:** Prompts on your first download for:
  - Download mode: **Audio only** or **Video (MP4)**
  - Audio format: **MP3**, **M4A**, **Opus**, **OGG**, **FLAC**, or **Best** (original stream)
  - Audio quality / bitrate: **Best**, **320**, **192**, or **128 kbps** (lossless / original note for FLAC and Best)
  - Download folder (defaults to `~/Music/ii-music`) with folder picker
  - Collection organization: **Subfolder per collection** (numbered tracks) or **Flat folder**
  - Metadata embedding, cover art embedding, and optional `.m3u` playlist file generation
- **Size estimation & disk-space checks:**
  - Live estimated download size in the setup dialog as you switch format/quality/cover art
  - Free space readout on the target mount point (including not-yet-created folders)
  - Blocks downloads when disk space is insufficient and prompts when remaining free space would drop below `200 MB`
  - Reports estimated size + free space on start and exact saved byte total on completion
  - Stops batch downloads gracefully if disk space drops below `10 MB` (`no_space` protection)
- **Preferences → Downloads tab:** Adds a **Downloads** tab inside `ii Music → Preferences` (`DownloadsPrefsPane.qml`) with every option from the first-time setup dialog (mode, format, bitrate, download folder with picker & free-space readout, subfolder/flat layout, embed metadata, embed cover art, `.m3u`, and skip-prompt toggle). Every change persists immediately and applies to the next download.
- **Settings integration:** Change any preference anytime under **ii Music → Preferences → Downloads** or **Settings → Hyprland → Extensions → Music Downloader & History → Configure**. Toggle off **Skip first-time setup prompt** to re-prompt on the next download.

## Requirements

- **`ii-p3drovfx` Extension API:** `1` (`Settings → Hyprland → Extensions`)
- **System tools:** `python3`, `ffmpeg`, `uv` (reuses ii Music's pinned `yt-dlp` and `mutagen` environment), and optionally `node` for YouTube signature solving

## Install

1. Open **Settings → Hyprland → Extensions** in `ii-p3drovfx`.
2. Find **Music Downloader & History** under **Discover** (or paste `https://github.com/TanishkMalik01/ii-music-downloader`) and click **Install**.
3. Turn **Music Downloader & History** **On**.
4. Open **Configure** and click **Install into ii Music**.
5. Restart **ii Music** if it was already open.

> **Important:** Installing the extension never modifies `ii` on its own. Hooks are only applied when you click **Install into ii Music** inside **Configure**, and turning off or uninstalling the extension runs `cleanup` to cleanly reverse them.

## What It Installs & Modifies

- **Extension settings:** `~/.config/illogical-impulse/extensions/music-downloader.json` (kept if you remove the extension)
- **Installer state & backups:** `~/.local/share/ii/music-downloader/`
- **Copied into `~/.config/quickshell/ii`:**
  - `apps/music/MusicDownloads.qml`
  - `apps/music/overlays/MusicDownloadDialog.qml`
  - `apps/music/overlays/MusicDownloadsDialog.qml`
  - `apps/music/pages/DownloadsPage.qml`
  - `apps/music/pages/DownloadsPrefsPane.qml`
  - `apps/music/pages/HistoryPage.qml`
  - `scripts/ytmusic/download_music.py`
  - `scripts/ytmusic/disk_space.py`
  - `scripts/ytmusic/list_downloads.py`
- **Minimal reversible hooks applied to:**
  - `apps/music/qmldir`
  - `apps/music/chrome/MusicPlayerOverflowMenu.qml`
  - `apps/music/chrome/MusicPlayerBar.qml`
  - `apps/music/overlays/MusicMenu.qml`
  - `apps/music/chrome/MusicShell.qml`
  - `apps/music/chrome/MusicRail.qml`
  - `apps/music/chrome/MusicRailCompact.qml`
  - `apps/music/chrome/MusicDock.qml`
  - `apps/music/chrome/MusicDockNav.qml`
  - `apps/music/chrome/MusicTopBarImmersive.qml`
  - `apps/music/pages/LibraryPage.qml`
  - `apps/music/pages/SourceLibraryView.qml`
  - `apps/music/pages/PreferencesPage.qml`
  - `apps/music/MusicStore.qml`
  - `scripts/ytmusic/worker` (`--download` mode with `9>&-` lock fd cleanup)

No changes are made to `modules/common/Config.qml` or other shell-wide config files. If an `ii` update overwrites the hooked files after you have enabled the extension, `Service.qml` runs `--autoload` on shell startup to re-apply them cleanly when the anchors still match.

## CLI Reference

| Command | Purpose |
| --- | --- |
| `python3 scripts/install-music-downloader.py --status-json` | Print installation, compatibility, and tool status as JSON |
| `python3 scripts/install-music-downloader.py --apply` | Copy helper files, back up originals, apply hooks, and run `test_qmldir.py` (rolls back on failure) |
| `python3 scripts/install-music-downloader.py --remove` | Reverse all hooks, remove copied files, and clear the enabled marker |
| `python3 scripts/install-music-downloader.py --autoload` | Re-apply hooks at startup only if already enabled and compatible |

## Testing

```bash
python3 -m unittest tests/test_installer.py
python3 -m py_compile scripts/download_music.py scripts/disk_space.py scripts/list_downloads.py scripts/install-music-downloader.py
```

## Removing Completely

Turn off and remove **Music Downloader** in **Settings → Hyprland → Extensions**, restart **ii Music**, and optionally remove state/settings:

```bash
rm -rf ~/.local/share/ii/music-downloader \
       ~/.config/illogical-impulse/extensions/music-downloader.json
```
