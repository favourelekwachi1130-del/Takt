#!/usr/bin/env python3
"""Rebuild the Takt Duo viewer bundle from vendor/duo-web-simulator."""

from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
VENDOR = REPO_ROOT / "vendor" / "duo-web-simulator"
BUNDLE = REPO_ROOT / "WebHostingTemplate" / "duo-viewer.js"


def run(command: list[str]) -> None:
    subprocess.run(command, cwd=VENDOR, check=True)


def main() -> None:
    if not (VENDOR / "package.json").is_file():
        raise SystemExit(f"missing vendor project: {VENDOR}")
    npm = shutil.which("npm")
    if npm is None:
        raise SystemExit("npm is required to rebuild duo-viewer.js")
    lock = VENDOR / "package-lock.json"
    run([npm, "ci" if lock.is_file() else "install"])
    run([npm, "run", "build"])
    if not BUNDLE.is_file():
        raise SystemExit(f"build did not write {BUNDLE}")
    print(f"wrote {BUNDLE.relative_to(REPO_ROOT)}")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)
