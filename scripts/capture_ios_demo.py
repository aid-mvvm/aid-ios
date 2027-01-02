#!/usr/bin/env python3
from __future__ import annotations

import argparse
import json
import os
import platform
import plistlib
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import Any, Optional

sys.path.insert(0, str(Path(__file__).resolve().parent))

import ios_demo_media

PINNED_COMMIT = "207c33a69f76c899d7dfdc498fba3ef1373d9de8"
FRAMEWORK_URL = "https://github.com/aid-mvvm/aid-mvvm.git"
REQUIRED_TOOLS = ["git", "cargo", "rustup", "xcrun", "xcodebuild", "ffmpeg", "ffprobe"]
UI_TEST_TIMEOUT_SECONDS = 900
VIDEO_START_TIMEOUT_SECONDS = 15
VIDEO_STOP_TIMEOUT_SECONDS = 30


class CaptureError(RuntimeError):
    pass


def _is_relative_to(path: Path, parent: Path) -> bool:
    try:
        return path.is_relative_to(parent)
    except AttributeError:
        try:
            return os.path.commonpath([str(path), str(parent)]) == str(parent)
        except ValueError:
            return False


def _run_checked(command: list[str], cwd: Optional[Path] = None, env: Optional[dict[str, str]] = None, log_path: Optional[Path] = None) -> subprocess.CompletedProcess[str]:
    try:
        result = subprocess.run(
            command,
            cwd=str(cwd) if cwd is not None else None,
            env=env,
            check=True,
            capture_output=True,
            text=True,
        )
    except FileNotFoundError as exc:
        raise CaptureError(f"required command not found: {command[0]}") from exc
    except subprocess.CalledProcessError as exc:
        if log_path is not None:
            try:
                log_path.parent.mkdir(parents=True, exist_ok=True)
                log_path.write_text(f"{exc.stdout or ''}{exc.stderr or ''}", encoding="utf-8")
            except OSError:
                pass
        details = [part.strip() for part in (exc.stdout or "", exc.stderr or "") if part.strip()]
        message = f"command failed: {' '.join(command)}"
        if details:
            message = f"{message}: {'\n'.join(details)}"
        raise CaptureError(message) from exc
    if log_path is not None:
        try:
            log_path.parent.mkdir(parents=True, exist_ok=True)
            log_path.write_text(f"{result.stdout or ''}{result.stderr or ''}", encoding="utf-8")
        except OSError:
            pass
    return result


def _git_head(path: Path) -> str:
    result = _run_checked(["git", "-C", str(path), "rev-parse", "HEAD"])
    return result.stdout.strip()


def _resolve_framework(repo_root: Path, explicit_dir: Optional[str]) -> tuple[Path, bool]:
    env_dir = os.environ.get("AID_MVVM_DIR")
    if explicit_dir:
        return Path(explicit_dir).expanduser().resolve(), False
    if env_dir:
        return Path(env_dir).expanduser().resolve(), False
    default_dir = (repo_root / ".generated" / "aid-mvvm").resolve()
    if default_dir.exists():
        return default_dir, False
    default_dir.parent.mkdir(parents=True, exist_ok=True)
    _run_checked(["git", "clone", FRAMEWORK_URL, str(default_dir)], cwd=repo_root)
    _run_checked(["git", "-C", str(default_dir), "checkout", PINNED_COMMIT])
    return default_dir, True


def _verify_framework(repo_root: Path, framework_dir: Path, cloned: bool) -> str:
    if not framework_dir.is_dir():
        raise CaptureError(f"framework directory not found: {framework_dir}")
    head = _git_head(framework_dir)
    if head != PINNED_COMMIT:
        raise CaptureError(
            f"framework commit {head} does not match pinned commit {PINNED_COMMIT}"
        )
    pairs = [
        (
            repo_root / "fixtures" / "demo" / "demo_tour.json",
            framework_dir / "samples" / "sample-client-core" / "fixtures" / "demo" / "demo_tour.json",
        ),
        (
            repo_root / "scripts" / "validate_demo_media.py",
            framework_dir / "samples" / "sample-client-core" / "scripts" / "validate_demo_media.py",
        ),
    ]
    for local_path, framework_path in pairs:
        if not local_path.is_file():
            raise CaptureError(f"required file not found: {local_path}")
        if not framework_path.is_file():
            raise CaptureError(f"required framework file not found: {framework_path}")
        if local_path.read_bytes() != framework_path.read_bytes():
            raise CaptureError(f"file differs from framework copy: {local_path}")
    return head


def _prepare_output_dir(output_dir: Path, repo_root: Path) -> None:
    home = Path.home().resolve()
    if (
        output_dir == repo_root
        or output_dir == home
        or output_dir == Path(output_dir.anchor)
        or _is_relative_to(repo_root, output_dir)
        or _is_relative_to(home, output_dir)
    ):
        raise CaptureError(f"refusing to use unsafe output directory: {output_dir}")
    if output_dir.exists() and not output_dir.is_dir():
        raise CaptureError(f"output path exists and is not a directory: {output_dir}")
    marker = output_dir / ".aid-demo-capture"
    if output_dir.is_dir() and any(output_dir.iterdir()):
        if not marker.is_file():
            raise CaptureError(
                f"output directory is not empty and has no .aid-demo-capture marker: {output_dir}"
            )
        shutil.rmtree(output_dir)
    output_dir.mkdir(parents=True, exist_ok=True)
    marker.write_text("", encoding="utf-8")


def _expected_screenshots(tour: dict[str, Any], theme: str) -> list[str]:
    result: list[str] = []
    for scene in ios_demo_media.ios_scenes(tour):
        for checkpoint in scene["checkpoints"]:
            result.append(ios_demo_media.screenshot_name(scene["id"], checkpoint["id"], theme))
    return result


def _parse_version(value: str) -> tuple[int, ...]:
    parts: list[int] = []
    for piece in str(value).split("."):
        try:
            parts.append(int(piece))
        except ValueError:
            break
    return tuple(parts)


def _choose_runtime(data: dict[str, Any]) -> dict[str, Any]:
    candidates: list[dict[str, Any]] = []
    for runtime in data.get("runtimes", []):
        if not isinstance(runtime, dict):
            continue
        if not runtime.get("isAvailable"):
            continue
        name = str(runtime.get("name", ""))
        if not name.startswith("iOS"):
            continue
        version = _parse_version(str(runtime.get("version", "")))
        if not version or version[0] != 26:
            continue
        candidates.append(runtime)
    if not candidates:
        raise CaptureError("no available iOS 26 runtime found")
    candidates.sort(key=lambda item: _parse_version(str(item.get("version", ""))), reverse=True)
    return candidates[0]


def _choose_devicetype(data: dict[str, Any]) -> dict[str, Any]:
    for devicetype in data.get("devicetypes", []):
        if isinstance(devicetype, dict) and devicetype.get("name") == "iPhone 17":
            return devicetype
    raise CaptureError('no device type named "iPhone 17" found')


def _apply_status_bar(udid: str) -> None:
    _run_checked(
        [
            "xcrun",
            "simctl",
            "status_bar",
            udid,
            "override",
            "--time",
            "9:41",
            "--dataNetwork",
            "wifi",
            "--wifiMode",
            "active",
            "--wifiBars",
            "3",
            "--cellularMode",
            "active",
            "--cellularBars",
            "4",
            "--batteryState",
            "charged",
            "--batteryLevel",
            "100",
        ]
    )


def _stop_process(process: Optional[subprocess.Popen[Any]], timeout: float = 5.0) -> None:
    if process is None or process.poll() is not None:
        return
    try:
        process.send_signal(signal.SIGINT)
    except OSError:
        pass
    try:
        process.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        try:
            process.terminate()
        except OSError:
            pass
        try:
            process.wait(timeout=5.0)
        except subprocess.TimeoutExpired:
            try:
                process.kill()
            except OSError:
                pass


def _remove_stale_xcresult(diagnostics_dir: Path, mode: str) -> None:
    path = diagnostics_dir / f"{mode}.xcresult"
    if path.is_dir():
        shutil.rmtree(path)
    elif path.exists():
        path.unlink()


def _capture_screenshot(simulator_udid: str, destination_path: Path, log_path: Path) -> None:
    timeouts = (10.0, 15.0, 20.0)
    last_error: Optional[Exception] = None

    def _log(message: str) -> None:
        line = f"{time.strftime('%Y-%m-%dT%H:%M:%S')} {message}"
        try:
            print(line, file=sys.stderr, flush=True)
        except Exception:
            pass
        try:
            log_path.parent.mkdir(parents=True, exist_ok=True)
            with open(log_path, "a", encoding="utf-8") as handle:
                handle.write(line + "\n")
                handle.flush()
        except OSError:
            pass

    def _read_temp_output(handle: Any) -> str:
        try:
            handle.flush()
            handle.seek(0)
            return handle.read().decode("utf-8", errors="ignore")
        except OSError:
            return ""

    try:
        log_path.parent.mkdir(parents=True, exist_ok=True)
    except OSError:
        pass

    for attempt, timeout in enumerate(timeouts, start=1):
        started_at = time.monotonic()
        try:
            destination_path.unlink(missing_ok=True)
        except OSError as exc:
            last_error = exc
            _log(
                f"screenshot attempt {attempt}/{len(timeouts)} failed: "
                f"filename={destination_path.name} elapsed={time.monotonic() - started_at:.2f}s "
                f"error={exc}"
            )
            if attempt < len(timeouts):
                time.sleep(1)
            continue
        temp_path: Optional[Path] = None
        temp_handle: Any = None
        try:
            temp_handle = tempfile.NamedTemporaryFile(
                mode="wb",
                dir=str(log_path.parent),
                prefix=".screenshot-",
                suffix=".log",
                delete=False,
            )
            temp_path = Path(temp_handle.name)
            try:
                result = subprocess.run(
                    [
                        "xcrun",
                        "simctl",
                        "io",
                        simulator_udid,
                        "screenshot",
                        "--type=png",
                        str(destination_path),
                    ],
                    stdin=subprocess.DEVNULL,
                    stdout=temp_handle,
                    stderr=subprocess.STDOUT,
                    timeout=timeout,
                    check=False,
                )
            except subprocess.TimeoutExpired:
                elapsed = time.monotonic() - started_at
                output = _read_temp_output(temp_handle)
                last_error = CaptureError(
                    f"xcrun simctl io screenshot timed out after {timeout} seconds: {destination_path}"
                )
                _log(
                    f"screenshot attempt {attempt}/{len(timeouts)} failed: "
                    f"filename={destination_path.name} elapsed={elapsed:.2f}s timeout={timeout}s "
                    f"error=timeout output={output.strip()!r}"
                )
            except OSError as exc:
                elapsed = time.monotonic() - started_at
                output = _read_temp_output(temp_handle)
                last_error = exc
                _log(
                    f"screenshot attempt {attempt}/{len(timeouts)} failed: "
                    f"filename={destination_path.name} elapsed={elapsed:.2f}s "
                    f"error={exc} output={output.strip()!r}"
                )
            else:
                elapsed = time.monotonic() - started_at
                if result.returncode != 0:
                    output = _read_temp_output(temp_handle)
                    last_error = CaptureError(
                        f"xcrun simctl io screenshot exited with code {result.returncode}: {destination_path}"
                    )
                    _log(
                        f"screenshot attempt {attempt}/{len(timeouts)} failed: "
                        f"filename={destination_path.name} elapsed={elapsed:.2f}s "
                        f"returncode={result.returncode} output={output.strip()!r}"
                    )
                elif not destination_path.is_file():
                    last_error = CaptureError(
                        f"missing screenshot file after successful command: {destination_path}"
                    )
                    _log(
                        f"screenshot attempt {attempt}/{len(timeouts)} failed: "
                        f"filename={destination_path.name} elapsed={elapsed:.2f}s "
                        f"error=missing screenshot file"
                    )
                else:
                    try:
                        ios_demo_media.png_dimensions(destination_path)
                    except Exception as exc:
                        last_error = CaptureError(
                            f"invalid PNG screenshot: {destination_path}: {exc}"
                        )
                        _log(
                            f"screenshot attempt {attempt}/{len(timeouts)} failed: "
                            f"filename={destination_path.name} elapsed={elapsed:.2f}s "
                            f"error={exc}"
                        )
                    else:
                        _log(
                            f"screenshot attempt {attempt}/{len(timeouts)} succeeded: "
                            f"filename={destination_path.name} elapsed={elapsed:.2f}s"
                        )
                        return
        except OSError as exc:
            last_error = exc
            _log(
                f"screenshot attempt {attempt}/{len(timeouts)} failed: "
                f"filename={destination_path.name} elapsed={time.monotonic() - started_at:.2f}s "
                f"error={exc}"
            )
        finally:
            if temp_handle is not None:
                try:
                    temp_handle.close()
                except OSError:
                    pass
            if temp_path is not None:
                try:
                    temp_path.unlink(missing_ok=True)
                except OSError:
                    pass
        if attempt < len(timeouts):
            time.sleep(1)

    try:
        destination_path.unlink(missing_ok=True)
    except OSError:
        pass
    if last_error is None:
        last_error = CaptureError(f"failed to capture screenshot: {destination_path}")
    raise CaptureError(
        f"failed to capture screenshot {destination_path.name} after {len(timeouts)} attempts: {last_error}"
    ) from last_error


def _run_capture(args: argparse.Namespace) -> int:
    repo_root = Path(__file__).resolve().parent.parent
    output_dir = Path(args.output_dir).expanduser().resolve() if args.output_dir else (repo_root / "demo-capture").resolve()
    diagnostics_dir = (
        Path(args.diagnostics_dir).expanduser().resolve()
        if args.diagnostics_dir
        else (repo_root / ".generated" / "ios-capture-diagnostics").resolve()
    )

    if sys.platform != "darwin":
        raise CaptureError("this script requires macOS")

    missing = [tool for tool in REQUIRED_TOOLS if shutil.which(tool) is None]
    if missing:
        message = f"missing required tool(s): {', '.join(missing)}"
        if "ffmpeg" in missing or "ffprobe" in missing:
            message = f"{message} (ffmpeg can be installed with brew install ffmpeg)"
        raise CaptureError(message)

    framework_dir, cloned = _resolve_framework(repo_root, args.aid_mvvm_dir)
    framework_commit = _verify_framework(repo_root, framework_dir, cloned)
    capturing_commit = _git_head(repo_root)

    _prepare_output_dir(output_dir, repo_root)

    generated_dir = repo_root / ".generated"
    generated_dir.mkdir(parents=True, exist_ok=True)
    work_dir = Path(tempfile.mkdtemp(prefix="ios-capture-", dir=str(generated_dir)))

    sample_bindings_dir = repo_root / ".generated" / "sample-bindings"
    marker_path = sample_bindings_dir / "use-ios-simulator"
    simulator_udid: Optional[str] = None
    recording_process: Optional[subprocess.Popen[Any]] = None
    recording_log_handle: Any = None
    openurl_processes: list[dict[str, Any]] = []

    def _cleanup() -> None:
        nonlocal recording_process, recording_log_handle
        if recording_process is not None and recording_process.poll() is None:
            _stop_process(recording_process, timeout=5.0)
        recording_process = None
        if recording_log_handle is not None:
            try:
                recording_log_handle.close()
            except Exception:
                pass
            recording_log_handle = None
        for entry in openurl_processes:
            child = entry.get("process")
            if child is not None and child.poll() is None:
                try:
                    child.terminate()
                except OSError:
                    pass
        if simulator_udid:
            for command in (
                ["xcrun", "simctl", "shutdown", simulator_udid],
                ["xcrun", "simctl", "delete", simulator_udid],
            ):
                try:
                    subprocess.run(command, capture_output=True, check=False)
                except OSError:
                    pass
        try:
            marker_path.unlink(missing_ok=True)
        except OSError:
            pass
        if work_dir.is_dir() and _is_relative_to(work_dir, generated_dir) and work_dir != generated_dir:
            shutil.rmtree(work_dir, ignore_errors=True)

    try:
        if marker_path.exists():
            marker_path.unlink()

        _run_checked(
            [
                "bash",
                str(repo_root / "scripts" / "generate-sample-bindings.sh"),
                "--aid-mvvm-dir",
                str(framework_dir),
            ],
            cwd=repo_root,
        )

        machine = platform.machine()
        if machine == "arm64":
            target = "aarch64-apple-ios-sim"
            arch = "arm64"
        elif machine == "x86_64":
            target = "x86_64-apple-ios"
            arch = "x86_64"
        else:
            raise CaptureError(f"unsupported platform machine: {machine}")

        _run_checked(["rustup", "target", "add", target], cwd=repo_root)

        cargo_env = os.environ.copy()
        cargo_env["IPHONEOS_DEPLOYMENT_TARGET"] = "16.0"
        _run_checked(
            [
                "cargo",
                "rustc",
                "--manifest-path",
                str(framework_dir / "samples" / "sample-client-core" / "Cargo.toml"),
                "--lib",
                "--locked",
                "--target",
                target,
                "--crate-type",
                "staticlib",
            ],
            cwd=repo_root,
            env=cargo_env,
        )

        cargo_target_dir = os.environ.get("CARGO_TARGET_DIR")
        if cargo_target_dir:
            target_base = Path(cargo_target_dir).expanduser()
            if not target_base.is_absolute():
                target_base = repo_root / target_base
            target_base = target_base.resolve()
        else:
            target_base = framework_dir / "samples" / "sample-client-core" / "target"
        lib_path = target_base / target / "debug" / "libsample_client_core.a"
        if not lib_path.is_file():
            raise CaptureError(f"static library not found: {lib_path}")
        ios_lib_dir = sample_bindings_dir / "ios-lib"
        ios_lib_dir.mkdir(parents=True, exist_ok=True)
        shutil.copy2(lib_path, ios_lib_dir / "libsample_client_core.a")
        marker_path.parent.mkdir(parents=True, exist_ok=True)
        marker_path.write_text("", encoding="utf-8")

        project_result = _run_checked(
            ["python3", str(repo_root / "scripts" / "generate_ios_project.py")],
            cwd=repo_root,
        )
        project_lines = [line.strip() for line in project_result.stdout.splitlines() if line.strip()]
        if not project_lines:
            raise CaptureError("generate_ios_project.py produced no project path")
        project_path = Path(project_lines[-1])

        diagnostics_dir.mkdir(parents=True, exist_ok=True)
        try:
            (diagnostics_dir / "host-requests.log").unlink(missing_ok=True)
        except OSError:
            pass
        for stale_mode in ("light", "dark", "video"):
            for stale_name in (
                f"{stale_mode}-deeplink-app.log",
                f"{stale_mode}-deeplink-uitest.log",
            ):
                try:
                    (diagnostics_dir / stale_name).unlink(missing_ok=True)
                except OSError:
                    pass
        try:
            for stale_path in diagnostics_dir.glob("deeplink-*-openurl.log"):
                stale_path.unlink(missing_ok=True)
        except OSError:
            pass
        for mode in ("light", "dark", "video"):
            _remove_stale_xcresult(diagnostics_dir, mode)

        simctl_result = _run_checked(["xcrun", "simctl", "list", "-j"])
        try:
            simctl_data = json.loads(simctl_result.stdout)
        except json.JSONDecodeError as exc:
            raise CaptureError(f"invalid xcrun simctl list output: {exc}") from exc
        runtime = _choose_runtime(simctl_data)
        devicetype = _choose_devicetype(simctl_data)
        runtime_id = str(runtime.get("identifier", ""))
        devicetype_id = str(devicetype.get("identifier", ""))
        if not runtime_id or not devicetype_id:
            raise CaptureError("simulator runtime or device type has no identifier")
        create_result = _run_checked(
            ["xcrun", "simctl", "create", "AID iOS Demo Capture", devicetype_id, runtime_id]
        )
        create_lines = [line.strip() for line in create_result.stdout.splitlines() if line.strip()]
        if not create_lines:
            raise CaptureError("xcrun simctl create produced no UDID")
        simulator_udid = create_lines[-1]
        _run_checked(["xcrun", "simctl", "boot", simulator_udid])
        _run_checked(["xcrun", "simctl", "bootstatus", simulator_udid, "-b"])

        derived_data = work_dir / "DerivedData"
        destination = f"platform=iOS Simulator,id={simulator_udid},arch={arch}"
        _run_checked(
            [
                "xcodebuild",
                "build-for-testing",
                "-quiet",
                "-project",
                str(project_path),
                "-scheme",
                "ItemsSampleApp",
                "-destination",
                destination,
                "-derivedDataPath",
                str(derived_data),
                "CODE_SIGNING_ALLOWED=NO",
                f"ARCHS={arch}",
                "ONLY_ACTIVE_ARCH=YES",
            ],
            cwd=repo_root,
            log_path=diagnostics_dir / "build.log",
        )

        def _log_host_request(message: str) -> None:
            line = f"{time.strftime('%Y-%m-%dT%H:%M:%S')} {message}"
            try:
                print(line, file=sys.stderr, flush=True)
            except Exception:
                pass
            try:
                host_log_path = diagnostics_dir / "host-requests.log"
                host_log_path.parent.mkdir(parents=True, exist_ok=True)
                with open(host_log_path, "a", encoding="utf-8") as handle:
                    handle.write(line + "\n")
                    handle.flush()
            except OSError:
                pass

        info_plist_path = (
            derived_data
            / "Build"
            / "Products"
            / "Debug-iphonesimulator"
            / "ItemsSampleApp.app"
            / "Info.plist"
        )
        try:
            with open(info_plist_path, "rb") as plist_handle:
                info_plist = plistlib.load(plist_handle)
        except Exception as exc:
            raise CaptureError(f"failed to read built app Info.plist: {info_plist_path}: {exc}") from exc
        bundle_id = info_plist.get("CFBundleIdentifier") if isinstance(info_plist, dict) else None
        schemes: list[str] = []
        if isinstance(info_plist, dict):
            for url_type in info_plist.get("CFBundleURLTypes", []) or []:
                if isinstance(url_type, dict):
                    for scheme in url_type.get("CFBundleURLSchemes", []) or []:
                        if isinstance(scheme, str):
                            schemes.append(scheme)
        _log_host_request(
            f"built app Info.plist: bundle_id={bundle_id} schemes={schemes} path={info_plist_path}"
        )
        if "aid" not in schemes:
            raise CaptureError(
                f"built app Info.plist does not register 'aid' URL scheme: bundle_id={bundle_id} schemes={schemes}"
            )

        tour_path = repo_root / "fixtures" / "demo" / "demo_tour.json"
        tour = json.loads(tour_path.read_text(encoding="utf-8"))
        expected_scene_ids = [scene["id"] for scene in ios_demo_media.ios_scenes(tour)]
        expected_by_mode = {
            "light": _expected_screenshots(tour, "light"),
            "dark": _expected_screenshots(tour, "dark"),
            "video": [],
        }

        video_started = False
        recording_path = work_dir / "recording.mov"
        recording_log_path = work_dir / "recording.log"

        def _handle_request(
            request_path: Path,
            response_path: Path,
            control_dir: Path,
            mode: str,
        ) -> None:
            nonlocal recording_process, recording_log_handle, video_started
            started_at = time.monotonic()

            def _log_host_request(message: str) -> None:
                line = f"{time.strftime('%Y-%m-%dT%H:%M:%S')} {message}"
                try:
                    print(line, file=sys.stderr, flush=True)
                except Exception:
                    pass
                try:
                    host_log_path = diagnostics_dir / "host-requests.log"
                    host_log_path.parent.mkdir(parents=True, exist_ok=True)
                    with open(host_log_path, "a", encoding="utf-8") as handle:
                        handle.write(line + "\n")
                        handle.flush()
                except OSError:
                    pass

            try:
                request = json.loads(request_path.read_text(encoding="utf-8"))
            except Exception as exc:
                _log_host_request(
                    f"host request parse failed: mode={mode} id=None action=None "
                    f"elapsed={time.monotonic() - started_at:.2f}s error={exc}"
                )
                try:
                    request_path.unlink(missing_ok=True)
                except OSError:
                    pass
                _write_response(response_path, None, False, str(exc))
                return
            request_id = request.get("id") if isinstance(request, dict) else None
            try:
                request_path.unlink(missing_ok=True)
            except OSError:
                pass
            _log_host_request(
                f"host request received: mode={mode} id={request_id} "
                f"action={request.get('action') if isinstance(request, dict) else None} "
                f"filename={request.get('filename') if isinstance(request, dict) else None} "
                f"elapsed={time.monotonic() - started_at:.2f}s"
            )
            try:
                action = request.get("action") if isinstance(request, dict) else None
                if action == "screenshot":
                    if mode == "video":
                        raise CaptureError("screenshot not allowed in video mode")
                    filename = request.get("filename")
                    if filename not in expected_by_mode.get(mode, []):
                        raise CaptureError(f"unexpected screenshot filename: {filename}")
                    destination_path = output_dir / str(filename)
                    destination_path.parent.mkdir(parents=True, exist_ok=True)
                    _capture_screenshot(
                        simulator_udid or "",
                        destination_path,
                        diagnostics_dir / "host-requests.log",
                    )
                elif action == "deeplink":
                    url = request.get("url")
                    if not isinstance(url, str) or not url.startswith("aid://"):
                        raise CaptureError(f"invalid deeplink url: {url}")
                    _log_host_request(
                        f"deeplink request: mode={mode} id={request_id} url={url}"
                    )
                    openurl_log_path = diagnostics_dir / f"deeplink-{mode}-{request_id}-openurl.log"
                    try:
                        openurl_handle = open(openurl_log_path, "ab")
                    except OSError as exc:
                        raise CaptureError(f"failed to open openurl log: {openurl_log_path}: {exc}") from exc
                    try:
                        child = subprocess.Popen(
                            ["xcrun", "simctl", "openurl", simulator_udid or "", url],
                            stdout=openurl_handle,
                            stderr=subprocess.STDOUT,
                        )
                    except OSError:
                        raise
                    finally:
                        try:
                            openurl_handle.close()
                        except OSError:
                            pass
                    openurl_processes.append(
                        {
                            "process": child,
                            "mode": mode,
                            "id": request_id,
                            "url": url,
                            "output_path": openurl_log_path,
                        }
                    )
                elif action == "video-start":
                    if mode != "video":
                        raise CaptureError("video-start only allowed in video mode")
                    if video_started:
                        raise CaptureError("video recording already started")
                    video_started = True
                    recording_log_handle = open(recording_log_path, "wb")
                    recording_process = subprocess.Popen(
                        [
                            "xcrun",
                            "simctl",
                            "io",
                            simulator_udid or "",
                            "recordVideo",
                            "--codec=h264",
                            "--force",
                            str(recording_path),
                        ],
                        stderr=recording_log_handle,
                        stdout=subprocess.DEVNULL,
                    )
                    started = False
                    deadline = time.monotonic() + VIDEO_START_TIMEOUT_SECONDS
                    while time.monotonic() < deadline:
                        if recording_process.poll() is not None:
                            raise CaptureError("video recording exited early")
                        try:
                            content = recording_log_path.read_bytes().decode("utf-8", errors="ignore")
                        except OSError:
                            content = ""
                        if "Recording started" in content:
                            started = True
                            break
                        time.sleep(0.1)
                    if not started:
                        _stop_process(recording_process, timeout=5.0)
                        recording_process = None
                        raise CaptureError("video recording did not start within 15 seconds")
                elif action == "video-end":
                    if recording_process is None:
                        raise CaptureError("no video recording is running")
                    process_to_stop = recording_process
                    recording_process = None
                    try:
                        process_to_stop.send_signal(signal.SIGINT)
                    except OSError:
                        pass
                    try:
                        process_to_stop.wait(timeout=VIDEO_STOP_TIMEOUT_SECONDS)
                    except subprocess.TimeoutExpired:
                        try:
                            process_to_stop.terminate()
                        except OSError:
                            pass
                        try:
                            process_to_stop.wait(timeout=5.0)
                        except subprocess.TimeoutExpired:
                            try:
                                process_to_stop.kill()
                            except OSError:
                                pass
                    if not recording_path.is_file():
                        raise CaptureError(f"recording file missing: {recording_path}")
                else:
                    raise CaptureError(f"unknown action: {action}")
                _write_response(response_path, request_id, True, None)
                _log_host_request(
                    f"host request completed: mode={mode} id={request_id} "
                    f"action={request.get('action') if isinstance(request, dict) else None} "
                    f"filename={request.get('filename') if isinstance(request, dict) else None} "
                    f"ok=True elapsed={time.monotonic() - started_at:.2f}s"
                )
            except Exception as exc:
                _log_host_request(
                    f"host request completed: mode={mode} id={request_id} "
                    f"action={request.get('action') if isinstance(request, dict) else None} "
                    f"filename={request.get('filename') if isinstance(request, dict) else None} "
                    f"ok=False elapsed={time.monotonic() - started_at:.2f}s error={exc}"
                )
                _write_response(response_path, request_id, False, str(exc))

        def _write_response(response_path: Path, request_id: Any, ok: bool, error: Optional[str]) -> None:
            payload: dict[str, Any] = {"id": request_id, "ok": ok}
            if not ok:
                payload["error"] = error or "unknown error"
            temporary_path = response_path.with_name(".host-response.json.tmp")
            with open(temporary_path, "w", encoding="utf-8") as handle:
                handle.write(json.dumps(payload, sort_keys=True) + "\n")
                handle.flush()
                os.fsync(handle.fileno())
            os.replace(temporary_path, response_path)

        for mode in ("light", "dark", "video"):
            appearance = "dark" if mode == "dark" else "light"
            _run_checked(["xcrun", "simctl", "ui", simulator_udid or "", "appearance", appearance])
            _apply_status_bar(simulator_udid or "")

            control_dir = work_dir / f"control-{mode}"
            if control_dir.exists():
                shutil.rmtree(control_dir)
            control_dir.mkdir(parents=True, exist_ok=True)
            _remove_stale_xcresult(diagnostics_dir, mode)

            log_path = diagnostics_dir / f"{mode}.log"
            test_env = os.environ.copy()
            test_env["TEST_RUNNER_AID_DEMO_CONTROL_DIR"] = str(control_dir)
            test_env["TEST_RUNNER_AID_DEMO_MODE"] = mode
            test_command = [
                "xcodebuild",
                "test-without-building",
                "-quiet",
                "-project",
                str(project_path),
                "-scheme",
                "ItemsSampleApp",
                "-destination",
                destination,
                "-derivedDataPath",
                str(derived_data),
                "CODE_SIGNING_ALLOWED=NO",
                f"ARCHS={arch}",
                "ONLY_ACTIVE_ARCH=YES",
                "-only-testing:ItemsSampleAppUITests/DemoTourUITests/testDemoTourVisitsEverySceneAndCheckpoint",
                "-parallel-testing-enabled",
                "NO",
                "-resultBundlePath",
                str(diagnostics_dir / f"{mode}.xcresult"),
            ]
            request_path = control_dir / "host-request.json"
            response_path = control_dir / "host-response.json"
            process: Optional[subprocess.Popen[Any]] = None
            try:
                with open(log_path, "w", encoding="utf-8") as log_handle:
                    process = subprocess.Popen(
                        test_command,
                        stdout=log_handle,
                        stderr=subprocess.STDOUT,
                        env=test_env,
                        cwd=str(repo_root),
                    )
                    started_at = time.monotonic()
                    while process.poll() is None:
                        if time.monotonic() - started_at > UI_TEST_TIMEOUT_SECONDS:
                            _stop_process(process, timeout=5.0)
                            raise CaptureError(f"UI test timed out after 15 minutes: {mode}")
                        if request_path.is_file():
                            _handle_request(request_path, response_path, control_dir, mode)
                        time.sleep(0.1)
            except CaptureError:
                raise
            except Exception as exc:
                if process is not None and process.poll() is None:
                    _stop_process(process, timeout=5.0)
                raise CaptureError(f"failed to run UI test for mode {mode}: {exc}") from exc
            finally:
                if process is not None and process.poll() is None:
                    _stop_process(process, timeout=5.0)
                if recording_process is not None and recording_process.poll() is None:
                    _stop_process(recording_process, timeout=5.0)
                    recording_process = None
                try:
                    mode_entries = [
                        entry for entry in openurl_processes if entry.get("mode") == mode
                    ]
                    for entry in mode_entries:
                        child = entry.get("process")
                        if child is not None and child.poll() is None:
                            try:
                                child.terminate()
                            except OSError:
                                pass
                            try:
                                child.wait(timeout=2.0)
                            except subprocess.TimeoutExpired:
                                try:
                                    child.kill()
                                except OSError:
                                    pass
                                try:
                                    child.wait(timeout=2.0)
                                except Exception:
                                    pass
                            except Exception:
                                pass
                        returncode = child.poll() if child is not None else None
                        output_path = entry.get("output_path")
                        output_text = ""
                        if isinstance(output_path, Path):
                            try:
                                output_text = output_path.read_text(
                                    encoding="utf-8", errors="ignore"
                                )
                            except OSError:
                                output_text = ""
                        _log_host_request(
                            f"deeplink openurl finished: mode={mode} id={entry.get('id')} "
                            f"url={entry.get('url')} returncode={returncode} "
                            f"output_path={output_path}"
                        )
                        if output_text.strip():
                            print(
                                f"deeplink openurl output mode={mode} id={entry.get('id')} "
                                f"url={entry.get('url')} returncode={returncode}:",
                                file=sys.stderr,
                            )
                            print(output_text, file=sys.stderr)
                    for source_name, dest_name in (
                        ("deeplink-app.log", f"{mode}-deeplink-app.log"),
                        ("deeplink-uitest.log", f"{mode}-deeplink-uitest.log"),
                    ):
                        source_path = control_dir / source_name
                        dest_path = diagnostics_dir / dest_name
                        if source_path.is_file():
                            try:
                                shutil.copy2(source_path, dest_path)
                            except OSError:
                                pass
                            try:
                                print(
                                    f"--- {dest_name} ---",
                                    file=sys.stderr,
                                )
                                print(
                                    source_path.read_text(encoding="utf-8", errors="ignore"),
                                    file=sys.stderr,
                                )
                            except OSError:
                                pass
                        elif source_name == "deeplink-app.log" and mode_entries:
                            print(
                                f"deeplink diagnostics: mode={mode} app recorded no received "
                                f"deep link (missing {source_path}); openurl was sent for "
                                f"{len(mode_entries)} deeplink request(s)",
                                file=sys.stderr,
                            )
                except Exception:
                    pass

            if process is not None and process.returncode != 0:
                try:
                    lines = log_path.read_text(encoding="utf-8", errors="ignore").splitlines()
                except OSError:
                    lines = []
                for line in lines[-20:]:
                    print(line, file=sys.stderr)
                error_markers = ("error:", "failed", "XCTAssert", "TourError")
                for line in [line for line in lines if any(marker in line for marker in error_markers)][:60]:
                    print(line, file=sys.stderr)
                xcresult_path = diagnostics_dir / f"{mode}.xcresult"
                try:
                    summary_result = subprocess.run(
                        [
                            "xcrun",
                            "xcresulttool",
                            "get",
                            "test-results",
                            "summary",
                            "--path",
                            str(xcresult_path),
                        ],
                        capture_output=True,
                        text=True,
                        timeout=60,
                    )
                    if summary_result.stdout:
                        print(summary_result.stdout, file=sys.stderr)
                    if summary_result.stderr:
                        print(summary_result.stderr, file=sys.stderr)
                    (diagnostics_dir / f"{mode}-summary.json").write_text(
                        summary_result.stdout, encoding="utf-8"
                    )
                except Exception as exc:
                    print(
                        f"warning: failed to extract xcresult summary for mode {mode}: {exc}",
                        file=sys.stderr,
                    )
                try:
                    tests_result = subprocess.run(
                        [
                            "xcrun",
                            "xcresulttool",
                            "get",
                            "test-results",
                            "tests",
                            "--path",
                            str(xcresult_path),
                        ],
                        capture_output=True,
                        text=True,
                        timeout=60,
                    )
                    (diagnostics_dir / f"{mode}-tests.json").write_text(
                        tests_result.stdout, encoding="utf-8"
                    )
                except Exception as exc:
                    print(
                        f"warning: failed to extract xcresult tests for mode {mode}: {exc}",
                        file=sys.stderr,
                    )
                try:
                    status_source = control_dir / "status.json"
                    if status_source.is_file():
                        shutil.copy2(status_source, diagnostics_dir / f"{mode}-status.json")
                        print(
                            status_source.read_text(encoding="utf-8", errors="ignore"),
                            file=sys.stderr,
                        )
                except Exception as exc:
                    print(
                        f"warning: failed to copy status.json for mode {mode}: {exc}",
                        file=sys.stderr,
                    )
                raise CaptureError(f"UI test failed for mode {mode} (exit code {process.returncode})")

            completed_path = control_dir / f"completed-{mode}.json"
            if not completed_path.is_file():
                raise CaptureError(f"missing completed file: {completed_path}")
            completed = json.loads(completed_path.read_text(encoding="utf-8"))
            if not isinstance(completed, dict):
                raise CaptureError(f"invalid completed file: {completed_path}")
            completed_scenes = completed.get("scenes", [])
            if not isinstance(completed_scenes, list) or set(completed_scenes) != set(expected_scene_ids) or len(completed_scenes) != len(expected_scene_ids):
                raise CaptureError(f"completed scenes do not match expected iOS scenes for mode {mode}")
            if mode in ("light", "dark"):
                completed_screenshots = completed.get("screenshots", [])
                expected = expected_by_mode[mode]
                if not isinstance(completed_screenshots, list) or set(completed_screenshots) != set(expected) or len(completed_screenshots) != len(expected):
                    raise CaptureError(f"completed screenshots do not match expected screenshots for mode {mode}")
            status_path = control_dir / "status.json"
            if status_path.is_file():
                status = json.loads(status_path.read_text(encoding="utf-8"))
                if isinstance(status, dict) and status.get("error"):
                    raise CaptureError(f"app reported error in {mode} mode: {status['error']}")
                if isinstance(status, dict) and status.get("status") == "error":
                    raise CaptureError(f"app reported error status in {mode} mode")

        if not recording_path.is_file():
            raise CaptureError(f"recording file missing: {recording_path}")
        ios_demo_media.convert_video(recording_path, output_dir / ios_demo_media.VIDEO_FILENAME)
        manifest = ios_demo_media.build_manifest(tour, output_dir, framework_commit, capturing_commit)
        dimensions: set[tuple[int, int]] = set()
        for entry in manifest.get("screenshots", []):
            for theme in ("light", "dark"):
                if theme in entry:
                    dimensions.add((entry[theme]["width"], entry[theme]["height"]))
        if len(dimensions) != 1:
            raise CaptureError(f"screenshots have differing dimensions: {sorted(dimensions)}")
        print(output_dir)
        print(f"{len(manifest.get('screenshots', []))} screenshots")
        return 0
    finally:
        _cleanup()


def _handle_sigterm(signum: int, frame: Any) -> None:
    raise CaptureError("terminated by SIGTERM")


def main(argv: Optional[list[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Capture the iOS demo tour.")
    parser.add_argument("--aid-mvvm-dir", default=None, help="Path to the aid-mvvm repository (or set AID_MVVM_DIR).")
    parser.add_argument("--output-dir", default=None, help="Output directory (default: <repo>/demo-capture).")
    parser.add_argument("--diagnostics-dir", default=None, help="Diagnostics directory (default: <repo>/.generated/ios-capture-diagnostics).")
    args = parser.parse_args(argv)
    try:
        signal.signal(signal.SIGTERM, _handle_sigterm)
    except (ValueError, OSError):
        pass
    try:
        return _run_capture(args)
    except KeyboardInterrupt:
        print("error: interrupted", file=sys.stderr)
        return 1
    except CaptureError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    except Exception as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
