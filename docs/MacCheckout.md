# Mac checkout, personal team, and paid team

Use one working copy: `/Users/manny/Takt`.

A second copy at `/Users/manny/Desktop/Takt` has already gone stale and caused signing failures. Xcode will happily open the Desktop project, sign it, and fail in ways that look like an entitlements bug. Close the Desktop copy. Pull and build from `/Users/manny/Takt`.

Before a device build:

```bash
cd /Users/manny/Takt && git pull && python3 scripts/check_mac_checkout.py
```

The script checks the open checkout, Debug personal entitlements, Release entitlements, MagSafe fail-closed, and the takt-it.com AASA Team ID, then prints the next action.

## Personal team vs paid team

The current Apple team is the free personal team **ONe God**, Team ID `45X2FH2J64`. That Team ID is already in the live AASA file:

`https://takt-it.com/.well-known/apple-app-site-association`

A personal team can install **Debug** builds on a device. Debug signing uses:

- `PresentationTimer/PresentationTimer.personal.entitlements`
- `TaktWidgetExtension/TaktWidgetExtension.personal.entitlements`

Those files omit Associated Domains, iCloud, and App Groups, which a personal team cannot provision. The project default configuration is Debug, and the PresentationTimer scheme Runs Debug.

**Release** keeps the full entitlements, including `applinks:takt-it.com`. Do not copy personal entitlements onto Release, and do not weaken MagSafe fail-closed, to make a personal-team install succeed.

Universal Links stay blocked until a paid Apple Developer team can provision Associated Domains. After that paid team exists, confirm its Team ID against AASA. If the paid Team ID is not `45X2FH2J64`, update AASA then. This repository does not invent a Team ID or an App Store id.

`APPSTORE_NUMERIC_ID` on the public import page stays a placeholder until a real App Store id exists. The Smart App Banner stays off until that id is real.

## What Debug will not do

A personal-team Debug install can run talks and meetings on the iPhone. It will not:

- Open `https://takt-it.com/import?p=…` as a Universal Link
- Sync presets through iCloud
- Share App Group state with widgets the way a paid-team Release build does

Simulator builds can still run unsigned.

## Listener stress loop

On the Mac, after pulling this branch:

```bash
cd /Users/manny/Takt
./scripts/stress_listener.sh
```

The suite builds DSP fixtures and, when English system voices are installed, synthesized multi-voice meetings. It scores word error, speaker stability, and sound-event hits. Audio stays on the Mac.

## iPhone Duo

Build with Xcode 27.1 or later so Takt can use the full outer and inner displays, vertical bars, and the fold. GitHub CI boots that simulator, runs the unit tests on it, and uploads a launch screenshot. In Xcode, run the iPhone Duo simulator and check:

- Closed outer display, portrait and landscape
- Open inner display, upright and turned
- Book pose, hinge vertical, keeps the single Talks, Plans, and Meetings layout
- Laptop pose, hinge horizontal, with the watched half on top and the touched half on the bottom
- Talks, Plans, and Meetings, including a live meeting and a minimized talk

Layout follows the window size. The talk ring stacks on the compact outer display, in book pose, and on a flat turned inner display. It sits beside the controls when the open inner display is wider than it is tall. Only the laptop fold splits the app: what you watch stays on the upper half, and what you touch stays on the lower half.
