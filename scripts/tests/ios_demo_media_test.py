# Tests for iOS demo media helpers: scene selection, PNG dimensions,
# manifest building from screenshots and video, and video conversion.
import json
import struct
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import ios_demo_media


def write_png(path, width=1179, height=2556):
    header = (
        b"\x89PNG\r\n\x1a\n"
        + struct.pack(">I", 13)
        + b"IHDR"
        + struct.pack(">II", width, height)
        + b"\x08\x02\x00\x00\x00"
        + b"\x00\x00\x00\x00"
    )
    path.write_bytes(header + b"\x00" * 64)


def load_tour():
    root = Path(__file__).resolve().parents[2]
    with open(root / "fixtures" / "demo" / "demo_tour.json", encoding="utf-8") as handle:
        return json.load(handle)


class IosDemoMediaTest(unittest.TestCase):
    def test_ios_scenes_returns_only_ios_scenes(self):
        tour = load_tour()
        scenes = ios_demo_media.ios_scenes(tour)
        self.assertTrue(scenes)
        for scene in scenes:
            self.assertIn("ios", scene["platforms"])

    def test_ios_scenes_raises_when_no_ios_scenes(self):
        with self.assertRaises(ValueError):
            ios_demo_media.ios_scenes({"scenes": [{"id": "x", "platforms": ["web"]}]})

    def test_screenshot_name(self):
        self.assertEqual(
            ios_demo_media.screenshot_name("loading", "loading", "dark"),
            "ios-loading-loading-dark.png",
        )

    def test_png_dimensions_reads_ihdr(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "shot.png"
            write_png(path)
            self.assertEqual(ios_demo_media.png_dimensions(path), (1179, 2556))

    def test_png_dimensions_rejects_invalid_png(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "bad.png"
            path.write_bytes(b"not a png at all, just some bytes")
            with self.assertRaises(ValueError):
                ios_demo_media.png_dimensions(path)

    def _create_complete_media(self, media_dir, tour):
        for scene in ios_demo_media.ios_scenes(tour):
            for checkpoint in scene["checkpoints"]:
                for theme in ("light", "dark"):
                    write_png(
                        media_dir
                        / ios_demo_media.screenshot_name(scene["id"], checkpoint["id"], theme)
                    )
        (media_dir / "ios-demo-tour.mp4").write_bytes(b"fake video bytes")

    def test_complete_set_produces_valid_manifest(self):
        tour = load_tour()
        with tempfile.TemporaryDirectory() as tmp:
            media_dir = Path(tmp)
            self._create_complete_media(media_dir, tour)
            with mock.patch.object(
                ios_demo_media, "probe_video", return_value=(1179, 2556, 32.0)
            ):
                manifest = ios_demo_media.build_manifest(
                    tour, media_dir, "a" * 40, "b" * 40
                )
            expected_count = sum(
                len(scene["checkpoints"]) for scene in ios_demo_media.ios_scenes(tour)
            )
            self.assertEqual(manifest["manifest_version"], 1)
            self.assertEqual(manifest["tour_version"], tour["tour_version"])
            self.assertEqual(len(manifest["screenshots"]), expected_count)
            self.assertEqual(len(manifest["videos"]), 1)
            self.assertEqual(manifest["videos"][0]["filename"], "ios-demo-tour.mp4")
            ios_scene_ids = {scene["id"] for scene in ios_demo_media.ios_scenes(tour)}
            for entry in manifest["screenshots"]:
                self.assertEqual(entry["platform"], "ios")
                self.assertIn(entry["scene_id"], ios_scene_ids)
                self.assertEqual(entry["light"]["theme"], "light")
                self.assertEqual(entry["dark"]["theme"], "dark")
                self.assertEqual(entry["light"]["width"], 1179)
                self.assertEqual(entry["dark"]["height"], 2556)
            manifest_path = media_dir / "manifest.json"
            self.assertTrue(manifest_path.is_file())
            content = manifest_path.read_text(encoding="utf-8")
            self.assertTrue(content.endswith("\n"))
            self.assertEqual(json.loads(content), manifest)

    def test_missing_screenshot_fails_without_writing_manifest(self):
        tour = load_tour()
        with tempfile.TemporaryDirectory() as tmp:
            media_dir = Path(tmp)
            self._create_complete_media(media_dir, tour)
            first = ios_demo_media.ios_scenes(tour)[0]
            missing = media_dir / ios_demo_media.screenshot_name(
                first["id"], first["checkpoints"][0]["id"], "light"
            )
            missing.unlink()
            with mock.patch.object(
                ios_demo_media, "probe_video", return_value=(1179, 2556, 32.0)
            ):
                with self.assertRaises(FileNotFoundError):
                    ios_demo_media.build_manifest(tour, media_dir, "a" * 40, "b" * 40)
            self.assertFalse((media_dir / "manifest.json").exists())

    def test_invalid_png_fails_without_writing_manifest(self):
        tour = load_tour()
        with tempfile.TemporaryDirectory() as tmp:
            media_dir = Path(tmp)
            self._create_complete_media(media_dir, tour)
            first = ios_demo_media.ios_scenes(tour)[0]
            bad = media_dir / ios_demo_media.screenshot_name(
                first["id"], first["checkpoints"][0]["id"], "dark"
            )
            bad.write_bytes(b"invalid png content")
            with mock.patch.object(
                ios_demo_media, "probe_video", return_value=(1179, 2556, 32.0)
            ):
                with self.assertRaises(ValueError):
                    ios_demo_media.build_manifest(tour, media_dir, "a" * 40, "b" * 40)
            self.assertFalse((media_dir / "manifest.json").exists())

    def test_convert_video_builds_ffmpeg_command_from_recording(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp) / "recording.mov"
            destination = Path(tmp) / "ios-demo-tour.mp4"
            source.write_bytes(b"recording")
            with mock.patch.object(
                ios_demo_media,
                "probe_video",
                side_effect=[(1179, 2556, 64.0), (1179, 2556, 32.0)],
            ) as probe, mock.patch("subprocess.run") as run:
                run.return_value = mock.Mock(returncode=0, stderr="")
                ios_demo_media.convert_video(source, destination)
            self.assertEqual(probe.call_count, 2)
            self.assertEqual(probe.call_args_list[0].args[0], source)
            self.assertEqual(probe.call_args_list[1].args[0], destination)
            command = run.call_args.args[0]
            self.assertEqual(command[0], "ffmpeg")
            self.assertIn("-i", command)
            self.assertEqual(command[command.index("-i") + 1], str(source))
            self.assertEqual(command[-1], str(destination))
            self.assertIn("-t", command)
            self.assertEqual(command[command.index("-t") + 1], "32")
            self.assertIn("libx264", command)
            filter_spec = command[command.index("-vf") + 1]
            self.assertIn("setpts=0.50000000*(PTS-STARTPTS)", filter_spec)
            self.assertIn("fps=30", filter_spec)
            self.assertIn("scale=trunc(iw/2)*2:trunc(ih/2)*2", filter_spec)
            self.assertIn("tpad=stop_mode=clone:stop_duration=2", filter_spec)


if __name__ == "__main__":
    unittest.main()
