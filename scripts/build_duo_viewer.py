#!/usr/bin/env python3
"""Bundle the Duo viewer with three.js into WebHostingTemplate/duo-viewer.js.

The public site has no runtime CDN. Rebuild after editing scripts/duo-viewer/:

    python3 scripts/build_duo_viewer.py
"""

from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SOURCE = REPO / "scripts" / "duo-viewer" / "viewer.js"
OUT = REPO / "WebHostingTemplate" / "duo-viewer.js"
WORKDIR = Path("/tmp/takt-duo-build")


def main() -> None:
    if not SOURCE.is_file():
        sys.exit(f"missing {SOURCE}")
    WORKDIR.mkdir(parents=True, exist_ok=True)
    npm = shutil.which("npm")
    if not npm:
        sys.exit("npm is required to bundle the Duo viewer")
    if not (WORKDIR / "node_modules" / "three").exists():
        subprocess.check_call([npm, "install", "three@0.186.0", "esbuild@0.25.9"], cwd=WORKDIR)
    bundled_source = WORKDIR / "viewer.js"
    shutil.copyfile(SOURCE, bundled_source)
    esbuild = WORKDIR / "node_modules" / ".bin" / "esbuild"
    subprocess.check_call(
        [
            str(esbuild),
            str(bundled_source),
            "--bundle",
            "--minify",
            "--format=iife",
            "--legal-comments=inline",
            f"--outfile={OUT}",
        ],
        cwd=WORKDIR,
    )
    print(f"wrote {OUT} ({OUT.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
