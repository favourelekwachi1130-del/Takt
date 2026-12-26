#!/usr/bin/env python3
"""Prepare the iPhone Duo fold model for the public site.

The viewer code is MIT. The Star White USDZ and body textures belong to Apple
and are downloaded from Apple’s public product page. Lock-screen and launcher
images are not fetched; Takt’s own captures are painted onto the displays.

    python3 -m pip install usd-core
    python3 scripts/prepare_duo_assets.py
"""

from pathlib import Path
from urllib.request import urlretrieve
from zipfile import ZipFile

from pxr import Sdf, Usd

REPO = Path(__file__).resolve().parent.parent
ASSETS = REPO / "WebHostingTemplate" / "duo" / "assets"
TEXTURES = ASSETS / "textures"
MODEL = ASSETS / "iPhone_Duo_Star_White.usdz"
MODEL_URL = (
    "https://www.apple.com/105/media/us/iphone-duo/2026/"
    "9305e4b9-72d9-4c05-9381-b572adadd5e5/ar/"
    "iPhone_Duo_e-sim_Star-White_Variant.usdz"
)


def main() -> None:
    TEXTURES.mkdir(parents=True, exist_ok=True)
    if not MODEL.exists():
        print("Downloading the Apple reference model...", flush=True)
        urlretrieve(MODEL_URL, MODEL)

    with ZipFile(MODEL) as archive:
        for name in archive.namelist():
            if Path(name).suffix.lower() in {".png", ".jpg", ".jpeg", ".avif"}:
                (TEXTURES / Path(name).name).write_bytes(archive.read(name))

    print("Preparing the unfolded pose...", flush=True)
    stage = Usd.Stage.Open(str(MODEL))
    stage.GetDefaultPrim().GetVariantSet("Pose").SetVariantSelection("Landscape")
    flattened = Usd.Stage.Open(stage.Flatten())
    for prim in flattened.Traverse():
        for attribute in prim.GetAttributes():
            value = attribute.Get()
            if isinstance(value, Sdf.AssetPath) and value.path:
                filename = Path(value.path.split("[")[-1].rstrip("]")).name
                attribute.Set(Sdf.AssetPath(f"textures/{filename}"))
    flattened.GetRootLayer().Export(str(ASSETS / "iPhone_Duo_Render.usdc"))
    MODEL.unlink(missing_ok=True)
    print(f"Assets ready in {ASSETS}")


if __name__ == "__main__":
    main()
