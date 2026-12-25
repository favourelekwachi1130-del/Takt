# Takt MagSafe listener

The physical accessory is not in this repository. The app treats it as an audio input and fails closed when that input is missing.

## Identity

The accessory must appear as an `AVAudioSession` input whose port name contains both:

- `Takt`
- one of `listen`, `magsafe`, or `mag safe`

Examples that match: `Takt MagSafe Listener`, `Takt Listen`.
Examples that do not: `iPhone Microphone`, `AirPods Pro`, `MagSafe Charger`.

The app never treats the iPhone microphone as the MagSafe listener. A listed accessory that is not the current audio input is not treated as the active microphone. If the accessory disconnects or stops being the current input during a MagSafe recording, listening stops. After a call, a kill, or a relaunch, MagSafe listening resumes only when that accessory is the current input.

## Visible recording

A MagSafe session shows the same Recording state as an iPhone session: elapsed clock, live transcript, and a stop control. The system recording indicator stays on while audio is captured. There is no silent fallback.

## Hardware the accessory still needs

- Far-field microphones that can hear a table without the phone in someone's hand
- A recording light that is on whenever the app is capturing from the accessory
- Its own battery
- A stable audio-input name that matches the identity above

Until that piece exists, meetings use the iPhone microphone.

## EVT-0 prototype pack

The locked factory design for the first physical unit is in
[`hardware/MagSafeListener/`](../hardware/MagSafeListener/README.md).
That pack specifies a USB-C desk puck named `Takt MagSafe Listener`, with a
STEP enclosure in [`hardware/MagSafeListener/cad/`](../hardware/MagSafeListener/cad/Model.md).
The hardware is still unbuilt. The same Ø 92.0 mm × 24.0 mm puck is specified
in matte Black, Silver, Glacier, Burgundy, Night Sky, and Star White finishes.
