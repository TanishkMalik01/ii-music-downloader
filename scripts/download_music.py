#!/usr/bin/env python3
"""Download single songs, albums, and playlists from YouTube Music for ii Music.

Reads a single JSON job object from stdin and emits JSONL progress events on stdout.
Uses the pinned ii-music uv environment (yt-dlp, mutagen) and system ffmpeg.
Never logs cookies, session headers, or signed stream URLs.
"""

from __future__ import annotations

import json
import os
import re
import signal
import sys
import unicodedata
from pathlib import Path
from typing import Any

from yt_dlp import YoutubeDL
from yt_dlp.utils import DownloadError

import signed_audio

try:
    import mutagen
except ImportError:  # pragma: no cover
    mutagen = None

VIDEO_ID_RE = re.compile(r"^[A-Za-z0-9_-]{11}$")
VALID_MEDIA_TYPES = {"audio", "video"}
VALID_AUDIO_FORMATS = {"mp3", "m4a", "opus", "ogg", "flac", "best"}
VALID_BITRATES = {0, 128, 192, 320}
VALID_ORGANIZATIONS = {"subfolder", "flat"}
AUDIO_EXTS = {".mp3", ".m4a", ".opus", ".ogg", ".flac", ".webm", ".aac", ".mka", ".wav"}
THUMB_EXTS = {".jpg", ".jpeg", ".png", ".webp"}
BAD_FILENAME_RE = re.compile(r'[<>:"/\\|?*\x00-\x1f\x7f]')
WHITESPACE_RE = re.compile(r"\s+")

_cancelled = False


def _on_signal(signum: int, _frame: Any) -> None:
    global _cancelled
    _cancelled = True
    raise KeyboardInterrupt


def emit(event: str, **payload: Any) -> None:
    msg = {"event": event, **payload}
    print(json.dumps(msg, ensure_ascii=False, allow_nan=False), flush=True)


def sanitize_name(raw: str, fallback: str, max_bytes: int = 120) -> str:
    text = unicodedata.normalize("NFC", str(raw or ""))
    text = BAD_FILENAME_RE.sub(" ", text)
    text = WHITESPACE_RE.sub(" ", text).strip(" .")
    if text in ("", ".", ".."):
        text = fallback
    encoded = text.encode("utf-8")
    if len(encoded) > max_bytes:
        text = encoded[:max_bytes].decode("utf-8", errors="ignore").rstrip(" .")
    return text or fallback


def clean_artist(raw: Any) -> str:
    if isinstance(raw, list):
        parts = [
            (a.get("name", "") if isinstance(a, dict) else str(a or "")).strip()
            for a in raw
        ]
        artist = ", ".join(p for p in parts if p)
    else:
        artist = str(raw or "").strip()
    return artist.removesuffix(" - Topic").strip()


def sanitize_error(exc: Exception) -> str:
    return re.sub(r"\S+://\S+", "", str(exc)).strip()[:240]


def classify_error(message: str) -> str:
    lower = message.lower()
    if "confirm your age" in lower or "age-restricted" in lower or "age restricted" in lower or "sign in to confirm" in lower:
        return "age_restricted"
    if any(
        token in lower
        for token in (
            "video is unavailable",
            "video is private",
            "video is not available",
            "private video",
            "has been removed",
            "no longer available",
            "not made this video available",
            "account has been terminated",
            "copyright",
        )
    ):
        return "unavailable"
    if "no space left" in lower or "disk full" in lower or "enospc" in lower:
        return "no_space"
    if any(
        token in lower
        for token in (
            "timed out",
            "timeout",
            "connection",
            "network",
            "name or service not known",
            "temporary failure",
            "urlopen error",
            "http error 5",
        )
    ):
        return "network"
    return "failed"


def expected_extension(prefs: dict[str, Any]) -> str | None:
    if prefs["mediaType"] == "video":
        return ".mp4"
    fmt = prefs["audioFormat"]
    if fmt == "best":
        return None
    return f".{fmt}"


def find_existing_file(target_dir: Path, stem: str, prefs: dict[str, Any]) -> Path | None:
    ext = expected_extension(prefs)
    if ext is not None:
        candidate = target_dir / f"{stem}{ext}"
        if candidate.is_file() and candidate.stat().st_size > 0:
            return candidate
        return None
    for audio_ext in AUDIO_EXTS:
        candidate = target_dir / f"{stem}{audio_ext}"
        if candidate.is_file() and candidate.stat().st_size > 0:
            return candidate
    return None


def cleanup_sidecars(target_dir: Path, stem: str, *, include_parts: bool = False) -> None:
    exts = set(THUMB_EXTS)
    if include_parts:
        exts.update({".part", ".ytdl", ".temp"})
    for child in target_dir.iterdir():
        if not child.is_file():
            continue
        name = child.name
        if include_parts and (
            name.startswith(f"{stem}.") and (name.endswith(".part") or name.endswith(".ytdl") or ".part-Frag" in name)
        ):
            try:
                child.unlink()
            except OSError:
                pass
            continue
        if child.stem == stem and child.suffix.lower() in exts:
            try:
                child.unlink()
            except OSError:
                pass


def build_ydl_options(
    target_dir: Path,
    stem: str,
    prefs: dict[str, Any],
    *,
    allow_cover: bool,
    progress_hook: Any,
) -> dict[str, Any]:
    media_type = prefs["mediaType"]
    audio_format = prefs["audioFormat"]
    audio_bitrate = prefs["audioBitrate"]
    embed_metadata = prefs["embedMetadata"]
    embed_cover = prefs["embedCoverArt"] and allow_cover

    outtmpl = str(target_dir / f"{stem}.%(ext)s")
    postprocessors: list[dict[str, Any]] = []

    if media_type == "video":
        fmt = "bv*[ext=mp4]+ba[ext=m4a]/b[ext=mp4]/bv*+ba/b"
    elif audio_format == "best":
        fmt = "ba[ext=m4a]/ba[ext=opus]/ba[ext=webm]/ba/b"
        if embed_cover:
            postprocessors.append({"key": "FFmpegExtractAudio", "preferredcodec": "best"})
    else:
        fmt = "ba/b"
        pp_codec = "vorbis" if audio_format == "ogg" else audio_format
        if audio_format in ("mp3", "m4a", "opus", "ogg") and audio_bitrate > 0:
            pp_quality = str(audio_bitrate)
        else:
            pp_quality = "0"
        postprocessors.append(
            {
                "key": "FFmpegExtractAudio",
                "preferredcodec": pp_codec,
                "preferredquality": pp_quality,
            }
        )

    if embed_metadata:
        postprocessors.append({"key": "FFmpegMetadata", "add_metadata": True})

    if embed_cover:
        postprocessors.append({"key": "FFmpegThumbnailsConvertor", "format": "jpg"})
        postprocessors.append({"key": "EmbedThumbnail", "already_have_thumbnail": False})

    opts: dict[str, Any] = {
        "ignoreconfig": True,
        "noplaylist": True,
        "quiet": True,
        "no_warnings": True,
        "noprogress": True,
        "restrictfilenames": False,
        "outtmpl": {"default": outtmpl},
        "format": fmt,
        "postprocessors": postprocessors,
        "writethumbnail": embed_cover,
        "js_runtimes": {"node": {}},
        "socket_timeout": 20,
        "retries": 3,
        "fragment_retries": 3,
        "extractor_retries": 2,
        "progress_hooks": [progress_hook],
        "concurrent_fragment_downloads": 1,
    }
    if media_type == "video":
        opts["merge_output_format"] = "mp4"
    return opts


def locate_downloaded_file(target_dir: Path, stem: str, prefs: dict[str, Any], info: dict[str, Any] | None) -> Path | None:
    if isinstance(info, dict):
        requested = info.get("requested_downloads") or []
        for entry in requested:
            fp = entry.get("filepath")
            if fp and Path(fp).is_file() and Path(fp).stat().st_size > 0:
                return Path(fp)
        fp = info.get("filepath") or info.get("_filename")
        if fp and Path(fp).is_file() and Path(fp).stat().st_size > 0:
            return Path(fp)
    return find_existing_file(target_dir, stem, prefs)


def apply_tags(
    file_path: Path,
    track: dict[str, Any],
    *,
    collection_title: str,
    collection_kind: str,
    total_tracks: int,
) -> None:
    if mutagen is None:
        return
    try:
        audio = mutagen.File(str(file_path), easy=True)
        if audio is None:
            return
        if audio.tags is None:
            try:
                audio.add_tags()
            except Exception:
                pass
        title = str(track.get("title") or "").strip()
        artist = clean_artist(track.get("artist") or track.get("artists"))
        album = str(track.get("album") or "").strip()
        if not album and collection_kind == "album" and collection_title:
            album = collection_title
        track_num = int(track.get("trackNumber") or 0)

        def maybe_set(key: str, val: str) -> None:
            if not val:
                return
            try:
                audio[key] = [val]
            except Exception:
                pass

        maybe_set("title", title)
        maybe_set("artist", artist)
        maybe_set("album", album)
        if collection_kind == "album" and track_num > 0:
            tag_val = f"{track_num}/{total_tracks}" if total_tracks > 0 else str(track_num)
            maybe_set("tracknumber", tag_val)
        audio.save()
    except Exception:
        # Never fail an otherwise completed download due to optional tag updates.
        pass


def download_single(
    video_id: str,
    target_dir: Path,
    stem: str,
    prefs: dict[str, Any],
    *,
    index: int,
    total: int,
    title: str,
    signed: bool,
    allow_cover: bool,
) -> Path | None:
    last_percent = -1

    def progress_hook(data: dict[str, Any]) -> None:
        nonlocal last_percent
        if _cancelled:
            raise KeyboardInterrupt
        status = data.get("status")
        if status == "downloading":
            total_bytes = data.get("total_bytes") or data.get("total_bytes_estimate") or 0
            downloaded_bytes = data.get("downloaded_bytes") or 0
            if total_bytes > 0:
                pct = max(0, min(99, int(downloaded_bytes * 100 / total_bytes)))
                if pct >= last_percent + 5 or last_percent < 0:
                    last_percent = pct
                    emit("progress", index=index, total=total, percent=pct, title=title)
        elif status == "finished":
            if last_percent < 100:
                last_percent = 100
                emit("progress", index=index, total=total, percent=100, title=title)

    opts = build_ydl_options(target_dir, stem, prefs, allow_cover=allow_cover, progress_hook=progress_hook)
    url = f"https://www.youtube.com/watch?v={video_id}"

    if signed:
        session = signed_audio.web_session()
        if not session:
            raise RuntimeError("no_web_session")
        with YoutubeDL(opts, auto_init=False) as ydl:
            ydl.add_info_extractor(signed_audio.SignedYoutubeIE())
            for cookie in signed_audio.cookies(session):
                ydl.cookiejar.set_cookie(cookie)
            info = ydl.extract_info(url, download=True)
    else:
        with YoutubeDL(opts) as ydl:
            info = ydl.extract_info(url, download=True)

    return locate_downloaded_file(target_dir, stem, prefs, info)


def normalize_prefs(raw: dict[str, Any]) -> dict[str, Any]:
    default_path = str(Path.home() / "Music" / "ii-music")
    path_raw = str(raw.get("path") or "").strip() or default_path
    media_type = str(raw.get("mediaType") or "audio").strip().lower()
    if media_type not in VALID_MEDIA_TYPES:
        media_type = "audio"
    audio_format = str(raw.get("audioFormat") or "mp3").strip().lower()
    if audio_format not in VALID_AUDIO_FORMATS:
        audio_format = "mp3"
    try:
        audio_bitrate = int(raw.get("audioBitrate", 320))
    except (TypeError, ValueError):
        audio_bitrate = 320
    if audio_bitrate not in VALID_BITRATES:
        audio_bitrate = 320
    organization = str(raw.get("organization") or "subfolder").strip().lower()
    if organization not in VALID_ORGANIZATIONS:
        organization = "subfolder"
    return {
        "path": str(Path(path_raw).expanduser()),
        "mediaType": media_type,
        "audioFormat": audio_format,
        "audioBitrate": audio_bitrate,
        "organization": organization,
        "writeM3u": bool(raw.get("writeM3u", False)),
        "embedMetadata": bool(raw.get("embedMetadata", True)),
        "embedCoverArt": bool(raw.get("embedCoverArt", True)),
    }


def make_track_stem(
    track: dict[str, Any],
    index: int,
    total: int,
    kind: str,
    organization: str,
    used_stems: set[str],
) -> str:
    title = str(track.get("title") or "").strip() or track["videoId"]
    artist = clean_artist(track.get("artist") or track.get("artists"))
    base = f"{artist} - {title}" if artist else title
    stem = sanitize_name(base, track["videoId"], max_bytes=120)
    if kind in ("playlist", "album") and organization == "subfolder" and total > 1:
        pad = max(2, len(str(total)))
        stem = sanitize_name(f"{index + 1:0{pad}d} - {base}", track["videoId"], max_bytes=130)
    if stem.lower() in used_stems:
        stem = sanitize_name(f"{stem} ({track['videoId']})", track["videoId"], max_bytes=140)
    used_stems.add(stem.lower())
    return stem


def write_m3u(target_dir: Path, collection_title: str, entries: list[tuple[Path, dict[str, Any]]]) -> str:
    if not entries:
        return ""
    m3u_name = sanitize_name(collection_title, "playlist", max_bytes=110) + ".m3u"
    m3u_path = target_dir / m3u_name
    lines = ["#EXTM3U"]
    for file_path, track in entries:
        try:
            rel = file_path.relative_to(target_dir).as_posix()
        except ValueError:
            rel = file_path.name
        duration = int(track.get("duration") or -1)
        if duration <= 0:
            duration = -1
        artist = clean_artist(track.get("artist") or track.get("artists"))
        title = str(track.get("title") or file_path.stem).strip()
        label = f"{artist} - {title}" if artist else title
        lines.append(f"#EXTINF:{duration},{label}")
        lines.append(rel)
    m3u_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return str(m3u_path)


def run_job(job: dict[str, Any]) -> int:
    kind = str(job.get("kind") or "song").strip().lower()
    if kind not in ("song", "album", "playlist"):
        emit("error", reason="invalid_kind")
        return 2

    raw_tracks = job.get("tracks")
    if not isinstance(raw_tracks, list) or not raw_tracks:
        emit("error", reason="no_tracks")
        return 2

    tracks: list[dict[str, Any]] = []
    for item in raw_tracks:
        if not isinstance(item, dict):
            continue
        vid = str(item.get("videoId") or "").strip()
        if not VIDEO_ID_RE.match(vid):
            continue
        tracks.append({**item, "videoId": vid})

    if not tracks:
        emit("error", reason="no_valid_tracks")
        return 2

    prefs = normalize_prefs(job.get("prefs") if isinstance(job.get("prefs"), dict) else {})
    collection_title = str(job.get("title") or "").strip()
    base_dir = Path(prefs["path"])
    if kind in ("playlist", "album") and prefs["organization"] == "subfolder":
        folder_name = sanitize_name(collection_title, kind, max_bytes=110)
        target_dir = base_dir / folder_name
    else:
        target_dir = base_dir

    try:
        target_dir.mkdir(parents=True, exist_ok=True)
    except OSError as exc:
        emit("error", reason="mkdir_failed", detail=sanitize_error(exc))
        return 1

    total = len(tracks)
    downloaded = 0
    skipped = 0
    failed = 0
    total_bytes = 0
    last_file = ""
    m3u_entries: list[tuple[Path, dict[str, Any]]] = []
    used_stems: set[str] = set()
    min_free_bytes = 10 * 1024 * 1024

    emit("start", total=total, targetDir=str(target_dir), kind=kind, title=collection_title)

    for idx, track in enumerate(tracks):
        vid = track["videoId"]
        title = str(track.get("title") or vid).strip()
        stem = make_track_stem(track, idx, total, kind, prefs["organization"], used_stems)
        emit("trackStart", index=idx, total=total, title=title, videoId=vid)

        existing = find_existing_file(target_dir, stem, prefs)
        if existing is not None:
            skipped += 1
            last_file = str(existing)
            m3u_entries.append((existing, track))
            emit("trackDone", index=idx, total=total, title=title, path=str(existing), bytes=existing.stat().st_size, skipped=True)
            continue

        try:
            st = os.statvfs(target_dir)
            if st.f_bavail * st.f_frsize < min_free_bytes:
                failed += total - idx
                emit("trackError", index=idx, total=total, title=title, videoId=vid, reason="no_space", detail="Not enough free disk space")
                break
        except OSError:
            pass

        file_path: Path | None = None
        err_reason = "failed"
        err_detail = ""
        signed_tried = False

        try:
            try:
                file_path = download_single(
                    vid, target_dir, stem, prefs, index=idx, total=total, title=title, signed=False, allow_cover=True
                )
            except (DownloadError, Exception) as first_exc:
                if _cancelled or isinstance(first_exc, KeyboardInterrupt):
                    raise
                err_detail = sanitize_error(first_exc)
                err_reason = classify_error(err_detail)
                if err_reason == "age_restricted":
                    signed_tried = True
                    try:
                        file_path = download_single(
                            vid, target_dir, stem, prefs, index=idx, total=total, title=title, signed=True, allow_cover=True
                        )
                    except (DownloadError, RuntimeError, Exception) as signed_exc:
                        if _cancelled or isinstance(signed_exc, KeyboardInterrupt):
                            raise
                        if str(signed_exc) != "no_web_session":
                            err_detail = sanitize_error(signed_exc)
                            err_reason = classify_error(err_detail)
                elif prefs["embedCoverArt"] and ("thumbnail" in err_detail.lower() or "embedthumbnail" in err_detail.lower() or "mutagen" in err_detail.lower()):
                    # Retry once without thumbnail embedding if YouTube's artwork broke postprocessing.
                    cleanup_sidecars(target_dir, stem, include_parts=False)
                    file_path = download_single(
                        vid, target_dir, stem, prefs, index=idx, total=total, title=title, signed=signed_tried, allow_cover=False
                    )
        except KeyboardInterrupt:
            cleanup_sidecars(target_dir, stem, include_parts=True)
            emit(
                "cancelled",
                downloaded=downloaded,
                skipped=skipped,
                failed=failed,
                total=total,
                targetDir=str(target_dir),
                lastFile=last_file,
            )
            return 130
        except Exception as retry_exc:
            err_detail = sanitize_error(retry_exc)
            err_reason = classify_error(err_detail)

        cleanup_sidecars(target_dir, stem, include_parts=False)

        if file_path is None:
            file_path = find_existing_file(target_dir, stem, prefs)

        if file_path is not None and file_path.is_file() and file_path.stat().st_size > 0:
            if prefs["embedMetadata"]:
                apply_tags(
                    file_path,
                    track,
                    collection_title=collection_title,
                    collection_kind=kind,
                    total_tracks=total,
                )
            file_bytes = file_path.stat().st_size
            total_bytes += file_bytes
            downloaded += 1
            last_file = str(file_path)
            m3u_entries.append((file_path, track))
            emit("trackDone", index=idx, total=total, title=title, path=str(file_path), bytes=file_bytes, skipped=False)
        else:
            cleanup_sidecars(target_dir, stem, include_parts=True)
            if err_reason == "no_space":
                failed += total - idx
                emit("trackError", index=idx, total=total, title=title, videoId=vid, reason=err_reason, detail=err_detail)
                break
            failed += 1
            emit("trackError", index=idx, total=total, title=title, videoId=vid, reason=err_reason, detail=err_detail)

    m3u_path = ""
    if kind in ("playlist", "album") and prefs["writeM3u"] and m3u_entries:
        try:
            m3u_path = write_m3u(target_dir, collection_title or kind, m3u_entries)
        except OSError:
            m3u_path = ""

    emit(
        "done",
        downloaded=downloaded,
        skipped=skipped,
        failed=failed,
        total=total,
        totalBytes=total_bytes,
        targetDir=str(target_dir),
        m3uPath=m3u_path,
        lastFile=last_file,
    )
    return 0 if (downloaded > 0 or skipped > 0) else 1


def main() -> int:
    signal.signal(signal.SIGINT, _on_signal)
    signal.signal(signal.SIGTERM, _on_signal)
    raw = sys.stdin.readline()
    if not raw.strip():
        emit("error", reason="empty_job")
        return 2
    try:
        job = json.loads(raw)
    except ValueError:
        emit("error", reason="invalid_json")
        return 2
    if not isinstance(job, dict):
        emit("error", reason="invalid_job")
        return 2
    return run_job(job)


if __name__ == "__main__":
    sys.exit(main())
