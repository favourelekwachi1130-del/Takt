# Takt Duo viewer

This folder vendors [watreesir/duo-web-simulator](https://github.com/watreesir/duo-web-simulator)
(MIT). The phone body, hinge, cameras, materials, and fold come from that
project's renderer.

Takt replaces only the screen images with existing Talks captures:

- Closed outer display: `/screens/duo-outer.png`
- Open inner display and book pose: `/screens/duo-open.png`
- Laptop pose: `/screens/duo-talk.png`

The published bundle is `WebHostingTemplate/duo-viewer.js`. Rebuild it from the
repo root with:

```sh
python3 scripts/build_duo_viewer.py
```

The CSS fold stage on the Duo section remains the fallback when WebGL is
unavailable. Light Duo captures are not invented. Finish pickers, PNG export,
and the original sample art stay off the public page.
