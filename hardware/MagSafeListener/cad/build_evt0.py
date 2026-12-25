#!/usr/bin/env python3
"""Build the Takt MagSafe Listener EVT-0 enclosure from the locked millimetre design.

Exports STEP for the factory and STL for viewing or a dummy print.
This is an enclosure model. It is not a production mould and it does not
include the PCB, cell, or magnet steel.

Coordinates: origin at the base centre, +Z up, −Y rear. USB-C sits on the
rear centreline. Microphone ports are clocked 45° off that axis so a port
and the receptacle do not share a side-wall station.
"""

from __future__ import annotations

import math
from pathlib import Path

import cadquery as cq

OUT = Path(__file__).resolve().parent

# Locked EVT-0 envelope. Keep these in step with PrototypeDesign.md.
OUTER_D = 92.0
HEIGHT = 24.0
PAD_D = 56.0
PAD_PROUD = 0.40
RING_OD = 60.0
RING_WIDTH = 1.20
RING_DEPTH = 0.40
EDGE_R = 2.0
MIC_D = 1.20
MIC_Z = 8.0
MIC_DEPTH = 4.0
MIC_ANGLES = (45, 135, 225, 315)
USB_W = 9.10
USB_H = 3.30
USB_Z = 8.0
USB_DEPTH = 7.0
MAGNET_OD = 54.10
MAGNET_ID = 46.00
MAGNET_DEPTH = 1.20
MARK_DEPTH = 0.35

BODY_H = HEIGHT - PAD_PROUD
OUTER_R = OUTER_D / 2
PAD_R = PAD_D / 2
RING_OUTER_R = RING_OD / 2
RING_INNER_R = RING_OUTER_R - RING_WIDTH


def body() -> cq.Workplane:
    solid = cq.Workplane("XY").circle(OUTER_R).extrude(BODY_H)
    return solid.edges("%CIRCLE").fillet(EDGE_R)


def pad() -> cq.Workplane:
    return (
        cq.Workplane("XY")
        .workplane(offset=BODY_H)
        .circle(PAD_R)
        .extrude(PAD_PROUD)
    )


def ring_groove() -> cq.Workplane:
    return (
        cq.Workplane("XY")
        .workplane(offset=BODY_H - RING_DEPTH)
        .circle(RING_OUTER_R)
        .circle(RING_INNER_R)
        .extrude(RING_DEPTH + 0.05)
    )


def ring_insert() -> cq.Workplane:
    """Preview-only tangerine diffuser. Not part of the factory STEP."""
    return (
        cq.Workplane("XY")
        .workplane(offset=BODY_H - RING_DEPTH)
        .circle(RING_OUTER_R - 0.05)
        .circle(RING_INNER_R + 0.05)
        .extrude(RING_DEPTH - 0.05)
    )


def magnet_pocket() -> cq.Workplane:
    return (
        cq.Workplane("XY")
        .workplane(offset=BODY_H - MAGNET_DEPTH)
        .circle(MAGNET_OD / 2)
        .circle(MAGNET_ID / 2)
        .extrude(MAGNET_DEPTH + 0.02)
    )


def mic_markers() -> cq.Workplane:
    """Preview-only rings so the Ø 1.20 mm ports read at page size."""
    markers = None
    for angle in MIC_ANGLES:
        rad = math.radians(angle)
        x = math.cos(rad) * (OUTER_R + 0.05)
        y = math.sin(rad) * (OUTER_R + 0.05)
        ring = (
            cq.Workplane("YZ")
            .circle(1.35)
            .circle(0.70)
            .extrude(0.18)
            .rotate((0, 0, 0), (0, 0, 1), angle)
            .translate((x, y, MIC_Z))
        )
        markers = ring if markers is None else markers.union(ring)
    return markers


def mic_cuts() -> cq.Workplane:
    cuts = None
    for angle in MIC_ANGLES:
        rad = math.radians(angle)
        x = math.cos(rad) * OUTER_R
        y = math.sin(rad) * OUTER_R
        inward = (
            cq.Workplane("YZ")
            .circle(MIC_D / 2)
            .extrude(-MIC_DEPTH)
            .rotate((0, 0, 0), (0, 0, 1), angle)
            .translate((x, y, MIC_Z))
        )
        cuts = inward if cuts is None else cuts.union(inward)
    return cuts


def usb_cut() -> cq.Workplane:
    # Rear centre, facing −Y. Rounded ends match a USB-C receptacle opening.
    cut = (
        cq.Workplane("XY")
        .box(USB_W, USB_DEPTH, USB_H, centered=(True, False, True))
        .translate((0, -OUTER_R, USB_Z))
    )
    return cut.edges("|Y").fillet(USB_H / 2 - 0.15)


def mark_preview() -> cq.Workplane:
    """Preview-only darker bars so the low-contrast deboss reads in a render."""
    bars = (
        (0.0, 4.2, 18.0),
        (0.0, 0.0, 12.0),
        (0.0, -4.2, 7.0),
    )
    cuts = None
    for x, y, length in bars:
        bar = (
            cq.Workplane("XY")
            .workplane(offset=HEIGHT - MARK_DEPTH)
            .center(x, y)
            .slot2D(length - 0.3, 1.9)
            .extrude(0.08)
        )
        cuts = bar if cuts is None else cuts.union(bar)
    return cuts


def mark_cuts() -> cq.Workplane:
    bars = (
        (0.0, 4.2, 18.0),
        (0.0, 0.0, 12.0),
        (0.0, -4.2, 7.0),
    )
    cuts = None
    for x, y, length in bars:
        bar = (
            cq.Workplane("XY")
            .workplane(offset=HEIGHT - MARK_DEPTH)
            .center(x, y)
            .slot2D(length, 2.2)
            .extrude(MARK_DEPTH + 0.05)
        )
        cuts = bar if cuts is None else cuts.union(bar)
    return cuts


def enclosure() -> cq.Workplane:
    solid = body().cut(ring_groove()).cut(magnet_pocket()).union(pad())
    solid = solid.cut(mic_cuts())
    solid = solid.cut(usb_cut())
    solid = solid.cut(mark_cuts())
    return solid


def _inside(solid: cq.Shape, x: float, y: float, z: float) -> bool:
    return solid.isInside((x, y, z), 1e-4)


def verify(model: cq.Workplane) -> None:
    solid = model.val()
    bb = solid.BoundingBox()
    checks = {
        "outer diameter": abs(bb.xlen - OUTER_D) < 0.25 and abs(bb.ylen - OUTER_D) < 0.25,
        "height": abs(bb.zmax - HEIGHT) < 0.15 and abs(bb.zmin) < 0.15,
        "usb rear open": not _inside(solid, 0.0, -OUTER_R + 2.0, USB_Z),
        "front wall closed": _inside(solid, 0.0, OUTER_R - 2.0, USB_Z),
        "mark deboss": not _inside(solid, 0.0, 0.0, HEIGHT - 0.1),
        "pad surface": _inside(solid, 0.0, 18.0, HEIGHT - 0.1),
        "ring groove": not _inside(solid, 0.0, (RING_OUTER_R + RING_INNER_R) / 2, BODY_H - 0.1),
        "magnet pocket": not _inside(solid, 0.0, (MAGNET_OD + MAGNET_ID) / 4, BODY_H - 0.4),
        "magnet centre": _inside(solid, 0.0, 0.0, BODY_H - 0.4),
    }
    for angle in MIC_ANGLES:
        rad = math.radians(angle)
        r = OUTER_R - 1.5
        checks[f"mic {angle}"] = not _inside(
            solid, math.cos(rad) * r, math.sin(rad) * r, MIC_Z
        )
    for angle in (0, 90, 180):
        rad = math.radians(angle)
        r = OUTER_R - 1.5
        checks[f"wall {angle} closed"] = _inside(
            solid, math.cos(rad) * r, math.sin(rad) * r, MIC_Z
        )
    failed = [name for name, ok in checks.items() if not ok]
    if failed:
        raise SystemExit("EVT-0 model failed checks: " + ", ".join(failed))


def main() -> None:
    model = enclosure()
    verify(model)
    step = OUT / "Takt-MagSafe-Listener-EVT-0.step"
    stl = OUT / "Takt-MagSafe-Listener-EVT-0.stl"
    cq.exporters.export(model, str(step))
    cq.exporters.export(model, str(stl))
    bb = model.val().BoundingBox()
    print(f"wrote {step.name} and {stl.name}")
    print(
        f"bbox mm: x {bb.xlen:.2f} y {bb.ylen:.2f} z {bb.zlen:.2f} "
        f"zmin {bb.zmin:.2f} zmax {bb.zmax:.2f}"
    )


if __name__ == "__main__":
    main()
