# Takt Duo viewer

This folder vendors [watreesir/duo-web-simulator](https://github.com/watreesir/duo-web-simulator)
(MIT) and adapts it for the Takt public site.

The original project is a seven-pose foldable viewer with generated screen art,
finish swatches, a fold slider, orbit controls, and PNG export. Takt keeps the
procedural phone and hinge, then limits the page to Talks on iPhone Duo:

- Closed outer display
- Open inner display
- Book pose, hinge vertical
- Laptop pose, hinge horizontal

The published bundle is `WebHostingTemplate/duo-viewer.js`. Rebuild it from the
repo root with:

```sh
python3 scripts/build_duo_viewer.py
```

The CSS fold stage on the Duo section remains the fallback when WebGL is
unavailable. Screen content is the existing dark Takt Talks captures. Light Duo
captures are not invented.
