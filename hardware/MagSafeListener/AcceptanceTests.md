# Takt MagSafe Listener EVT-0 — acceptance tests

Run these on every unit. Record serial, date, and pass/fail. A unit that fails
any factory item is not shipped.

## Factory checks

1. **Envelope.** Outer diameter 92.0 ±0.20 mm. Height 24.0 ±0.20 mm. Pad
   diameter 56.0 ±0.15 mm.
2. **USB strings.** Descriptor dump shows product `Takt MagSafe Listener` and
   manufacturer `Takt`.
3. **USB audio.** A USB host enumerates a class-compliant 48 kHz input.
4. **Ring, idle.** Cable seated, no streaming: ring is off.
5. **Ring, streaming.** Host starts capture: ring is tangerine and visible from
   3 m in a lit room.
6. **Ring, unplug.** Cable removed: ring turns off.
7. **Battery.** After a full charge, the puck streams for at least 30 minutes
   with the host providing no extra power beyond USB data/enumeration as
   required by the host. Record start and stop times.
8. **Magnets.** A MagSafe-capable iPhone self-aligns to the pad centre and stays
   seated when the puck is lifted by the phone and tilted 30°.

## Takt iPhone checks

These run on a real USB-C iPhone with Takt installed. The Simulator cannot do
them.

9. **Check Listener.** Meetings → Listen with MagSafe listener → Check Listener
   reports `MagSafe listener connected: Takt MagSafe Listener`.
10. **Fail closed.** Start a consented MagSafe meeting, confirm the live
    transcript is moving, then unplug the puck. Listening stops. Takt does not
    continue on the iPhone microphone.

## Notes

- Speech quality at 2 m is recorded during Takt’s own meeting test. EVT-0 does
  not claim a far-field score until those recordings exist.
- A renamed Bluetooth headset is not an EVT-0 pass.
