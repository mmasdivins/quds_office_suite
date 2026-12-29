#!/usr/bin/env python3
"""Steer and record App Review screen recordings on this Mac.

Two platforms use the same idea, but only macOS can be recorded on this host
today:

  macos  launch the real Release app, drive its UI with Accessibility/Quartz
         input, record the app window with screencapture, then transcode to a
         compact H.264 MP4. This is Mac App Store evidence/rehearsal. It is
         NOT the physical-iPhone recording required by the iOS Guideline 2.1
         request; see docs/release/ios-app-review-response-20261218.md.

  ios    rejected here on purpose until a physical device is connected. The
         script prints the physical-device preconditions instead of pretending
         a simulator recording satisfies Apple's wording.

The driver speaks a small JSON protocol; see review_driver.swift.

Typical use:

  # 1. validate coordinates, expectations and timing without recording
  python3 tools/review-recording/record.py run macos_app_review \
      --output ~/Movies/CrispOfficeReviewRecordings/macos-take1 --rehearse

  # 2. record the final MP4; it reuses the rehearsal timing from the same output
  python3 tools/review-recording/record.py run macos_app_review \
      --output ~/Movies/CrispOfficeReviewRecordings/macos-take1

  python3 tools/review-recording/record.py doctor
  python3 tools/review-recording/record.py list
"""

from __future__ import annotations

import argparse
import atexit
import datetime as _dt
import hashlib
import json
import math
import os
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterable, TextIO

TOOL_DIR = Path(__file__).resolve().parent
REPO_ROOT = TOOL_DIR.parents[1]
STORYBOARD_DIR = TOOL_DIR / "storyboards"
BUILD_DIR = TOOL_DIR / ".build"
DRIVER_SOURCE = TOOL_DIR / "review_driver.swift"
DRIVER_BINARY = BUILD_DIR / "review-driver"

DEFAULT_APP = (
    REPO_ROOT
    / "packages/quds_office_editor/example/build/macos/Build/Products/Release/CrispOffice.app"
)
DEFAULT_OUTPUT_ROOT = Path.home() / "Movies" / "CrispOfficeReviewRecordings"
BUNDLE_ID = "com.crispstrobe.crispoffice"
DATA_RELATIVE = Path("Library/Containers") / BUNDLE_ID / (
    "Data/Library/Application Support/quds_office_studio"
)
SCREENCAPTURE = "/usr/sbin/screencapture"
TESSERACT = shutil.which("tesseract")
FFMPEG = shutil.which("ffmpeg")
FFPROBE = shutil.which("ffprobe")


class RecordingError(RuntimeError):
    pass


def log(message: str) -> None:
    print(message, flush=True)


def utc_now() -> str:
    return _dt.datetime.now(_dt.timezone.utc).replace(microsecond=0).isoformat()


def utc_stamp() -> str:
    return _dt.datetime.now(_dt.timezone.utc).strftime("%Y%m%d-%H%M%SZ")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def read_json(path: Path) -> Any:
    with path.open("r", encoding="utf-8") as handle:
        return json.load(handle)


def write_json(path: Path, value: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    temporary.replace(path)


def app_metadata(app: Path) -> dict[str, Any]:
    plist_path = app / "Contents/Info.plist"
    if not plist_path.is_file():
        raise RecordingError(f"App bundle not found or incomplete: {app}")
    with plist_path.open("rb") as handle:
        info = plistlib.load(handle)
    return {
        "path": str(app),
        "bundle_id": info.get("CFBundleIdentifier", ""),
        "short_version": info.get("CFBundleShortVersionString", ""),
        "build": str(info.get("CFBundleVersion", "")),
        "name": info.get("CFBundleName", ""),
    }


def compile_driver(force: bool = False) -> Path:
    if (
        not force
        and DRIVER_BINARY.is_file()
        and os.access(DRIVER_BINARY, os.X_OK)
        and DRIVER_BINARY.stat().st_mtime >= DRIVER_SOURCE.stat().st_mtime
    ):
        return DRIVER_BINARY
    swiftc = shutil.which("swiftc") or "/usr/bin/swiftc"
    if not Path(swiftc).exists():
        raise RecordingError("swiftc is required to build the UI driver (install Xcode command line tools)")
    BUILD_DIR.mkdir(parents=True, exist_ok=True)
    log(f"Compiling UI driver -> {DRIVER_BINARY}")
    completed = subprocess.run(
        [swiftc, "-O", str(DRIVER_SOURCE), "-o", str(DRIVER_BINARY)],
        text=True,
        capture_output=True,
    )
    if completed.returncode != 0:
        raise RecordingError(
            "Could not compile review_driver.swift:\n"
            + (completed.stderr or completed.stdout).strip()
        )
    return DRIVER_BINARY


class Driver:
    """One persistent review-driver process; one JSON request per line."""

    def __init__(self) -> None:
        binary = compile_driver()
        self._process = subprocess.Popen(
            [str(binary)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1,
        )

    def request(self, payload: dict[str, Any], require_ok: bool = True) -> dict[str, Any]:
        assert self._process.stdin and self._process.stdout
        self._process.stdin.write(json.dumps(payload) + "\n")
        self._process.stdin.flush()
        line = self._process.stdout.readline()
        if not line:
            stderr = ""
            if self._process.stderr:
                stderr = self._process.stderr.read()
            raise RecordingError(f"UI driver exited while handling {payload.get('op')}: {stderr.strip()}")
        response = json.loads(line)
        if require_ok and not response.get("ok"):
            raise RecordingError(
                f"UI driver failed on {payload.get('op')}: {response.get('error', response)}"
            )
        return response

    def close(self) -> None:
        if self._process.poll() is None:
            try:
                self._process.stdin and self._process.stdin.close()
            except OSError:
                pass
            try:
                self._process.wait(timeout=2)
            except subprocess.TimeoutExpired:
                self._process.terminate()
                self._process.wait(timeout=2)

    def __enter__(self) -> "Driver":
        return self

    def __exit__(self, *_exc: Any) -> None:
        self.close()


def require_tools() -> None:
    missing = []
    for executable in (SCREENCAPTURE, shutil.which("swiftc"), FFMPEG, FFPROBE, TESSERACT):
        if not executable or not Path(executable).exists():
            missing.append(str(executable))
    if missing:
        raise RecordingError(
            "Missing recording tools: " + ", ".join(missing)
            + ". Install ffmpeg and tesseract (brew install ffmpeg tesseract)."
        )


def load_storyboard(name_or_path: str) -> tuple[str, dict[str, Any]]:
    candidate = Path(name_or_path)
    if not candidate.is_file():
        candidate = STORYBOARD_DIR / f"{name_or_path}.json"
    if not candidate.is_file():
        raise RecordingError(
            f"Storyboard not found: {name_or_path}. Available: "
            + ", ".join(sorted(path.stem for path in STORYBOARD_DIR.glob("*.json")))
        )
    storyboard = read_json(candidate)
    validate_storyboard(storyboard, candidate)
    return candidate.stem, storyboard


def validate_storyboard(storyboard: dict[str, Any], path: Path | None = None) -> None:
    label = str(path) if path else storyboard.get("name", "storyboard")
    if storyboard.get("platform") != "macos":
        raise RecordingError(
            f"{label}: this runner only executes macOS storyboards; iOS recordings require a physical device"
        )
    if not isinstance(storyboard.get("steps"), list) or not storyboard["steps"]:
        raise RecordingError(f"{label}: steps must be a non-empty list")
    if "window" not in storyboard:
        raise RecordingError(f"{label}: window placement is required")
    if "demo_data" in storyboard and not isinstance(storyboard["demo_data"], bool):
        raise RecordingError(f"{label}: demo_data must be true or false")
    known = {
        "wait", "move", "click", "doubleclick", "rightclick", "drag", "scroll",
        "key", "type", "paste", "checkpoint", "comment",
    }
    for index, step in enumerate(storyboard["steps"]):
        if not isinstance(step, dict) or "op" not in step:
            raise RecordingError(f"{label}: step {index} is not an object with op")
        if step["op"] not in known:
            raise RecordingError(f"{label}: step {index} has unsupported op {step['op']!r}")
        if step["op"] == "checkpoint":
            if not step.get("name"):
                raise RecordingError(f"{label}: step {index} checkpoint requires a name")
            if not isinstance(step.get("expect", []), list):
                raise RecordingError(f"{label}: step {index} expect must be a list")
        if step["op"] in {"click", "doubleclick", "rightclick", "move", "scroll"}:
            point = step.get("at", step.get("to"))
            if step["op"] != "scroll" or point is not None:
                validate_point(point, f"{label}: step {index} {step['op']}")
        if step["op"] == "drag":
            validate_point(step.get("from"), f"{label}: step {index} drag.from")
            validate_point(step.get("to"), f"{label}: step {index} drag.to")
        if step["op"] in {"type", "paste"} and not isinstance(step.get("text"), str):
            raise RecordingError(f"{label}: step {index} {step['op']} requires text")
        if step["op"] == "key" and not isinstance(step.get("key"), str):
            raise RecordingError(f"{label}: step {index} key requires a key name")
        if step["op"] == "wait":
            if not isinstance(step.get("seconds"), (int, float)) or step["seconds"] < 0:
                raise RecordingError(f"{label}: step {index} wait requires non-negative seconds")


def validate_point(point: Any, label: str) -> None:
    if (
        not isinstance(point, (list, tuple))
        or len(point) != 2
        or not all(isinstance(value, (int, float)) for value in point)
    ):
        raise RecordingError(f"{label} must be [x, y] window-relative points")


def relative_to_global(point: Iterable[float], bounds: dict[str, float]) -> tuple[float, float]:
    x, y = point
    return (round(bounds["x"]) + float(x), round(bounds["y"]) + float(y))


def resolve_window_spec(spec: dict[str, Any], displays: list[dict[str, Any]]) -> dict[str, float]:
    mode = spec.get("fill", "visible")
    index = int(spec.get("display", 0))
    if index < 0 or index >= len(displays):
        raise RecordingError(f"Display {index} is not available; found {len(displays)}")
    display = displays[index]
    if mode == "visible":
        rect = dict(display["visible"])
    elif mode == "frame":
        rect = dict(display["frame"])
    elif mode == "points":
        rect = {
            "x": float(spec["x"]),
            "y": float(spec["y"]),
            "w": float(spec["w"]),
            "h": float(spec["h"]),
        }
    else:
        raise RecordingError(f"Unknown window fill mode: {mode!r}")
    # AXWindow bounds on macOS can be fractional; integer point bounds record cleanly.
    return {
        "x": round(rect["x"]),
        "y": round(rect["y"]),
        "w": round(rect["w"]),
        "h": round(rect["h"]),
    }


def run_capture(
    command: list[str], timeout: float = 120.0, check: bool = True
) -> subprocess.CompletedProcess[str]:
    completed = subprocess.run(
        command, text=True, capture_output=True, timeout=timeout
    )
    if check and completed.returncode != 0:
        raise RecordingError(
            f"Command failed ({completed.returncode}): {' '.join(command)}\n"
            + (completed.stderr or completed.stdout).strip()
        )
    return completed


def probe_video(path: Path) -> dict[str, Any]:
    completed = run_capture(
        [
            str(FFPROBE), "-v", "error", "-print_format", "json",
            "-show_format", "-show_streams", str(path),
        ],
        timeout=60,
    )
    data = json.loads(completed.stdout)
    video_streams = [stream for stream in data.get("streams", []) if stream.get("codec_type") == "video"]
    audio_streams = [stream for stream in data.get("streams", []) if stream.get("codec_type") == "audio"]
    if not video_streams:
        raise RecordingError(f"No video stream in {path}")
    stream = video_streams[0]
    return {
        "duration": float(data.get("format", {}).get("duration", 0.0)),
        "size_bytes": path.stat().st_size,
        "width": int(stream.get("width", 0)),
        "height": int(stream.get("height", 0)),
        "codec": stream.get("codec_name", ""),
        "pix_fmt": stream.get("pix_fmt", ""),
        "frame_rate": stream.get("avg_frame_rate") or stream.get("r_frame_rate"),
        "audio_streams": len(audio_streams),
        "format_name": data.get("format", {}).get("format_name", ""),
    }


def ocr_image(path: Path) -> str:
    if not TESSERACT:
        raise RecordingError("tesseract is required for checkpoint expectations")
    completed = run_capture(
        [TESSERACT, str(path), "stdout", "--psm", "3"],
        timeout=180,
        check=False,
    )
    return completed.stdout or ""


def normalize_text(text: str) -> str:
    text = text.casefold().replace("’", "'").replace("‘", "'")
    text = text.replace("“", '"').replace("”", '"').replace("–", "-").replace("—", "-")
    return re.sub(r"\s+", " ", text).strip()


def screenshot_region(region: dict[str, float], path: Path) -> None:
    """Capture one window region, retrying if a sleeping display stalls capture.

    A display that has just gone to sleep can leave screencapture waiting
    indefinitely even though the partial hidden file exists. Keep the timeout
    modest and wake the display between attempts instead of spending minutes
    blocked on one attempt.
    """
    last_error: Exception | None = None
    hidden_partial = path.parent / f".{path.name}"
    for attempt in range(1, 4):
        if attempt > 1:
            log(f"  screenshot retry {attempt}/3 after display wake")
        path.unlink(missing_ok=True)
        hidden_partial.unlink(missing_ok=True)
        wake_display(wait=0.45 if attempt == 1 else 1.5)
        try:
            run_capture(
                [
                    SCREENCAPTURE, "-x", "-R",
                    f"{region['x']},{region['y']},{region['w']},{region['h']}",
                    str(path),
                ],
                timeout=45,
            )
            if path.is_file() and path.stat().st_size > 0:
                return
            last_error = RecordingError(f"Screenshot was not created: {path}")
        except (subprocess.TimeoutExpired, RecordingError) as error:
            last_error = error
    raise RecordingError(f"Screenshot failed after retries ({path}): {last_error}")


def ensure_not_running(driver: Driver, bundle_id: str, replace: bool) -> None:
    info = driver.request({"op": "appinfo", "bundle": bundle_id})
    if info.get("running") and not replace:
        raise RecordingError(
            "CrispOffice is already running. Close it normally first, or pass "
            "--replace-running to terminate it (unsaved changes may be lost)."
        )
    if info.get("running"):
        log("Terminating the existing CrispOffice instance (--replace-running)")
        driver.request({"op": "quitapp", "bundle": bundle_id, "force": True})


def launch_app(
    driver: Driver,
    app: Path,
    bundle_id: str,
    timeout: float = 25.0,
    env: dict[str, str] | None = None,
) -> dict[str, Any]:
    if driver.request({"op": "appinfo", "bundle": bundle_id}).get("running"):
        raise RecordingError("CrispOffice is already running before launch")
    command = ["open"]
    for key, value in (env or {}).items():
        command.extend(["--env", f"{key}={value}"])
    command.extend(["-na", str(app)])
    subprocess.run(command, check=True)
    deadline = time.monotonic() + timeout
    info: dict[str, Any] = {}
    while time.monotonic() < deadline:
        info = driver.request({"op": "appinfo", "bundle": bundle_id})
        if info.get("running") and info.get("window"):
            break
        time.sleep(0.25)
    else:
        raise RecordingError(f"CrispOffice did not present a window within {timeout:.0f}s")
    return bring_to_front(driver, bundle_id)


def bring_to_front(driver: Driver, bundle_id: str, timeout: float = 8.0) -> dict[str, Any]:
    """Activate and confirm frontmost; another app can otherwise stay above us."""
    deadline = time.monotonic() + timeout
    last_error: str | None = None
    last_response: dict[str, Any] = {}
    while time.monotonic() < deadline:
        try:
            response = driver.request({"op": "front", "bundle": bundle_id})
        except RecordingError as error:
            last_error = str(error)
            time.sleep(0.15)
            continue
        last_response = response
        if response.get("active"):
            # Let the activation and AXRaise settle before any screenshot or input.
            time.sleep(0.12)
            check = driver.request({"op": "appinfo", "bundle": bundle_id}, require_ok=False)
            if check.get("active") and not check.get("hidden", False):
                return response
        time.sleep(0.15)
    raise RecordingError(
        f"Could not bring CrispOffice to the foreground: "
        f"{last_error or last_response or 'app stayed inactive'}"
    )


def position_window(driver: Driver, bundle_id: str, target: dict[str, float]) -> dict[str, float]:
    response = driver.request({
        "op": "window", "bundle": bundle_id, "activate": True, "raise": True,
        "x": target["x"], "y": target["y"], "w": target["w"], "h": target["h"],
    })
    bounds = response.get("window")
    if not bounds:
        raise RecordingError("Could not read the CrispOffice window bounds after placement")
    time.sleep(0.35)
    return bounds


class DataIsolation:
    """Temporarily replace Studio settings so no personal recents appear."""

    def __init__(self, enabled: bool) -> None:
        self.enabled = enabled
        self.data_dir = Path.home() / DATA_RELATIVE
        self.backup_dir: Path | None = None
        self.installed_fresh = False

    def prepare(self, output_dir: Path) -> None:
        if not self.enabled:
            return
        if self.data_dir.exists():
            backup_root = Path(tempfile.mkdtemp(prefix="crispoffice-recording-data-backup-"))
            self.backup_dir = backup_root / "quds_office_studio"
            shutil.move(str(self.data_dir), str(self.backup_dir))
            journal = output_dir / "data-isolation.txt"
            journal.write_text(
                f"{utc_now()}\noriginal={self.data_dir}\nbackup={self.backup_dir}\n",
                encoding="utf-8",
            )
        self.data_dir.mkdir(parents=True, exist_ok=True)
        self.installed_fresh = True

    def restore(self) -> None:
        if not self.enabled or not self.installed_fresh:
            return
        try:
            if self.data_dir.exists():
                shutil.rmtree(self.data_dir)
            if self.backup_dir and self.backup_dir.exists():
                self.data_dir.parent.mkdir(parents=True, exist_ok=True)
                shutil.move(str(self.backup_dir), str(self.data_dir))
                shutil.rmtree(self.backup_dir.parent, ignore_errors=True)
            else:
                self.data_dir.mkdir(parents=True, exist_ok=True)
        finally:
            self.installed_fresh = False


@dataclass
class ExecutionResult:
    elapsed_seconds: float
    checkpoints: list[dict[str, Any]] = field(default_factory=list)
    actions: int = 0
    checkpoint_processing_seconds: float = 0.0


class StoryboardRunner:
    def __init__(
        self,
        driver: Driver,
        storyboard: dict[str, Any],
        region: dict[str, float],
        artifact_dir: Path,
        check_expectations: bool = True,
        checkpoint_dwell_seconds: float = 0.45,
    ) -> None:
        self.driver = driver
        self.storyboard = storyboard
        self.region = region
        self.artifact_dir = artifact_dir
        self.check_expectations = check_expectations
        self.checkpoint_dwell_seconds = checkpoint_dwell_seconds
        # Rehearsal runs live screenshots and OCR at each checkpoint. The
        # final take must not spend OCR time on camera: it holds the frame for
        # a fixed dwell and verifies frames after recording instead.
        self.live_checkpoints = True
        self._final_estimate_adjustment = 0.0
        self.start = 0.0

    def elapsed(self) -> float:
        return time.monotonic() - self.start

    def point(self, step: dict[str, Any], key: str = "at") -> list[float] | None:
        value = step.get(key)
        if value is None:
            return None
        x, y = relative_to_global(value, self.region)
        # Warn when a target falls outside the recorded window: it would be
        # invisible in the video even if the click worked.
        if not (
            self.region["x"] <= x <= self.region["x"] + self.region["w"]
            and self.region["y"] <= y <= self.region["y"] + self.region["h"]
        ):
            raise RecordingError(
                f"Target {value} maps to ({x}, {y}), outside the recorded window {self.region}"
            )
        return [x, y]

    def focus(self) -> None:
        info = self.driver.request({"op": "appinfo", "bundle": BUNDLE_ID}, require_ok=False)
        if not info.get("running"):
            raise RecordingError("CrispOffice is not running while executing the storyboard")
        if not info.get("active") or info.get("hidden", False):
            bring_to_front(self.driver, BUNDLE_ID)

    def execute(self) -> ExecutionResult:
        result = ExecutionResult(elapsed_seconds=0.0)
        self.start = time.monotonic()
        self.artifact_dir.mkdir(parents=True, exist_ok=True)
        for index, step in enumerate(self.storyboard["steps"]):
            op = step["op"]
            when = round(self.elapsed(), 2)
            if op == "comment":
                continue
            if op == "wait":
                time.sleep(float(step["seconds"]))
                continue
            if op == "checkpoint":
                if self.live_checkpoints:
                    before = time.monotonic()
                    self.focus()
                    result.checkpoints.append(self.checkpoint(index, step, when))
                    result.checkpoint_processing_seconds += time.monotonic() - before
                else:
                    self.focus()
                    time.sleep(self.checkpoint_dwell_seconds)
                    result.checkpoints.append({
                        "name": step["name"],
                        "step": index,
                        "offset_seconds": when,
                        "expect": step.get("expect", []),
                        "screenshot": None,
                        "matched": None,
                        "missing": [],
                    })
                continue
            self.focus()
            request: dict[str, Any] = {"op": op}
            if op in {"click", "doubleclick", "rightclick", "move", "scroll"}:
                point = self.point(step)
                if point is not None:
                    request["at"] = point
            elif op == "drag":
                request["from"] = self.point(step, "from")
                request["to"] = self.point(step, "to")
            for key in ("mods", "move_ms", "hold_ms", "ms", "dx", "dy", "key", "text", "delay_ms", "settle_ms", "button"):
                if key in step:
                    request[key] = step[key]
            self.driver.request(request)
            result.actions += 1
        result.elapsed_seconds = self.elapsed()
        return result

    def checkpoint(self, index: int, step: dict[str, Any], when: float) -> dict[str, Any]:
        name = re.sub(r"[^A-Za-z0-9_.-]+", "_", str(step["name"]))
        image = self.artifact_dir / f"{index:03d}_{name}.png"
        screenshot_region(self.region, image)
        text = ocr_image(image) if (self.check_expectations or step.get("expect")) else ""
        normalized = normalize_text(text)
        missing = [
            expected
            for expected in step.get("expect", [])
            if normalize_text(expected) not in normalized
        ]
        record = {
            "name": step["name"],
            "step": index,
            "offset_seconds": when,
            "screenshot": str(image),
            "expect": step.get("expect", []),
            "matched": not missing,
            "missing": missing,
            "ocr_excerpt": normalized[:800],
        }
        if missing:
            raise RecordingError(
                f"Checkpoint {step['name']!r} at {when:.2f}s: expected text not found "
                f"{missing}. Screenshot: {image}. OCR excerpt: {normalized[:400]!r}"
            )
        log(f"  [{when:6.2f}s] checkpoint {step['name']} ok")
        return record


def find_python_executable() -> str:
    return sys.executable


def transcode(raw: Path, final: Path, duration: float, target_width: int) -> None:
    final.unlink(missing_ok=True)
    # Screen recordings are text-heavy: keep 30 fps, a high-quality CRF and
    # even dimensions, and move the MP4 index to the start for streaming.
    filters = f"fps=30,scale={target_width}:-2:flags=lanczos,format=yuv420p"
    command = [
        str(FFMPEG), "-y", "-hide_banner", "-loglevel", "error",
        "-i", str(raw),
        "-t", f"{duration:.2f}",
        "-vf", filters,
        "-c:v", "libx264", "-preset", "medium", "-crf", "20",
        "-profile:v", "high", "-movflags", "+faststart",
        "-map_metadata", "-1", "-an", str(final),
    ]
    completed = run_capture(command, timeout=1800, check=False)
    if completed.returncode != 0 or not final.is_file() or final.stat().st_size == 0:
        raise RecordingError(
            "ffmpeg could not transcode the recording:\n" + (completed.stderr or completed.stdout).strip()
        )


def extract_frame(video: Path, at_seconds: float, path: Path) -> None:
    path.unlink(missing_ok=True)
    completed = run_capture(
        [
            str(FFMPEG), "-y", "-hide_banner", "-loglevel", "error",
            "-ss", f"{max(0.0, at_seconds):.2f}", "-i", str(video),
            "-frames:v", "1", "-update", "1", str(path),
        ],
        timeout=300,
        check=False,
    )
    if completed.returncode != 0 or not path.is_file() or path.stat().st_size == 0:
        raise RecordingError(
            f"Could not extract a frame at {at_seconds:.2f}s from {video}:\n"
            + (completed.stderr or completed.stdout).strip()
        )


def safe_name(name: str) -> str:
    return re.sub(r"[^A-Za-z0-9_.-]+", "_", str(name))


def verify_recorded_checkpoints(
    final: Path,
    duration: float,
    checkpoints: list[dict[str, Any]],
    frame_dir: Path,
    check_expectations: bool,
    preroll_seconds: float = 0.65,
) -> None:
    """OCR frames from the finished video after recording, never during it."""
    frame_dir.mkdir(parents=True, exist_ok=True)
    for checkpoint in checkpoints:
        at = min(max(0.05, preroll_seconds + float(checkpoint["offset_seconds"]) + 0.25), max(0.05, duration - 0.05))
        frame = frame_dir / f"{int(checkpoint['step']):03d}_{safe_name(checkpoint['name'])}.png"
        extract_frame(final, at, frame)
        checkpoint["verified_at_seconds"] = round(at, 2)
        checkpoint["frame"] = str(frame)
        if not check_expectations:
            checkpoint["matched"] = None
            continue
        normalized = normalize_text(ocr_image(frame))
        missing = [
            expected for expected in checkpoint.get("expect", [])
            if normalize_text(expected) not in normalized
        ]
        checkpoint["ocr_excerpt"] = normalized[:800]
        checkpoint["matched"] = not missing
        checkpoint["missing"] = missing
        if missing:
            raise RecordingError(
                f"Recorded checkpoint {checkpoint['name']!r} at {at:.2f}s: expected text "
                f"not found {missing}. Frame: {frame}. OCR excerpt: {normalized[:400]!r}"
            )
        log(f"  verified recorded checkpoint {checkpoint['name']} at {at:.2f}s")


def planned_duration(storyboard: dict[str, Any]) -> float:
    total = 0.0
    for step in storyboard["steps"]:
        op = step["op"]
        if op == "wait":
            total += float(step["seconds"])
        elif op in {"click", "doubleclick", "rightclick"}:
            total += float(step.get("move_ms", 200)) / 1000.0 + 0.12
        elif op == "move":
            total += float(step.get("ms", 180)) / 1000.0 + 0.05
        elif op == "drag":
            total += float(step.get("ms", 500)) / 1000.0 + 0.2
        elif op == "scroll":
            total += float(step.get("ms", 350)) / 1000.0 + 0.15
        elif op == "type":
            total += len(step["text"]) * (float(step.get("delay_ms", 28)) + 8) / 1000.0
        elif op == "paste":
            total += 0.45 + float(step.get("settle_ms", 350)) / 1000.0
        elif op == "key":
            total += 0.08
        elif op == "checkpoint":
            total += 0.4
    return total


def wake_display(wait: float = 0.8) -> None:
    """Wake a sleeping display before capture; otherwise screencapture fails."""
    subprocess.Popen(
        [shutil.which("caffeinate") or "/usr/bin/caffeinate", "-u", "-t", "3"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    if wait > 0:
        time.sleep(wait)


def start_display_caffeinate() -> subprocess.Popen[bytes]:
    """Keep the display awake while a rehearsal or recording is running."""
    process = subprocess.Popen(
        [shutil.which("caffeinate") or "/usr/bin/caffeinate", "-d", "-u"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    return process


def doctor(app: Path, skip_capture: bool = False) -> int:
    ok = True
    log("CrispOffice review recording doctor")

    for name, path in (("screencapture", SCREENCAPTURE), ("swiftc", shutil.which("swiftc")),
                       ("ffmpeg", FFMPEG), ("ffprobe", FFPROBE), ("tesseract", TESSERACT)):
        good = bool(path) and Path(path).exists()
        log(f"  {name:12s} {'ok' if good else 'MISSING'} {path or ''}")
        ok = ok and good

    try:
        metadata = app_metadata(app)
        log(f"  app          ok {metadata['name']} {metadata['short_version']} build {metadata['build']}")
        log(f"               {metadata['path']} ({metadata['bundle_id']})")
        if metadata["bundle_id"] != BUNDLE_ID:
            log(f"  app          UNEXPECTED bundle id (expected {BUNDLE_ID})")
            ok = False
    except RecordingError as error:
        log(f"  app          FAILED {error}")
        ok = False

    try:
        with Driver() as driver:
            displays = driver.request({"op": "displays"})
            log(f"  accessibility {'ok' if displays.get('trusted') else 'NOT TRUSTED'}")
            ok = ok and bool(displays.get("trusted"))
            for display in displays.get("displays", []):
                log(
                    "  display "
                    f"{display['index']}: frame={display['frame']} visible={display['visible']} "
                    f"scale={display['scale']}"
                )
            info = driver.request({"op": "appinfo", "bundle": BUNDLE_ID})
            if info.get("running"):
                log("  running app  CrispOffice is already open; close it before recording")
            else:
                log("  running app  not running (good for a clean launch)")
    except RecordingError as error:
        log(f"  UI driver    FAILED {error}")
        ok = False

    if not skip_capture and ok:
        test_dir = Path(tempfile.mkdtemp(prefix="crispoffice-recording-doctor-"))
        clip = test_dir / "capture-test.mov"
        try:
            wake_display(wait=1.5)
            run_capture(
                [SCREENCAPTURE, "-x", "-v", "-C", "-k", "-V", "2", "-R", "0,0,320,200", str(clip)],
                timeout=20,
            )
            info = probe_video(clip)
            log(
                f"  screen record ok {info['width']}x{info['height']} "
                f"{info['codec']} {float(info['duration']):.1f}s"
            )
        except Exception as error:  # noqa: BLE001 - doctor reports every failure
            log(f"  screen record FAILED {error}")
            ok = False
        finally:
            shutil.rmtree(test_dir, ignore_errors=True)

    try:
        devices = ios_device_records()
        if devices:
            for device in devices:
                log(f"  iOS device   {format_ios_device(device)}")
            if not any(device["usable"] for device in devices):
                log(
                    "  iOS record   NOT AVAILABLE: no usable physical iPhone/iPad is connected; "
                    "macOS recording only"
                )
        else:
            log("  iOS device   none seen (physical device still required for the iOS recording)")
    except Exception as error:  # noqa: BLE001
        log(f"  iOS device   check failed: {error}")

    log("Doctor: " + ("ready" if ok else "NOT READY"))
    return 0 if ok else 1


def _device_records_from_devicectl(data: dict[str, Any]) -> list[dict[str, Any]]:
    """Normalize devicectl's JSON without trusting the text table alone.

    `devicectl list devices` can print `available (paired)` for a device whose
    tunnel is disconnected (for example after it leaves Wi-Fi). Only a
    connected tunnel means the device is actually usable for a recording.
    """
    devices = data.get("result", {}).get("devices") or data.get("devices") or []
    records: list[dict[str, Any]] = []
    for device in devices:
        if not isinstance(device, dict):
            continue
        properties = device.get("deviceProperties") or {}
        connection = device.get("connectionProperties") or {}
        hardware = device.get("hardwareProperties") or {}
        platform = str(hardware.get("platform") or "")
        if platform != "iOS":
            continue
        tunnel_state = str(connection.get("tunnelState") or "unknown")
        records.append({
            "name": str(properties.get("name") or device.get("identifier") or "iOS device"),
            "identifier": str(device.get("identifier") or ""),
            "platform": platform,
            "model": str(hardware.get("marketingName") or hardware.get("deviceType") or ""),
            "os_version": str(properties.get("osVersionNumber") or ""),
            "pairing_state": str(connection.get("pairingState") or "unknown"),
            "tunnel_state": tunnel_state,
            "transport": str(connection.get("transportType") or ""),
            "developer_mode": str(properties.get("developerModeStatus") or ""),
            "usable": tunnel_state == "connected",
        })
    return records


def ios_device_records() -> list[dict[str, Any]]:
    if not shutil.which("xcrun"):
        return []
    with tempfile.TemporaryDirectory(prefix="crispoffice-ios-devices-") as temporary:
        report = Path(temporary) / "devices.json"
        completed = subprocess.run(
            ["xcrun", "devicectl", "list", "devices", "--json-output", str(report)],
            text=True, capture_output=True, timeout=30,
        )
        if completed.returncode != 0 or not report.is_file():
            return []
        payload = read_json(report)
    return _device_records_from_devicectl(payload if isinstance(payload, dict) else {})


def format_ios_device(device: dict[str, Any]) -> str:
    state = "USABLE" if device["usable"] else "NOT USABLE"
    details = [
        f"{device['pairing_state']}, tunnel {device['tunnel_state']}",
        device["model"],
        f"iOS {device['os_version']}" if device["os_version"] else "",
    ]
    detail = ", ".join(part for part in details if part)
    return f"{device['name']}: {state} ({detail})"


def ios_devices() -> list[str]:
    """Backward-compatible names; prefer ios_device_records for status."""
    return [format_ios_device(device) for device in ios_device_records()]


def list_storyboards() -> int:
    for path in sorted(STORYBOARD_DIR.glob("*.json")):
        try:
            storyboard = load_storyboard(str(path))[1]
            log(
                f"{path.stem}: {storyboard.get('title', '')}\n"
                f"  platform={storyboard.get('platform')} title={storyboard.get('title', '')}\n"
                f"  steps={len(storyboard.get('steps', []))} "
                f"estimated={planned_duration(storyboard):.1f}s"
            )
        except RecordingError as error:
            log(f"{path.name}: INVALID {error}")
    return 0


def run_macos(args: argparse.Namespace) -> int:
    require_tools()
    name, storyboard = load_storyboard(args.storyboard)
    if storyboard.get("platform") != "macos":
        raise RecordingError("Only macOS storyboards can run on this host")
    if storyboard.get("bundle", BUNDLE_ID) != BUNDLE_ID:
        raise RecordingError(f"Unexpected bundle id in storyboard: {storyboard.get('bundle')}")

    app = Path(args.app).expanduser().resolve()
    metadata = app_metadata(app)
    if metadata["bundle_id"] != BUNDLE_ID:
        raise RecordingError(
            f"{app} has bundle id {metadata['bundle_id']!r}, expected {BUNDLE_ID!r}"
        )

    output = Path(args.output).expanduser().resolve() if args.output else (
        DEFAULT_OUTPUT_ROOT / f"{name}-{utc_stamp()}"
    )
    output.mkdir(parents=True, exist_ok=True)
    rehearse = bool(args.rehearse)
    run_dir = output / ("rehearsal" if rehearse else "take")
    run_dir.mkdir(parents=True, exist_ok=True)

    log(f"Storyboard: {name} ({storyboard.get('title', '')})")
    log(f"App: {metadata['name']} {metadata['short_version']} build {metadata['build']} at {app}")
    log(f"Mode: {'REHEARSAL (no video)' if rehearse else 'FINAL RECORDING'}")
    log(f"Output: {output}")

    isolation = DataIsolation(enabled=not args.no_isolate_data)
    raw_path = run_dir / "raw.mov"
    final_path = run_dir / f"{storyboard.get('output_name', name)}.mp4"
    manifest_path = run_dir / "manifest.json"
    checkpoints: list[dict[str, Any]] = []
    started_at = time.monotonic()
    display_keep_awake = start_display_caffeinate()
    atexit.register(display_keep_awake.terminate)
    wake_display(wait=1.5)

    with Driver() as driver:
        displays = driver.request({"op": "displays"})
        display_list = displays.get("displays", [])
        if not display_list:
            raise RecordingError("No display available for recording")
        target_window = resolve_window_spec(storyboard["window"], display_list)

        ensure_not_running(driver, BUNDLE_ID, replace=args.replace_running)
        isolation.prepare(output)
        recorder: subprocess.Popen[str] | None = None
        try:
            demo_data = bool(storyboard.get("demo_data", False))
            launch_env = {"CRISPOFFICE_DEMO_DATA": "1"} if demo_data else None
            info = launch_app(driver, app, BUNDLE_ID, env=launch_env)
            bounds = position_window(driver, BUNDLE_ID, target_window)
            actual = {
                "x": round(bounds["x"]), "y": round(bounds["y"]),
                "w": round(bounds["w"]), "h": round(bounds["h"]),
            }
            # Use the measured bounds for capture and coordinates.
            region = actual
            if region["w"] <= 0 or region["h"] <= 0:
                raise RecordingError(f"Invalid window bounds: {bounds}")
            if (
                abs(bounds["x"] - target_window["x"]) > 2
                or abs(bounds["y"] - target_window["y"]) > 2
                or abs(bounds["w"] - target_window["w"]) > 2
                or abs(bounds["h"] - target_window["h"]) > 2
            ):
                log(f"  note: window manager adjusted placement from {target_window} to {actual}")
            log(f"Window region (points): {actual}")

            # Allow initial rendering and fonts to settle before any frame.
            time.sleep(float(storyboard.get("settle_after_launch_seconds", 2.5)))
            bring_to_front(driver, BUNDLE_ID)

            preflight_image = run_dir / "preflight.png"
            screenshot_region(region, preflight_image)
            preflight_ocr = normalize_text(ocr_image(preflight_image))
            (run_dir / "preflight-ocr.txt").write_text(preflight_ocr, encoding="utf-8")
            log(f"Preflight screenshot: {preflight_image}")

            runner = StoryboardRunner(
                driver, storyboard, region, run_dir / "checkpoints",
                check_expectations=not args.skip_checkpoint_expectations,
            )

            if rehearse:
                started_at = time.monotonic()
                result = runner.execute()
                checkpoints = result.checkpoints
                elapsed = result.elapsed_seconds
                dwell = runner.checkpoint_dwell_seconds
                final_estimate = (
                    elapsed - result.checkpoint_processing_seconds
                    + len(checkpoints) * dwell
                )
                rehearsal_metrics = {
                    "storyboard": name,
                    "created_at": utc_now(),
                    "elapsed_seconds": round(elapsed, 3),
                    "checkpoint_processing_seconds": round(result.checkpoint_processing_seconds, 3),
                    "final_estimate_seconds": round(final_estimate, 3),
                    "planned_seconds": round(planned_duration(storyboard), 3),
                    "actions": result.actions,
                    "demo_data": demo_data,
                    "checkpoints": checkpoints,
                    "window": actual,
                    "app": metadata,
                }
                write_json(output / "rehearsal" / "rehearsal.json", rehearsal_metrics)
                write_json(manifest_path, rehearsal_metrics)
                log(f"Rehearsal complete in {elapsed:.2f}s ({result.actions} actions)")
                log(f"Checkpoints: {len(checkpoints)}; metrics: {output / 'rehearsal' / 'rehearsal.json'}")
                return 0

            # Final recording: -V gives a deterministic end; rehearsal measured
            # how long the same script takes without rehearsal-only OCR delays.
            metrics_path = output / "rehearsal" / "rehearsal.json"
            reh = read_json(metrics_path) if metrics_path.is_file() else None
            if args.max_duration:
                max_duration = float(args.max_duration)
            elif reh:
                estimate = float(reh.get("final_estimate_seconds", reh["elapsed_seconds"]))
                max_duration = math.ceil(estimate + args.duration_buffer)
            elif storyboard.get("max_duration_seconds"):
                max_duration = float(storyboard["max_duration_seconds"])
            else:
                raise RecordingError(
                    "No duration source. Rehearse into the same --output first, "
                    "or pass --max-duration SECONDS."
                )
            runner.live_checkpoints = False
            if max_duration < 2:
                raise RecordingError("Recording duration cap is too short")
            log(f"Recording cap: {max_duration:.0f}s")
            raw_path.unlink(missing_ok=True)
            record_command = [
                SCREENCAPTURE, "-x", "-v", "-C", "-k", "-V", str(int(math.ceil(max_duration))),
                "-R", f"{region['x']},{region['y']},{region['w']},{region['h']}", str(raw_path),
            ]
            recording_start = time.monotonic()
            recorder = subprocess.Popen(
                record_command, text=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE
            )
            # Let the recorder capture the first frame before the first action.
            time.sleep(0.65)
            result = runner.execute()
            checkpoints = result.checkpoints
            script_end = time.monotonic()
            alive_at_script_end = recorder.poll() is None
            if not alive_at_script_end:
                raise RecordingError(
                    "Screen recording stopped before the storyboard finished; the video "
                    "would be incomplete. Re-run the rehearsal and use a longer --duration-buffer."
                )
            try:
                recorder.wait(timeout=max_duration + 15)
            except subprocess.TimeoutExpired:
                recorder.terminate()
                recorder.wait(timeout=5)
                raise RecordingError("Screen recorder did not finish at its -V cap")
            if recorder.returncode not in (0, None):
                stderr = (recorder.stderr.read() if recorder.stderr else "").strip()
                raise RecordingError(f"screencapture failed ({recorder.returncode}): {stderr}")
            if not raw_path.is_file() or raw_path.stat().st_size == 0:
                raise RecordingError("screencapture produced no video")
            time.sleep(0.25)
            raw_info = probe_video(raw_path)
            action_end_offset = script_end - recording_start
            delivery_duration = min(raw_info["duration"], action_end_offset + 1.0)
            log(
                f"Recorded raw video: {raw_info['width']}x{raw_info['height']} "
                f"{raw_info['duration']:.2f}s ({raw_info['size_bytes'] / 1e6:.1f} MB); "
                f"storyboard ended at {action_end_offset:.2f}s"
            )
            transcode(raw_path, final_path, delivery_duration, target_width=args.width)
            final_info = probe_video(final_path)
            log(
                f"Delivery MP4: {final_path} "
                f"{final_info['width']}x{final_info['height']} "
                f"{final_info['duration']:.2f}s ({final_info['size_bytes'] / 1e6:.1f} MB)"
            )
            if checkpoints:
                log("Verifying checkpoints against frames from the recorded MP4")
                verify_recorded_checkpoints(
                    final_path, final_info["duration"], checkpoints,
                    run_dir / "frames",
                    check_expectations=not args.skip_checkpoint_expectations,
                )
            manifest = {
                "storyboard": name,
                "title": storyboard.get("title", ""),
                "platform": "macos",
                "demo_data": demo_data,
                "created_at": utc_now(),
                "app": metadata,
                "window": actual,
                "recording_cap_seconds": max_duration,
                "recording_started_at": _dt.datetime.fromtimestamp(
                    time.time() - (time.monotonic() - recording_start), _dt.timezone.utc
                ).replace(microsecond=0).isoformat(),
                "action_end_offset_seconds": round(action_end_offset, 3),
                "delivery_duration_seconds": round(delivery_duration, 3),
                "checkpoints": checkpoints,
                "actions": result.actions,
                "raw": {
                    "path": str(raw_path), "sha256": sha256_file(raw_path), **raw_info,
                },
                "delivery": {
                    "path": str(final_path), "sha256": sha256_file(final_path),
                    **final_info,
                    "width_target": args.width,
                },
                "notes": [
                    *(
                        ["Demo data mode: fictional example.com messages and calendar fixture; no real account or network."]
                        if demo_data else []
                    ),
                    "macOS app window recording; not a physical iOS device recording.",
                    "No microphone audio is recorded; -an removes all audio streams.",
                    "Screencapture records cursor and click highlights (-C -k).",
                ],
            }
            write_json(manifest_path, manifest)
            log(f"Manifest: {manifest_path}")
            log(f"SHA-256: {manifest['delivery']['sha256']}")
            return 0
        except BaseException:
            if recorder is not None and recorder.poll() is None:
                recorder.terminate()
                try:
                    recorder.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    recorder.kill()
            log(f"Partial output kept for inspection: {run_dir}")
            raise
        finally:
            try:
                info = driver.request({"op": "appinfo", "bundle": BUNDLE_ID}, require_ok=False)
                if info.get("running"):
                    driver.request({"op": "quitapp", "bundle": BUNDLE_ID, "force": True}, require_ok=False)
            except Exception:  # noqa: BLE001 - cleanup must still restore user data
                pass
            isolation.restore()
            display_keep_awake.terminate()
            log(f"Total setup+run+transcode: {time.monotonic() - started_at:.1f}s")


def ios_guidance() -> int:
    devices = ios_device_records()
    usable = [device for device in devices if device["usable"]]
    log("iOS physical-device recording")
    log("Apple's Guideline 2.1 request requires a continuous recording on a physical")
    log("iPhone or iPad running CrispOffice 1.0 build 55, starting at the Home Screen.")
    log("A macOS recording, simulator recording or rendered screenshots are NOT a substitute.")
    if devices:
        log("Physical iOS devices reported by devicectl:")
        for device in devices:
            log(f"  {format_ios_device(device)}")
    else:
        log("No physical iOS device is currently seen by devicectl.")
    if not usable:
        log("No USABLE physical device: at least one must be unlocked, trusted and have a connected tunnel.")
    else:
        log(f"Usable physical device(s): {', '.join(device['name'] for device in usable)}")
    log("")
    log("Preparation completed on this host:")
    log("  - macOS storyboard runner, input driver and verification live in tools/review-recording/.")
    log("  - The device pass will reuse the same checkpoint/expect model:")
    log("    install build 55 via TestFlight, enable Developer Mode if a UI-test runner is used,")
    log("    start Control Center Screen Recording from the Home Screen, then run the device")
    log("    controller (XCUITest harness or supervised steps) and stop the recording.")
    log("  - Until a usable device is attached and that pass runs, physical-device recording attached: False.")
    return 0 if usable else 1


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    subparsers = parser.add_subparsers(dest="command", required=True)

    doctor_parser = subparsers.add_parser("doctor", help="check permissions, tools, app and devices")
    doctor_parser.add_argument("--app", default=str(DEFAULT_APP))
    doctor_parser.add_argument("--skip-capture-test", action="store_true")

    subparsers.add_parser("list", help="list storyboards")
    subparsers.add_parser("ios", help="show physical-device recording status (never records a simulator)")

    run_parser = subparsers.add_parser("run", help="rehearse or record a macOS storyboard")
    run_parser.add_argument("storyboard", help="storyboard name or path")
    run_parser.add_argument("--output", help="output directory (default: ~/Movies/CrispOfficeReviewRecordings/<name>-<UTC>)")
    run_parser.add_argument("--app", default=str(DEFAULT_APP), help="CrispOffice.app to launch")
    run_parser.add_argument("--rehearse", action="store_true", help="run without recording video; validates OCR/timing")
    run_parser.add_argument("--max-duration", type=float, help="recording cap in seconds (default: rehearsal time + buffer)")
    run_parser.add_argument("--duration-buffer", type=float, default=6.0, help="seconds added to rehearsal timing")
    run_parser.add_argument("--width", type=int, default=1920, help="delivery video width (default 1920)")
    run_parser.add_argument("--replace-running", action="store_true", help="quit an existing CrispOffice instance")
    run_parser.add_argument("--no-isolate-data", action="store_true", help="keep the live Studio settings/recent files")
    run_parser.add_argument("--skip-checkpoint-expectations", action="store_true", help="do not OCR-assert screens")
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        if args.command == "doctor":
            return doctor(Path(args.app).expanduser().resolve(), skip_capture=args.skip_capture_test)
        if args.command == "list":
            return list_storyboards()
        if args.command == "ios":
            return ios_guidance()
        if args.command == "run":
            return run_macos(args)
        raise RecordingError(f"Unknown command: {args.command}")
    except RecordingError as error:
        log(f"ERROR: {error}")
        return 2
    except KeyboardInterrupt:
        log("Interrupted")
        return 130


if __name__ == "__main__":
    sys.exit(main())
