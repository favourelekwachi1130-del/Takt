#!/usr/bin/env python3
"""Checks for the Mac checkout doctor. Run from the repo root:

    python3 scripts/test_check_mac_checkout.py
"""

from __future__ import annotations

import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
SCRIPT = REPO_ROOT / "scripts" / "check_mac_checkout.py"


def run_doctor(repo: Path, *extra: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, str(SCRIPT), "--repo", str(repo), "--offline", *extra],
        check=False,
        capture_output=True,
        text=True,
    )


class MacCheckoutDoctorTests(unittest.TestCase):
    def test_current_checkout_is_ready_for_personal_team_debug(self) -> None:
        result = run_doctor(
            REPO_ROOT,
            "--canonical",
            "/tmp/takt-canonical-missing",
            "--desktop",
            "/tmp/takt-desktop-missing",
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Debug app uses personal entitlements.", result.stdout)
        self.assertIn("Release entitlements still include Associated Domains, iCloud, and App Groups.", result.stdout)
        self.assertIn("MagSafe capture still fails closed", result.stdout)
        self.assertIn("45X2FH2J64.com.presentationtimer.PresentationTimer", result.stdout)
        self.assertIn("open ", result.stdout)
        self.assertIn("PresentationTimer.xcodeproj", result.stdout)

    def test_desktop_copy_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            desktop = Path(raw) / "Desktop" / "Takt"
            shutil.copytree(
                REPO_ROOT,
                desktop,
                ignore=shutil.ignore_patterns(".git", "DerivedData", "build", "__pycache__"),
            )
            result = run_doctor(
                desktop,
                "--canonical",
                str(Path(raw) / "Takt"),
                "--desktop",
                str(desktop),
            )
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("Desktop copy", result.stdout)
            self.assertIn("git pull && python3 scripts/check_mac_checkout.py", result.stdout)

    def test_weakened_release_entitlements_fail_closed(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            checkout = Path(raw) / "Takt"
            shutil.copytree(
                REPO_ROOT,
                checkout,
                ignore=shutil.ignore_patterns(".git", "DerivedData", "build", "__pycache__"),
            )
            release = checkout / "PresentationTimer" / "PresentationTimer.entitlements"
            release.write_text(
                """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict/>
</plist>
""",
                encoding="utf-8",
            )
            result = run_doctor(
                checkout,
                "--canonical",
                str(checkout),
                "--desktop",
                str(Path(raw) / "Desktop" / "Takt"),
            )
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("Release entitlements were weakened", result.stdout)


if __name__ == "__main__":
    unittest.main()
