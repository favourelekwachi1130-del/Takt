# Takt MagSafe Listener — EVT-0 prototype design

Revision A. Units: millimetres unless noted. This is the locked design for the
first factory prototype. A later revision may change a dimension only by editing
this file and the drawings together.

## 1. Product

Takt MagSafe Listener is a desk puck for a meeting table. The iPhone rests on the
magnetic pad. Four far-field microphones hear the room. A tangerine ring is lit
while the puck is streaming audio. Audio reaches the iPhone over USB-C.

MagSafe is the snap and alignment. MagSafe does not carry microphone audio.

| Item | Locked value |
| --- | --- |
| Product name | Takt MagSafe Listener |
| Prototype stage | EVT-0 |
| Quantity | 5 working units |
| Use | Consented meeting capture with the Takt iPhone app |
| Host | USB-C iPhone running Takt |
| Audio link | USB-C, USB Audio Class 2.0 |
| USB product string | `Takt MagSafe Listener` |
| USB manufacturer string | `Takt` |

## 2. Industrial design

The object is one quiet cylinder with one accent: the recording ring. The
mechanical design stays the same. Colour is a matte finish on that same puck.

The latest finish names follow the current iPhone 18 Pro, iPhone 18 Pro Max, and
iPhone Duo colours published by Apple. They are Takt finish names. They are not
an Apple or ZAGG partnership, and they are not Apple colour standards.

| Model | Matte body | Source colour |
| --- | --- | --- |
| Black | Matte | iPhone 18 Pro and iPhone 18 Pro Max, Black |
| Silver | Matte | iPhone 18 Pro and iPhone 18 Pro Max, Silver |
| Glacier | Matte | iPhone 18 Pro and iPhone 18 Pro Max, Glacier |
| Burgundy | Matte | iPhone 18 Pro and iPhone 18 Pro Max, Burgundy |
| Night Sky | Matte | iPhone Duo, Night Sky |
| Star White | Matte | iPhone Duo, Star White |

Every model uses a matte body, a matching matte pad, and a matching matte base.
The recording ring stays tangerine. Preview pigments in the renders are
approximate only.

| Surface | Finish |
| --- | --- |
| Body | PC/ABS, matte, one of the six finishes above |
| MagSafe pad | Fine silicone, same matte colour family as the body, centred |
| Recording ring | Diffused tangerine `#FA8514`, 1.2 mm wide, around the pad |
| Base | Silicone ring, same matte colour family as the body, full contact with the table |
| Mark | Takt three-bar mark, debossed, centred on the pad, low contrast |
| Legend | `Takt` on the underside only |

EVT-0 remains five working units. The factory may finish those units in any of
the six matte colours. Graphite `#3A3A3C` remains an acceptable EVT-0 stand-in
if a colour match is not ready.

No speaker grille cloth, no RGB, no extra logos, no speech-SDK names.

The iPhone lies face-up on the pad so the room can see the screen and the
recording ring at the same time.

## 3. Envelope

| Feature | Dimension | Tolerance |
| --- | --- | --- |
| Outer diameter | 92.0 | ±0.20 |
| Height, including pad and base | 24.0 | ±0.20 |

The locked height is 24.0 mm, including the pad and base. That is about the
24.26 mm diameter of a United States quarter, from the U.S. Mint coin
specifications. The comparison is approximate: the puck is 0.26 mm shorter than
the coin is wide.
| MagSafe pad diameter | 56.0 | ±0.15 |
| Pad proud of body | 0.40 | ±0.05 |
| Recording ring width | 1.20 | ±0.10 |
| Recording ring outer diameter | 60.0 | ±0.15 |
| Corner / edge radius | 2.0 | ±0.20 |
| Mass | 110–150 g | — |

Drawings: [`drawings/01-general-arrangement.svg`](drawings/01-general-arrangement.svg),
[`drawings/02-top.svg`](drawings/02-top.svg),
[`drawings/03-side.svg`](drawings/03-side.svg),
[`drawings/05-matte-finishes.svg`](drawings/05-matte-finishes.svg).

3D enclosure: [`cad/Takt-MagSafe-Listener-EVT-0.step`](cad/Takt-MagSafe-Listener-EVT-0.step).
How to open and rebuild it: [`cad/Model.md`](cad/Model.md).

## 4. Magnets and phone alignment

The pad uses a MagSafe accessory magnet ring so a MagSafe-capable iPhone
self-aligns.

| Feature | Requirement |
| --- | --- |
| Array | Magnet ring, Apple Accessory Design Guidelines §41.2, Figure 41-7 |
| Outer diameter | 54.10 |
| Inner diameter | 46.00 |
| Magnet grade | N48H NdFeB, NiCuNi or equivalent |
| Surface flux | ≤ 0.215 T at the product surface |
| Centre | Magnet centre within ±0.30 of pad centre |
| Hold | iPhone stays seated when the puck is lifted by the phone and tilted 30° |

EVT-0 does not charge the iPhone and does not include a MagSafe NFC animation
chip. Retail use of MagSafe marks needs a separate licensing review.

## 5. Microphones

| Feature | Requirement |
| --- | --- |
| Count | 4 |
| Type | Far-field MEMS, PDM or analog |
| Placement | 90° spacing on the side wall, 8.0 mm above the base, clocked at 45°, 135°, 225°, and 315° so no port shares the USB-C rear station |
| Port | Ø 1.20 acoustic hole, hydrophobic mesh behind the wall |
| Axis | Port centre on a Ø 92.0 circle, facing outward |
| Mix | On-puck mix to one mono channel before USB |

The phone covers the pad, so the microphones live on the rim and hear the table.

## 6. Recording light

| State | Ring |
| --- | --- |
| USB audio streaming | Tangerine, steady, visible from 3 m in a lit room |
| Idle, charging only, or unplugged | Off |
| Fault / empty battery | Off |

EVT-0 has no control channel from the Takt app. The ring follows USB streaming.
That is the prototype stand-in for “light on while capturing.” A later revision
may follow Takt capture state directly.

There is no mute switch on EVT-0. Capture starts and stops in Takt.

## 7. Power

| Feature | Requirement |
| --- | --- |
| Cell | Protected Li-ion or LiPo, 3.7 V, 800–1200 mAh |
| Protection | Over-charge, over-discharge, short circuit |
| Charge port | The same USB-C receptacle used for audio |
| Runtime target | ≥ 4 h streaming |
| Charge time target | ≤ 2.5 h from empty |
| Indicator | Ring stays dark while charging unless streaming |

The puck must stream from its own battery. It must not depend on the iPhone as
its only power source.

## 8. USB-C and firmware identity

| Feature | Requirement |
| --- | --- |
| Receptacle | USB-C, rear centre, 8.0 mm above the base. Rear is the 270° station. Microphone ports sit 45° off that axis. |
| Cable in the kit | USB-C to USB-C, 300 mm, graphite |
| Class | USB Audio Class 2.0, class-compliant, no custom driver |
| Sample format | 48 kHz, 16-bit or 24-bit, mono |
| Product string | `Takt MagSafe Listener` |
| Manufacturer string | `Takt` |
| Serial | Unique per unit, not shown in Takt |

When the cable is seated, iOS must list `Takt MagSafe Listener` as an audio
input. Takt then selects that input. If the cable is removed, MagSafe listening
stops. The phone microphone is never treated as this accessory.

Bluetooth is out of scope for EVT-0. The current Takt capture session does not
enable Bluetooth inputs.

## 9. Electrical architecture

```
MEMS ×4 → mic front end → mix to mono → USB Audio Class 2.0 → USB-C → iPhone
                              ↑
                     battery + charger
                              ↓
                     tangerine ring driver
```

See [`drawings/04-block-diagram.svg`](drawings/04-block-diagram.svg).

The factory may choose the codec and MCU. The USB strings, sample format, ring
behaviour, magnet ring, and envelope are locked.

## 10. Safety and handling

- Protected cell only. No bare pouch without a protection circuit.
- Magnet warning on the EVT kit card: keep away from cards and medical implants.
- No sharp magnet edges at the pad.
- Enclosure must not scratch the iPhone back glass or camera plateau.
- USB-C cable strain relief at the plug.

## 11. What the factory delivers

1. Five working EVT-0 pucks, each with a unique serial.
2. Five USB-C cables, 300 mm.
3. A one-page identity sheet listing each serial and the USB product string read
   from a USB descriptor dump.
4. Photos of top, side, underside, and pad.
5. Confirmation that each unit passed [`AcceptanceTests.md`](AcceptanceTests.md)
   items 1–8. Items 9–10 are run by Takt on a real iPhone after the units arrive.

## 12. Related Takt documents

- App contract: [`docs/MagSafeListener.md`](../../docs/MagSafeListener.md)
- Quote request: [`FactoryRFQ.md`](FactoryRFQ.md)
