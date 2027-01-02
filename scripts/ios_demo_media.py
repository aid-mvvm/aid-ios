import hashlib
import importlib.util
import json
import os
import struct
import subprocess
from pathlib import Path

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
VIDEO_FILENAME = "ios-demo-tour.mp4"
VIDEO_CAPTION = "Demo tour on iOS."
TARGET_DURATION_SECONDS = 32.0


def ios_scenes(tour: dict) -> list:
    scenes = tour.get("scenes") if isinstance(tour, dict) else None
    if not isinstance(scenes, list):
        raise ValueError("tour scenes must be a non-empty list")
    result = []
    for scene in scenes:
        if isinstance(scene, dict) and "ios" in scene.get("platforms", []):
            result.append(scene)
    if not result:
        raise ValueError("tour has no iOS scenes")
    return result


def screenshot_name(scene_id: str, checkpoint_id: str, theme: str) -> str:
    return f"ios-{scene_id}-{checkpoint_id}-{theme}.png"


def png_dimensions(path: Path) -> tuple:
    try:
        with open(path, "rb") as handle:
            header = handle.read(24)
    except OSError as exc:
        raise ValueError(f"cannot read PNG file {path}: {exc}") from exc
    if len(header) < 24:
        raise ValueError(f"invalid PNG file: {path}")
    if header[:8] != PNG_SIGNATURE:
        raise ValueError(f"invalid PNG signature: {path}")
    chunk_length, chunk_type = struct.unpack(">I4s", header[8:16])
    if chunk_length != 13 or chunk_type != b"IHDR":
        raise ValueError(f"invalid PNG IHDR chunk: {path}")
    width, height = struct.unpack(">II", header[16:24])
    if width <= 0 or height <= 0:
        raise ValueError(f"invalid PNG dimensions: {path}")
    return (width, height)


def probe_video(path: Path) -> tuple:
    command = [
        "ffprobe",
        "-v",
        "error",
        "-select_streams",
        "v:0",
        "-show_entries",
        "stream=width,height:format=duration",
        "-of",
        "json",
        str(path),
    ]
    try:
        result = subprocess.run(command, capture_output=True, text=True, check=False)
    except OSError as exc:
        raise RuntimeError(f"cannot run ffprobe for {path}: {exc}") from exc
    if result.returncode != 0:
        raise RuntimeError(f"ffprobe failed for {path}: {result.stderr.strip()}")
    try:
        data = json.loads(result.stdout)
        stream = data["streams"][0]
        width = int(stream["width"])
        height = int(stream["height"])
        duration = float(data["format"]["duration"])
    except (KeyError, IndexError, TypeError, ValueError, json.JSONDecodeError) as exc:
        raise RuntimeError(f"invalid ffprobe output for {path}: {exc}") from exc
    if width <= 0 or height <= 0 or duration < 0:
        raise RuntimeError(f"invalid ffprobe result for {path}")
    return (width, height, duration)


def convert_video(source: Path, destination: Path) -> None:
    _, _, duration = probe_video(source)
    if duration <= 0:
        raise RuntimeError(f"source video duration must be positive: {source}")
    factor = TARGET_DURATION_SECONDS / duration
    filter_spec = (
        f"setpts={factor:.8f}*(PTS-STARTPTS),fps=30,"
        "scale=trunc(iw/2)*2:trunc(ih/2)*2,"
        "tpad=stop_mode=clone:stop_duration=2"
    )
    command = [
        "ffmpeg",
        "-y",
        "-v",
        "error",
        "-i",
        str(source),
        "-vf",
        filter_spec,
        "-an",
        "-c:v",
        "libx264",
        "-preset",
        "medium",
        "-crf",
        "20",
        "-pix_fmt",
        "yuv420p",
        "-movflags",
        "+faststart",
        "-t",
        "32",
        str(destination),
    ]
    try:
        result = subprocess.run(command, capture_output=True, text=True, check=False)
    except OSError as exc:
        raise RuntimeError(f"cannot run ffmpeg for {source}: {exc}") from exc
    if result.returncode != 0:
        raise RuntimeError(f"ffmpeg failed for {source}: {result.stderr.strip()}")
    _, _, converted_duration = probe_video(destination)
    if converted_duration < 20 or converted_duration > 40:
        raise RuntimeError(
            f"converted video duration {converted_duration} is outside 20 to 40 seconds: {destination}"
        )


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _load_validator():
    validator_path = Path(__file__).resolve().parent / "validate_demo_media.py"
    spec = importlib.util.spec_from_file_location("validate_demo_media", validator_path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot load validator: {validator_path}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def build_manifest(tour: dict, media_dir: Path, framework_commit: str, capturing_commit: str) -> dict:
    media_dir = Path(media_dir)
    screenshots = []
    for scene in ios_scenes(tour):
        scene_id = scene["id"]
        for checkpoint in scene["checkpoints"]:
            checkpoint_id = checkpoint["id"]
            entry = {"platform": "ios", "scene_id": scene_id, "checkpoint_id": checkpoint_id}
            for theme in ("light", "dark"):
                filename = screenshot_name(scene_id, checkpoint_id, theme)
                path = media_dir / filename
                if not path.is_file():
                    raise FileNotFoundError(f"missing screenshot: {path}")
                width, height = png_dimensions(path)
                entry[theme] = {
                    "theme": theme,
                    "filename": filename,
                    "alt_text": checkpoint["caption"],
                    "width": width,
                    "height": height,
                    "sha256": _sha256(path),
                }
            screenshots.append(entry)

    video_path = media_dir / VIDEO_FILENAME
    if not video_path.is_file():
        raise FileNotFoundError(f"missing video: {video_path}")
    video_width, video_height, video_duration = probe_video(video_path)
    videos = [
        {
            "platform": "ios",
            "theme": "light",
            "filename": VIDEO_FILENAME,
            "caption": VIDEO_CAPTION,
            "width": video_width,
            "height": video_height,
            "duration_seconds": video_duration,
            "sha256": _sha256(video_path),
        }
    ]

    manifest = {
        "manifest_version": 1,
        "tour_version": tour["tour_version"],
        "framework_commit": framework_commit,
        "capturing_repository_commit": capturing_commit,
        "screenshots": screenshots,
        "videos": videos,
    }

    validator = _load_validator()
    validator.validate(manifest, tour, media_dir=media_dir)

    manifest_path = media_dir / "manifest.json"
    temporary_path = media_dir / ".manifest.json.tmp"
    with open(temporary_path, "w", encoding="utf-8") as handle:
        handle.write(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(temporary_path, manifest_path)
    return manifest
