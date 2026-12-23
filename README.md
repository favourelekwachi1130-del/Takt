# Takt — Presentation Timer for iOS

Takt (bundle name **PresentationTimer**) is a local-first, segment-based timer for talks,
pitches, and rehearsals. Build a preset of timed segments, run it, and get two pacing
cues per segment so you always know whether you are on pace — without watching a clock.

## Features

- **Segment presets** — ordered segments with titles, durations, and one-line speaker notes.
- **One recorded clock** — every countdown, widget, notification, and recap reads the same
  timing sample. The screen stays awake while a talk is running.
- **Live controls** — pause, resume, next segment (records the time actually spent), and a
  confirmed end so a talk is not discarded by accident.
- **Pacing cues** — two configurable cues per segment (fraction of segment length, set in
  Settings), with haptics, optional sounds, and background notifications.
- **Live Activity, Dynamic Island, and Home Screen widgets** — the running timer stays
  visible outside the app via the `TaktWidgetExtension`.
- **Floating mini timer bar** — draggable overlay position, synced to widgets through the
  App Group.
- **Session stats & rehearsal recap** — wall-clock actuals per segment on the summary screen.
- **Gantt timeline** — in-app preset timeline view with PNG export, plus Mermaid markdown export.
- **Share presets as links** — `https://takt-app.org/import?p=…` Universal Links (with legacy
  `takt://import?p=…` deep links still accepted). Recipients without the app land on a web
  fallback page with an App Store button.
- **iCloud sync** — presets mirror to the user's private CloudKit database when available.
- **Siri / Shortcuts** — App Intents for opening the app and starting presets.
- **Personalization** — accent palettes, alternate app icons, haptic intensity, launch splash.
- **Meeting listener** — start a consented, on-device recording from the Meetings tab
  (iPhone microphone, or the Takt MagSafe listener when that accessory is the audio input).
  After you stop, Takt interprets the transcript it actually captured, cites each decision
  and action back to a spoken line, and remembers those notes for the next meeting.

## Requirements

- Xcode 16+ on macOS (project format uses iOS 17.0 deployment target, Swift 5).
- An Apple Developer Team is only needed for device runs (Associated Domains, iCloud,
  App Groups); Simulator builds run unsigned.

## Architecture

Four layers (Presentation → Application → Domain → Infrastructure) with enforced
invariants: transition-only engine publishing, event-driven widget/Live Activity sync,
coalesced persistence, and a fully deterministic domain layer. See
[`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) for the diagram, invariants, and the
performance budget (10–100× reductions in per-second work).

**Pitch agent (AI seam):** two protocols — `TaktPitchPacingEngine` (how *long* each slide
gets) and `TaktPitchWriterEngine` (*what to say* per slide: hook, talking points,
transition) — fused by `TaktPitchDeckComposer` into a rehearse-ready deck with the talk's
average seconds-per-slide. Deterministic on-device implementations ship today; the
planned Core ML / Neural Engine engine conforms to the same protocols and swaps in at
one call site. `Preset(pitchDeck:)` turns a deck into a runnable preset with each slide's
hook as the live speaker note.

**Rehearsal seams (not yet on the live screen):** vocal coach and on-device RAG exist as
domain and service types. They are not started by a talk today. Shipping them means
wiring the run screen only after continuous on-device listening, mic permission, and
coverage against real slide content are in place.

**Meeting assistant:** `TaktMeetingAssistant` listens only after you confirm the room
knows it is being recorded. Transcription stays on-device. Interpretation is rooted:
every decision, action, and question is copied from a captured line, and prior knowledge
is attached only when retrieval finds a card learned from an earlier meeting. The MagSafe
path is fail-closed — if the accessory named as the Takt listener is not the audio input,
listening does not start, and the phone mic is never treated as that hardware. The
physical MagSafe piece is specified by that audio-input contract; this repository ships
the software that uses it.

## Build & test

Open `PresentationTimer.xcodeproj` in Xcode and run the **PresentationTimer** scheme, or
from the command line (same as CI in `.github/workflows/ios.yml`):

```bash
xcodebuild \
  -project PresentationTimer.xcodeproj \
  -scheme PresentationTimer \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  test
```

## Repository layout

| Path | What it is |
| --- | --- |
| `PresentationTimer/` | App source: `Engine/` timer core, `Views/`, `Services/`, `Models/`, `Theme/`, `AppIntents/` |
| `PresentationTimerTests/` | XCTest unit tests (timer engine, preset share URLs) |
| `TaktWidgetExtension/` | Widgets + Live Activity extension |
| `WebHostingTemplate/` | Static site for `takt-app.org`: AASA file, `/import/` fallback page, Cloudflare Pages config |
| `scripts/` | Helper scripts (see below) |
| `docs/` | `ARCHITECTURE.md` (layers, invariants, perf budget), `preset.schema.json`, `OptionalCloud.md` |

## Sharing & universal links (takt-app.org)

Preset share links are HTTPS URLs on `takt-app.org`, so they open in the app when installed
and fall back to a web page otherwise. To publish the fallback/AASA site:

1. Fill in your Apple Team ID and numeric App Store id and produce a deploy-ready folder:

```bash
python3 scripts/configure_web_template.py \
  --team-id ABCDE12345 --appstore-id 1234567890 --zip
```

2. Deploy the output (`build/takt-web/`, or the generated zip) to Cloudflare Pages and
   attach the domain — full click-path in `WebHostingTemplate/CLOUDFLARE-PAGES.txt`.

The app's Associated Domains (`applinks:takt-app.org`, `applinks:www.takt-app.org`) are
already configured in `PresentationTimer/PresentationTimer.entitlements`.

## Scripts

| Script | Purpose |
| --- | --- |
| `scripts/configure_web_template.py` | Fill `TEAM_ID` / `APPSTORE_NUMERIC_ID` placeholders and package the web template for upload |
| `scripts/build_alternate_app_icons.py` | Regenerate alternate app icon PNGs from the master `AppIcon.png` |
| `scripts/generate_app_icon.py` | Thin wrapper that runs the alternate-icon builder |

## Privacy & architecture

Local-first: timers, presets, and haptics need no network. Optional cloud ideas
(Sign in with Apple, sync API, StoreKit, analytics) are captured in
[`docs/OptionalCloud.md`](docs/OptionalCloud.md).
