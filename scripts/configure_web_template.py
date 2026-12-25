#!/usr/bin/env python3
"""Build a deploy-ready copy of WebHostingTemplate/ for takt-it.com.

Fills remaining placeholders the raw template ships with:

  TEAM_ID              in .well-known/apple-app-site-association, if still present
  APPSTORE_NUMERIC_ID  in import/index.html

Example:
  python3 scripts/configure_web_template.py \
      --team-id ABCDE12345 --appstore-id 1234567890 --zip

Then upload the output folder (or the zip) to Cloudflare —
see docs/CLOUDFLARE-PAGES.txt. Deploy notes stay out of WebHostingTemplate
so they are not published with the public site.
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import sys
import zipfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
TEMPLATE = REPO_ROOT / "WebHostingTemplate"

TEAM_ID_PLACEHOLDER = "TEAM_ID"
APPSTORE_ID_PLACEHOLDER = "APPSTORE_NUMERIC_ID"

TEAM_ID_RE = re.compile(r"^[A-Z0-9]{10}$")
APPSTORE_ID_RE = re.compile(r"^[0-9]{6,12}$")


def parse_args() -> argparse.Namespace:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--team-id", required=True, help="Apple Developer Team ID (10 chars, e.g. ABCDE12345)")
    p.add_argument("--appstore-id", required=True, help="Numeric App Store app id from App Store Connect")
    p.add_argument(
        "--output",
        type=Path,
        default=REPO_ROOT / "build" / "takt-web",
        help="Output folder (default: build/takt-web). Recreated if it exists.",
    )
    p.add_argument("--zip", action="store_true", help="Also write <output>.zip with files at the zip root (Cloudflare upload format)")
    return p.parse_args()


def normalized_team_id(raw: str) -> str:
    team_id = raw.strip().upper()
    if not TEAM_ID_RE.match(team_id):
        sys.exit(f"error: --team-id must be 10 uppercase letters/digits (got {raw!r}). Find it at developer.apple.com → Membership.")
    return team_id


def normalized_appstore_id(raw: str) -> str:
    app_id = raw.strip()
    if not APPSTORE_ID_RE.match(app_id):
        sys.exit(f"error: --appstore-id must be the numeric App Store id (got {raw!r}). App Store Connect → App Information → Apple ID.")
    return app_id


def copy_template(output: Path) -> None:
    if output.exists():
        shutil.rmtree(output)
    shutil.copytree(TEMPLATE, output)


def substitute(path: Path, placeholder: str, value: str, *, required: bool = True) -> None:
    text = path.read_text(encoding="utf-8")
    if placeholder not in text:
        if required:
            sys.exit(f"error: placeholder {placeholder} not found in {path} — was the template already edited?")
        return
    text = text.replace(placeholder, value)
    # Drop the editor-facing instruction comment once it no longer applies.
    text = re.sub(r"[ \t]*<!-- Replace [^\n]*?-->\n?", "", text)
    path.write_text(text, encoding="utf-8")


def install_smart_banner(path: Path, appstore_id: str) -> None:
    text = path.read_text(encoding="utf-8")
    banner = f'  <meta name="apple-itunes-app" content="app-id={appstore_id}" />\n'
    if 'name="apple-itunes-app"' in text:
        text = re.sub(
            r'[ \t]*<meta name="apple-itunes-app" content="app-id=[^"]+" />\n?',
            banner,
            text,
            count=1,
        )
    else:
        needle = '  <link rel="icon" href="/favicon.svg" type="image/svg+xml" />\n'
        if needle not in text:
            sys.exit(f"error: could not place the Smart App Banner in {path}")
        text = text.replace(needle, banner + needle, 1)
    path.write_text(text, encoding="utf-8")


def verify(output: Path, team_id: str) -> None:
    aasa_path = output / ".well-known" / "apple-app-site-association"
    aasa = json.loads(aasa_path.read_text(encoding="utf-8"))
    app_id = aasa["applinks"]["details"][0]["appID"]
    if not app_id.startswith(f"{team_id}."):
        sys.exit(f"error: AASA appID looks wrong after substitution: {app_id!r}")

    leftovers = []
    for path in output.rglob("*"):
        if not path.is_file():
            continue
        text = path.read_text(encoding="utf-8", errors="ignore")
        if TEAM_ID_PLACEHOLDER in text or APPSTORE_ID_PLACEHOLDER in text:
            leftovers.append(path)
    if leftovers:
        names = ", ".join(str(p.relative_to(output)) for p in leftovers)
        sys.exit(f"error: unreplaced placeholders remain in: {names}")


def make_zip(output: Path) -> Path:
    zip_path = output.with_suffix(".zip")
    if zip_path.exists():
        zip_path.unlink()
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as zf:
        for path in sorted(output.rglob("*")):
            if path.is_file():
                zf.write(path, path.relative_to(output))
    return zip_path


def main() -> None:
    args = parse_args()
    team_id = normalized_team_id(args.team_id)
    appstore_id = normalized_appstore_id(args.appstore_id)
    output = args.output

    copy_template(output)
    substitute(
        output / ".well-known" / "apple-app-site-association",
        TEAM_ID_PLACEHOLDER,
        team_id,
        required=False,
    )
    for html in output.rglob("*.html"):
        text = html.read_text(encoding="utf-8")
        if APPSTORE_ID_PLACEHOLDER in text:
            substitute(html, APPSTORE_ID_PLACEHOLDER, appstore_id)
    install_smart_banner(output / "import" / "index.html", appstore_id)
    verify(output, team_id)

    print(f"Wrote configured site to {output}")
    if args.zip:
        print(f"Wrote Cloudflare upload archive to {make_zip(output)}")

    print(
        "\nNext steps:\n"
        "  1. Deploy the folder (or zip) per docs/CLOUDFLARE-PAGES.txt.\n"
        "  2. Verify: curl -sI https://takt-it.com/.well-known/apple-app-site-association\n"
        "     → expect HTTP 200 and content-type: application/json\n"
        "  3. Open https://takt-it.com/ and https://takt-it.com/import/ and check the App Store button."
    )


if __name__ == "__main__":
    main()
