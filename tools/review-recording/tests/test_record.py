"""Regression tests for the CrispOffice review recording harness.

Run from the repository root:

    python3 -m unittest discover -s tools/review-recording/tests -v
"""

from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path

TOOL_DIR = Path(__file__).resolve().parents[1]
if str(TOOL_DIR) not in sys.path:
    sys.path.insert(0, str(TOOL_DIR))

import record  # noqa: E402


class StoryboardTests(unittest.TestCase):
    def test_macos_storyboard_is_valid_and_uses_bundled_samples(self) -> None:
        name, storyboard = record.load_storyboard("macos_app_review")
        self.assertEqual(name, "macos_app_review")
        self.assertEqual(storyboard["platform"], "macos")
        self.assertEqual(storyboard["bundle"], record.BUNDLE_ID)
        checkpoints = {
            step["name"] for step in storyboard["steps"] if step["op"] == "checkpoint"
        }
        for expected in (
            "home_sample_document",
            "document_edited",
            "save_as_dialog",
            "workbook",
            "formula_recalculated",
            "slide_edited",
            "pdf_page_two",
            "downloads",
            "about_source_privacy",
            "licences",
            "return_to_documents",
        ):
            self.assertIn(expected, checkpoints)
        self.assertGreater(record.planned_duration(storyboard), 30)

    def test_storyboard_copy_has_no_forbidden_account_or_vendor_wording(self) -> None:
        payload = json.dumps(record.load_storyboard("macos_app_review")[1]).casefold()
        self.assertNotIn("crispoffice account", payload)
        self.assertNotIn("microsoft office", payload)

    def test_people_demo_storyboard_is_labeled_as_demo_data(self) -> None:
        name, storyboard = record.load_storyboard("macos_people_demo")
        self.assertEqual(name, "macos_people_demo")
        self.assertIs(storyboard["demo_data"], True)
        steps = storyboard["steps"]
        checkpoints = {step["name"] for step in steps if step["op"] == "checkpoint"}
        self.assertTrue({"mail_inbox", "mail_message", "calendar_agenda", "calendar_grid"} <= checkpoints)
        payload = json.dumps(storyboard).casefold()
        self.assertNotIn("crispoffice account", payload)
        self.assertNotIn("microsoft office", payload)

    def test_storyboard_rejects_ios_platform_and_bad_points(self) -> None:
        with self.assertRaises(record.RecordingError):
            record.validate_storyboard({"platform": "ios", "window": {}, "steps": [{"op": "wait", "seconds": 1}]})
        with self.assertRaises(record.RecordingError):
            record.validate_storyboard({
                "platform": "macos",
                "window": {"fill": "points", "x": 0, "y": 30, "w": 100, "h": 100},
                "steps": [{"op": "click", "at": ["bad", 2]}],
            })
        with self.assertRaises(record.RecordingError):
            record.validate_storyboard({
                "platform": "macos",
                "window": {"fill": "points", "x": 0, "y": 30, "w": 100, "h": 100},
                "demo_data": "yes",
                "steps": [{"op": "wait", "seconds": 1}],
            })


class HelperTests(unittest.TestCase):
    def test_normalize_text_collapses_whitespace_and_punctuation(self) -> None:
        self.assertEqual(record.normalize_text("  Save\u00a0As:\n\u201cCrispOffice\u201d \u2014 OK "),
                         'save as: "crispoffice" - ok')

    def test_resolve_window_spec_points_and_visible(self) -> None:
        displays = [{"frame": {"x": 0, "y": 0, "w": 1440, "h": 900},
                     "visible": {"x": 0, "y": 30, "w": 1440, "h": 815}}]
        self.assertEqual(
            record.resolve_window_spec({"fill": "points", "x": 0, "y": 30, "w": 1360, "h": 767}, displays),
            {"x": 0, "y": 30, "w": 1360, "h": 767},
        )
        self.assertEqual(
            record.resolve_window_spec({"fill": "visible"}, displays),
            {"x": 0, "y": 30, "w": 1440, "h": 815},
        )
        with self.assertRaises(record.RecordingError):
            record.resolve_window_spec({"fill": "visible", "display": 2}, displays)


class IOSDeviceTests(unittest.TestCase):
    SAMPLE = {
        "result": {
            "devices": [
                {
                    "identifier": "ipad-id",
                    "deviceProperties": {"name": "iPad (3)", "osVersionNumber": "26.3.1 (a)"},
                    "connectionProperties": {
                        "pairingState": "paired",
                        "tunnelState": "disconnected",
                        "transportType": "localNetwork",
                    },
                    "hardwareProperties": {
                        "platform": "iOS",
                        "marketingName": "iPad Air (3rd generation)",
                    },
                },
                {
                    "identifier": "iphone-id",
                    "deviceProperties": {"name": "iPhoneKE", "osVersionNumber": "27.2.1"},
                    "connectionProperties": {"pairingState": "paired", "tunnelState": "unavailable"},
                    "hardwareProperties": {"platform": "iOS", "marketingName": "iPhone 13 mini"},
                },
                {
                    "identifier": "ready-id",
                    "deviceProperties": {"name": "Test iPhone", "osVersionNumber": "26.0"},
                    "connectionProperties": {"pairingState": "paired", "tunnelState": "connected"},
                    "hardwareProperties": {"platform": "iOS", "marketingName": "iPhone 16"},
                },
                {
                    "identifier": "mac-id",
                    "deviceProperties": {"name": "Mac"},
                    "connectionProperties": {"tunnelState": "connected"},
                    "hardwareProperties": {"platform": "macOS"},
                },
            ]
        }
    }

    def test_paired_but_disconnected_device_is_not_usable(self) -> None:
        devices = record._device_records_from_devicectl(self.SAMPLE)
        self.assertEqual([device["name"] for device in devices], ["iPad (3)", "iPhoneKE", "Test iPhone"])
        by_name = {device["name"]: device for device in devices}
        self.assertFalse(by_name["iPad (3)"]["usable"])
        self.assertFalse(by_name["iPhoneKE"]["usable"])
        self.assertTrue(by_name["Test iPhone"]["usable"])
        self.assertIn("NOT USABLE", record.format_ios_device(by_name["iPad (3)"]))
        self.assertIn("USABLE", record.format_ios_device(by_name["Test iPhone"]))

    def test_payload_without_devices_is_empty(self) -> None:
        self.assertEqual(record._device_records_from_devicectl({}), [])


if __name__ == "__main__":
    unittest.main()
