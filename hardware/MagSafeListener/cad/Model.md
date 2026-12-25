# Takt MagSafe Listener EVT-0 — 3D model

This is the enclosure model for the locked EVT-0 puck. Send the STEP file with
the share pack. The accessory is still unbuilt.

## Files

| File | Use |
| --- | --- |
| [`Takt-MagSafe-Listener-EVT-0.step`](Takt-MagSafe-Listener-EVT-0.step) | Factory CAD. Open in Fusion, SolidWorks, FreeCAD, or Onshape. |
| [`Takt-MagSafe-Listener-EVT-0.stl`](Takt-MagSafe-Listener-EVT-0.stl) | Mesh for a dummy print or a viewer. |
| [`build_evt0.py`](build_evt0.py) | Rebuilds both files from the locked millimetre design. |
| [`previews/`](previews/) | Iso, top, and rear renders of the same model, plus matte colour finishes. The tangerine ring, mark, port rings, and finish pigments in those images are preview colour only. |

## What the model is

A solid enclosure at the locked envelope:

- Ø 92.0 mm × 24.0 mm, including the 0.40 mm proud pad
- Pad Ø 56.0 mm
- Recording-ring groove, OD 60.0 mm, width 1.20 mm
- Magnet pocket OD 54.10 / ID 46.00 under the pad
- Four Ø 1.20 mm microphone ports, 8.0 mm above the base
- USB-C opening on the rear centreline, 8.0 mm above the base
- Debossed three-bar mark on the pad

Coordinates: origin at the base centre, +Z up, −Y rear. Microphone ports are at
45°, 135°, 225°, and 315° so a port and the USB-C receptacle do not share a
side-wall station. 0° is +X.

## What the model is not

It is not a production mould, a PCB, a battery, or the magnet steel. The factory
still owns draft, wall thickness, bosses, and the internal stack. If a locked
outer dimension cannot be held, stop and ask.

## How to review

1. Open [`../share/Takt-MagSafe-Listener-EVT-0.html`](../share/Takt-MagSafe-Listener-EVT-0.html)
   and scroll to **3D model**. The three pictures are the same enclosure.
2. Open [`Takt-MagSafe-Listener-EVT-0.step`](Takt-MagSafe-Listener-EVT-0.step) in
   Fusion, Onshape, FreeCAD, or SolidWorks. Orbit it. Confirm the pad, the ring
   groove, the four side ports, the rear USB-C opening, and the pad mark.
3. Measure the envelope: Ø 92.0 mm and 24.0 mm tall, including the 0.40 mm pad.
4. Use the STL only for a viewer or a dummy print. Send the STEP to the factory.

## Rebuild

```bash
python3 -m pip install cadquery
python3 hardware/MagSafeListener/cad/build_evt0.py
```

The builder checks the bounding box, the four ports, the USB-C opening, the
ring groove, the magnet pocket, and the pad mark before it writes the files.
