#!/usr/bin/env python3
"""Check a Mac Takt checkout before a device build.

    python3 scripts/check_mac_checkout.py
    python3 scripts/check_mac_checkout.py --offline

Prints whether this folder is safe to open in Xcode, whether Debug still uses
personal-team entitlements, whether Release entitlements stayed intact, and
whether AASA still names Team ID 45X2FH2J64. Ends with one next command.
"""

from __future__ import annotations

import argparse
import json
import os
import plistlib
import re
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path

TEAM_ID = "45X2FH2J64"
APP_ID = f"{TEAM_ID}.com.presentationtimer.PresentationTimer"
CANONICAL_CHECKOUT = Path("/Users/manny/Takt")
DESKTOP_CHECKOUT = Path("/Users/manny/Desktop/Takt")
AASA_URL = "https://takt-it.com/.well-known/apple-app-site-association"
DEBUG_APP_ENTITLEMENTS = "PresentationTimer/PresentationTimer.personal.entitlements"
DEBUG_WIDGET_ENTITLEMENTS = "TaktWidgetExtension/TaktWidgetExtension.personal.entitlements"
RELEASE_APP_ENTITLEMENTS = "PresentationTimer/PresentationTimer.entitlements"
RELEASE_WIDGET_ENTITLEMENTS = "TaktWidgetExtension/TaktWidgetExtension.entitlements"
PAID_APP_KEYS = (
    "com.apple.developer.associated-domains",
    "com.apple.developer.icloud-container-identifiers",
    "com.apple.developer.icloud-services",
    "com.apple.security.application-groups",
)
COMPARE_FILES = (
    "PresentationTimer.xcodeproj/project.pbxproj",
    "PresentationTimer/PresentationTimer.personal.entitlements",
    "PresentationTimer/PresentationTimer.entitlements",
    "TaktWidgetExtension/TaktWidgetExtension.personal.entitlements",
    "TaktWidgetExtension/TaktWidgetExtension.entitlements",
    "WebHostingTemplate/.well-known/apple-app-site-association",
)


class Report:
    def __init__(self) -> None:
        self.failures: list[str] = []
        self.warnings: list[str] = []
        self.notes: list[str] = []

    def fail(self, message: str) -> None:
        self.failures.append(message)

    def warn(self, message: str) -> None:
        self.warnings.append(message)

    def note(self, message: str) -> None:
        self.notes.append(message)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--repo", type=Path, default=None, help="Checkout to inspect (default: this repository)")
    parser.add_argument("--offline", action="store_true", help="Skip the live takt-it.com AASA check")
    parser.add_argument("--canonical", type=Path, default=CANONICAL_CHECKOUT)
    parser.add_argument("--desktop", type=Path, default=DESKTOP_CHECKOUT)
    return parser.parse_args()


def repo_root_from(start: Path) -> Path:
    current = start.resolve()
    for candidate in (current, *current.parents):
        if (candidate / "PresentationTimer.xcodeproj").is_dir() and (candidate / "WebHostingTemplate").is_dir():
            return candidate
    raise SystemExit(f"error: {start} is not a Takt checkout")


def read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def load_plist(path: Path) -> dict:
    with path.open("rb") as handle:
        payload = plistlib.load(handle)
    if not isinstance(payload, dict):
        raise ValueError(f"{path} is not a dictionary plist")
    return payload


def target_entitlements(pbxproj: str, target_marker: str, configuration: str) -> str | None:
    pattern = re.compile(
        rf"{re.escape(target_marker)}.*?name = {configuration};",
        re.DOTALL,
    )
    match = pattern.search(pbxproj)
    if not match:
        return None
    entitlements = re.search(r"CODE_SIGN_ENTITLEMENTS = ([^;]+);", match.group(0))
    return entitlements.group(1).strip() if entitlements else None


def git_head(repo: Path) -> str | None:
    try:
        result = subprocess.run(
            ["git", "-C", str(repo), "rev-parse", "--short", "HEAD"],
            check=False,
            capture_output=True,
            text=True,
        )
    except OSError:
        return None
    if result.returncode != 0:
        return None
    return result.stdout.strip() or None


def files_differ(left: Path, right: Path) -> list[str]:
    changed: list[str] = []
    for relative in COMPARE_FILES:
        left_file = left / relative
        right_file = right / relative
        if not left_file.is_file() or not right_file.is_file():
            changed.append(relative)
            continue
        if left_file.read_bytes() != right_file.read_bytes():
            changed.append(relative)
    return changed


def fetch_live_aasa() -> dict:
    request = urllib.request.Request(
        AASA_URL,
        headers={
            "Accept": "application/json",
            "User-Agent": "TaktCheckoutCheck/1.0",
        },
    )
    with urllib.request.urlopen(request, timeout=8) as response:
        content_type = response.headers.get("Content-Type", "")
        body = response.read()
        status = response.status
    if status != 200:
        raise RuntimeError(f"live AASA returned HTTP {status}")
    if "application/json" not in content_type:
        raise RuntimeError(f"live AASA content type is {content_type!r}")
    return json.loads(body.decode("utf-8"))


def inspect(repo: Path, *, canonical: Path, desktop: Path, live: bool) -> Report:
    report = Report()
    resolved = repo.resolve()
    report.note(f"Checkout: {resolved}")

    head = git_head(resolved)
    if head:
        report.note(f"Git HEAD: {head}")
    else:
        report.warn("This folder is not a readable git checkout.")

    desktop_resolved = desktop.expanduser()
    canonical_resolved = canonical.expanduser()
    desktop_real = desktop_resolved.resolve() if desktop_resolved.exists() else desktop_resolved
    canonical_real = canonical_resolved.resolve() if canonical_resolved.exists() else canonical_resolved
    if resolved == desktop_real:
        report.fail(
            "This is the Desktop copy. Signing failures already came from "
            f"{desktop}. Close it and use {canonical}."
        )
    elif "Desktop/Takt" in str(resolved):
        report.fail(
            "This path looks like the Desktop copy. Use /Users/manny/Takt so Xcode "
            "does not sign a stale project."
        )

    if canonical_resolved.exists() and desktop_resolved.exists():
        changed = files_differ(canonical_resolved, desktop_resolved)
        canonical_head = git_head(canonical_resolved)
        desktop_head = git_head(desktop_resolved)
        if changed or (canonical_head and desktop_head and canonical_head != desktop_head):
            report.warn(
                "Two Mac copies exist and they differ. Keep /Users/manny/Takt as the "
                "working copy. /Users/manny/Desktop/Takt previously caused signing failures."
            )
            if changed:
                report.note("Differing files: " + ", ".join(changed))
        else:
            report.warn(
                "Two Mac copies exist. Open only /Users/manny/Takt. Leave the Desktop copy closed."
            )
        if resolved not in {canonical_real, desktop_real}:
            report.warn(f"This checkout is neither {canonical} nor {desktop}.")
    elif desktop_resolved.exists() and not canonical_resolved.exists():
        report.fail(f"{desktop} exists and {canonical} does not. Move the working copy to {canonical}.")

    pbxproj_path = resolved / "PresentationTimer.xcodeproj" / "project.pbxproj"
    pbxproj = read_text(pbxproj_path)
    debug_app = target_entitlements(pbxproj, "G10000000000000000000003 /* Debug */", "Debug")
    debug_widget = target_entitlements(pbxproj, "G10000000000000000000007 /* Debug */", "Debug")
    release_app = target_entitlements(pbxproj, "G10000000000000000000004 /* Release */", "Release")
    release_widget = target_entitlements(pbxproj, "G10000000000000000000008 /* Release */", "Release")

    if debug_app != DEBUG_APP_ENTITLEMENTS:
        report.fail(f"Debug app entitlements are {debug_app!r}; personal-team installs need {DEBUG_APP_ENTITLEMENTS}.")
    else:
        report.note("Debug app uses personal entitlements.")
    if debug_widget != DEBUG_WIDGET_ENTITLEMENTS:
        report.fail(
            f"Debug widget entitlements are {debug_widget!r}; personal-team installs need {DEBUG_WIDGET_ENTITLEMENTS}."
        )
    else:
        report.note("Debug widget uses personal entitlements.")
    if release_app != RELEASE_APP_ENTITLEMENTS:
        report.fail(f"Release app entitlements are {release_app!r}; paid-team builds must keep {RELEASE_APP_ENTITLEMENTS}.")
    if release_widget != RELEASE_WIDGET_ENTITLEMENTS:
        report.fail(
            f"Release widget entitlements are {release_widget!r}; paid-team builds must keep {RELEASE_WIDGET_ENTITLEMENTS}."
        )

    if "defaultConfigurationName = Debug;" not in pbxproj:
        report.fail("The project default configuration is not Debug.")
    else:
        report.note("Project default configuration is Debug.")

    scheme = read_text(resolved / "PresentationTimer.xcodeproj/xcshareddata/xcschemes/PresentationTimer.xcscheme")
    if 'LaunchAction\n      buildConfiguration = "Debug"' not in scheme.replace("\r\n", "\n"):
        report.fail("The PresentationTimer scheme does not Run Debug.")
    else:
        report.note("PresentationTimer scheme Runs Debug and Archives Release.")

    personal_app = load_plist(resolved / DEBUG_APP_ENTITLEMENTS)
    personal_widget = load_plist(resolved / DEBUG_WIDGET_ENTITLEMENTS)
    if personal_app:
        report.fail("Debug app personal entitlements are not empty. Personal teams cannot provision those keys.")
    if personal_widget:
        report.fail("Debug widget personal entitlements are not empty. Personal teams cannot provision those keys.")

    release_app_plist = load_plist(resolved / RELEASE_APP_ENTITLEMENTS)
    missing = [key for key in PAID_APP_KEYS if key not in release_app_plist]
    if missing:
        report.fail("Release entitlements were weakened; missing " + ", ".join(missing) + ".")
    else:
        domains = release_app_plist.get("com.apple.developer.associated-domains", [])
        if "applinks:takt-it.com" not in domains or "applinks:www.takt-it.com" not in domains:
            report.fail("Release Associated Domains no longer include takt-it.com and www.takt-it.com.")
        else:
            report.note("Release entitlements still include Associated Domains, iCloud, and App Groups.")

    release_widget_plist = load_plist(resolved / RELEASE_WIDGET_ENTITLEMENTS)
    groups = release_widget_plist.get("com.apple.security.application-groups", [])
    if "group.com.presentationtimer.shared" not in groups:
        report.fail("Release widget entitlements lost the shared App Group.")

    mag_safe = read_text(resolved / "PresentationTimer/Services/TaktMagSafeListener.swift")
    if "connected && isCurrentInput" not in mag_safe:
        report.fail("MagSafe fail-closed check is missing from TaktMagSafeListener.captureAllowed.")
    else:
        report.note("MagSafe capture still fails closed unless the accessory is the current input.")

    aasa = json.loads(read_text(resolved / "WebHostingTemplate/.well-known/apple-app-site-association"))
    local_app_id = aasa["applinks"]["details"][0]["appID"]
    if local_app_id != APP_ID:
        report.fail(f"Local AASA appID is {local_app_id!r}; expected {APP_ID}.")
    else:
        report.note(f"Local AASA appID is {APP_ID}.")

    import_page = read_text(resolved / "WebHostingTemplate/import/index.html")
    if "APPSTORE_NUMERIC_ID" in import_page:
        report.note("APPSTORE_NUMERIC_ID is still a placeholder. Do not invent an App Store id.")
    if 'content="app-id=APPSTORE_NUMERIC_ID"' in import_page:
        report.fail("The public import page still advertises a placeholder Smart App Banner.")

    if live:
        try:
            live_aasa = fetch_live_aasa()
            live_app_id = live_aasa["applinks"]["details"][0]["appID"]
            if live_app_id != APP_ID:
                report.fail(f"Live AASA appID is {live_app_id!r}; expected {APP_ID}.")
            else:
                report.note(f"Live takt-it.com AASA appID is {APP_ID}.")
        except (urllib.error.URLError, TimeoutError, RuntimeError, json.JSONDecodeError, KeyError) as error:
            report.warn(f"Could not verify live AASA: {error}")

    report.note(
        "Personal Team 45X2FH2J64 can install Debug builds. Universal Links still need a paid Apple Developer team."
    )
    return report


def next_command(repo: Path, report: Report, canonical: Path, desktop: Path) -> str:
    resolved = repo.resolve()
    desktop_resolved = desktop.expanduser()
    canonical_resolved = canonical.expanduser()
    if report.failures and (
        resolved == desktop_resolved
        or "Desktop/Takt" in str(resolved)
        or (desktop_resolved.exists() and not canonical_resolved.exists())
    ):
        return f"cd {canonical} && git pull && python3 scripts/check_mac_checkout.py"
    if report.failures:
        root = canonical if canonical_resolved.exists() else resolved
        return f"cd {root} && git pull && python3 scripts/check_mac_checkout.py"
    project = (canonical_resolved if canonical_resolved.exists() else resolved) / "PresentationTimer.xcodeproj"
    return f"open {project}"


def print_report(report: Report, command: str) -> None:
    for note in report.notes:
        print(f"OK  {note}")
    for warning in report.warnings:
        print(f"WARN  {warning}")
    for failure in report.failures:
        print(f"FAIL  {failure}")
    print()
    if report.failures:
        print("This checkout is not ready to sign.")
    else:
        print("This checkout is ready for a personal-team Debug device build.")
        print("In Xcode, choose the personal team, keep the Debug scheme, and run on the iPhone.")
    print(f"Next: {command}")


def main() -> int:
    args = parse_args()
    start = args.repo if args.repo is not None else Path(__file__).resolve().parent.parent
    repo = repo_root_from(start)
    report = inspect(
        repo,
        canonical=args.canonical,
        desktop=args.desktop,
        live=not args.offline,
    )
    command = next_command(repo, report, args.canonical, args.desktop)
    print_report(report, command)
    return 1 if report.failures else 0


if __name__ == "__main__":
    sys.exit(main())
