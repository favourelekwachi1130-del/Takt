# Takt MagSafe Listener — EVT-0 prototype pack

This folder is the share pack for the first physical Takt MagSafe Listener.
Send the whole folder. Do not brief the factory from chat notes.

The accessory is still unbuilt. Takt keeps MagSafe listening fail-closed until a
real unit reports the USB name below.

Send the first quote to Shenzhen Reflying, then HAME if a second quote is
wanted. Both already make MagSafe or power products for ZAGG. Case and glass
factories wait. See [`Producers.md`](Producers.md).

## What to send

| File | Use |
| --- | --- |
| [`PrototypeDesign.md`](PrototypeDesign.md) | Locked industrial, mechanical, electrical, and firmware design |
| [`Producers.md`](Producers.md) | Which ZAGG China producers should get the first quote |
| [`FactoryRFQ.md`](FactoryRFQ.md) | English quote request for five EVT-0 units |
| [`FactoryRFQ.zh.md`](FactoryRFQ.zh.md) | Same quote request in Chinese |
| [`AcceptanceTests.md`](AcceptanceTests.md) | Pass/fail checks before a unit is accepted |
| [`Finishes.md`](Finishes.md) | Matte colour models for the same puck |
| [`drawings/`](drawings/) | Dimensioned SVG drawings |
| [`cad/Takt-MagSafe-Listener-EVT-0.step`](cad/Takt-MagSafe-Listener-EVT-0.step) | 3D enclosure the factory can open |
| [`cad/Model.md`](cad/Model.md) | How to open and rebuild the 3D model |
| [`share/Takt-MagSafe-Listener-EVT-0.html`](share/Takt-MagSafe-Listener-EVT-0.html) | One printable page with the design, drawings, 3D previews, and RFQ |

## Identity the app already requires

The iPhone must see a USB audio input named exactly:

`Takt MagSafe Listener`

Takt accepts a port name that contains `Takt` and one of `listen`, `magsafe`, or
`mag safe`. EVT-0 uses the exact string above so every prototype is the same
object.

## Out of scope for EVT-0

- Bluetooth audio
- MagSafe wireless charging of the iPhone
- Apple “Made for MagSafe” NFC animation
- Retail packaging
- Claiming measured far-field scores before the five units are tested on a real iPhone
