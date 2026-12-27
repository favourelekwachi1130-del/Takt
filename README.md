# Takt — Presentation Timer for iOS

Takt (bundle name **PresentationTimer**) is a local-first iPhone timer for talks and a
meeting listener. Build a preset of timed segments, run it, and get two pacing cues per
segment so you always know whether you are on pace — without watching a clock. Meetings
stay on the iPhone and read back as Messages.

## Features

- **Segment presets** — ordered segments with titles, durations, and one-line speaker notes.
  First launch opens a one-minute talk so Start is available immediately.
- **One recorded clock** — every countdown, widget, notification, and recap reads the same
  timing sample. The screen stays awake while you are looking at a live talk.
- **Live controls** — pause, resume, next segment (records the time actually spent), and a
  confirmed end so a talk is not discarded by accident.
- **Pacing cues** — two configurable cues per segment (fraction of segment length, set in
  Settings), with haptics, optional sounds, and background notifications.
- **Live Activity, Dynamic Island, and Home Screen widgets** — the running timer stays
  visible outside the app via the `TaktWidgetExtension`. The Island counts from the
  recorded segment end, so remaining time keeps moving if a push is missed. Finishing
  the talk clears it.
- **Floating mini timer bar** — draggable overlay position, synced to widgets through the
  App Group.
- **Session stats & rehearsal recap** — wall-clock actuals per segment on the summary screen.
- **Gantt timeline** — in-app preset timeline view with PNG export, plus Mermaid markdown export.
- **Share presets as links** — `https://takt-it.com/import?p=…` Universal Links (with legacy
  `takt://import?p=…` deep links still accepted). Recipients without the app land on a web
  fallback page with an App Store button.
- **iCloud sync** — presets mirror to the user's private CloudKit database when available.
- **Siri / Shortcuts** — App Intents for opening the app and starting presets.
- **Personalization** — accent palettes, alternate app icons, haptic intensity, launch splash.
- **Meeting listener** — start a consented, on-device recording from the Meetings tab.
  Audio stays on the iPhone until you delete the meeting. The live transcript is saved
  as you speak, so an interrupted recording can be resumed, interpreted, or discarded.
  A phone call or other audio interruption pauses listening, then resumes the same
  meeting when the original microphone is still available. If iOS kills the app,
  Takt restores the unfinished meeting and continues listening when that is still
  safe. Live sample memory stays bounded; the CAF file keeps the opening. Recaps can
  be corrected, and you can add people, projects, vocabulary, and standing decisions.
  Listening uses Enhanced on-device models when they can load, then Apple on-device
  speech. Settings shows those two choices. Stop re-reads the saved
  recording. Saved vocabulary can hint the decoder. The meeting transcript is verbatim
  in the language that was spoken.
  Each line is tagged with that language when the engine or on-device text detection
  can name it. Live and recap
  transcripts read like Messages: one thread, anonymous labels such as Speaker 1 and
  Speaker 2, and a name you type applies to that speaker for the whole meeting.
  Compact controls hide timestamps, speaker labels, or language tags, switch
  typed names and Speaker N, and collapse a speaker’s turns. Tap a bubble for
  its time, long-press to copy, and tap a speaker to name them. Interjections
  stay in the transcript. Stop and Interpret finishes the recording, shows
  progress while the transcript and interpretation complete, then opens a recap:
  interpretation, Messages transcript, then cited notes. The recap says what
  happened, what was decided, and what is still open, quoting who said each
  captured line. If nothing was decided, it says so and still walks the opening,
  turn, and close. If interpretation is missing, Interpret Again re-runs it from
  the stored verbatim transcript.
- **Vocal coach** — optional on the live talk. It listens on-device and nudges when time
  and coverage disagree. It will not start while a meeting is recording.
- **Pitch draft** — from Talks or Plans, upload a presentation. Takt reads the slides on this iPhone, names a missing ask, composes a timed pitch, and can start a rehearsal on that pitch with the vocal coach.
- **Your tasks** — set the name you go by in Settings. After a meeting is interpreted, Talks and Meetings list the actions assigned to that name, including due language that was spoken. Takt does not identify people from voice.
- **Now** — Talks opens with a briefing: unfinished recordings, meetings waiting to be read, tasks you own, and a pitch that has not been rehearsed. Takt interprets a finished meeting that still has no recap.
- **Navigation** — Talks, Plans, and Meetings are tabs. Settings opens from the toolbar gear.

## Requirements

- Xcode 16+ on macOS (project format uses iOS 17.0 deployment target, Swift 5).
- A free personal team can install Debug builds on a device. Debug signing omits
  Associated Domains, iCloud, and App Groups, which personal teams cannot provision.
  The project default configuration is Debug so Signing & Capabilities opens on
  those personal-team entitlements. The PresentationTimer scheme still Runs Debug
  and Archives Release. Release builds keep those capabilities and need a paid
  Apple Developer team. Simulator builds run unsigned.
- Keep one Mac working copy at `/Users/manny/Takt`. A second copy at
  `/Users/manny/Desktop/Takt` has gone stale and caused signing failures. Before a
  device build, run `python3 scripts/check_mac_checkout.py`. See
  [`docs/MacCheckout.md`](docs/MacCheckout.md).

## Architecture

Four layers (Presentation → Application → Domain → Infrastructure) with enforced
invariants: transition-only engine publishing, event-driven widget/Live Activity sync,
coalesced persistence, and a fully deterministic domain layer. See
[`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) for the diagram, invariants, and the
performance budget (10–100× reductions in per-second work).

**Pitch agent:** Draft a Pitch reads a presentation on this iPhone — PDF, PowerPoint,
a slide image, or a text deck — and writes a timed pitch from the slide text.
`TaktPresentationAnalyzer` extracts each slide. `TaktPitchPacingEngine` assigns how
*long* each slide gets. `TaktOfficeModel` writes *what to say* from that slide text. The office
model loads on this iPhone and does not wait for Apple Intelligence.
`TaktPitchDeckComposer` fuses pacing and the office model into a rehearse-ready deck.
`Preset(pitchDeck:)` turns a deck into a runnable preset with each slide's
hook as the live speaker note. Rehearse this pitch starts that plan with the
vocal coach on.

**Vocal coach:** the live talk can start `TaktRehearsalCoach`. Coverage comes from saved
talking points, or from the speaker note and title when a plan has no talking points.

**Meeting assistant:** listening starts only after you confirm the room knows it is being
recorded. Transcription and the audio file stay on-device. The transcript keeps the
spoken words and, when the engine can tell, the spoken language. It is not translated
or rewritten into polished prose. Speaker changes are sensed on-device when a local
voice-clustering model is available; otherwise turns follow pauses. Labels stay
anonymous until you type a name. Interpretation quotes captured lines and retrieved
cards through on-device meeting tools, then explains the opening, turn, close,
decisions, and open questions without adding a line that was not spoken. You can
copy a bubble, tap for the time, hide timestamps or speaker labels, correct or
drop notes, name a speaker, and delete a meeting. The MagSafe path stays
fail-closed. See [`docs/MagSafeListener.md`](docs/MagSafeListener.md).
The EVT-0 factory prototype pack is in
[`hardware/MagSafeListener/`](hardware/MagSafeListener/README.md).
Settings can pick the listening engine. First use may download model weights; meeting
audio is never uploaded. Open-source notices are in [`docs/ThirdPartyNotices.md`](docs/ThirdPartyNotices.md).

**On-device office model:** `TaktOfficeModel` loads on this iPhone and stays
ready for pitches and meetings. The writer speaks the slide claim and any
overlapping meeting line. Original slide text is kept on this iPhone
with meeting-grade file protection and indexed separately for each deck.
Meeting interpretation runs through `TaktOfficeMeetingInterpreter`, which
cites captured lines, catches imperative actions, drops a question after a
later line answers it, and, when your name is set, lists tasks assigned to
that name. Notes, recap lines, and assigned-task lines are kept only when they
quote a captured line. A nearby mention does not take someone else's task.
This path is the office runtime on this iPhone. It is not a neural child model.
Meeting audio never leaves the iPhone.

## Public site

The public face of Takt lives in `WebHostingTemplate/`: home, TaktDock, privacy,
shared-plan fallback, and the Apple App Site Association file. The home page
shows the Talks, timer, and Meetings screens in light and dark, Takt on the
iPhone Duo home screen under Productivity, and the app open on Duo. The Duo
section uses the iPhone Duo fold viewer: the cover half rotates, the flexible
inner display bends, and Takt’s captures stay on the screens. TaktDock is its
own coming-soon page at `/taktdock/`.
We're still waiting to hold the hardware. Run it locally:

```bash
python3 scripts/serve_takt_web.py
```

Then open [http://127.0.0.1:8080/](http://127.0.0.1:8080/). Home, privacy,
shared plans, and the site APIs ask for a visible Cloudflare Turnstile check.
TaktDock stays open. The server withholds the main pages and the site APIs
until that check passes, then issues a short HttpOnly grant.
There is no IP, region, or client exemption. A successful check lasts five
minutes; idle time, an expired token, rapid retries, or repeated failed
starts ask again. If verification cannot complete, the visit stays locked.
Local runs use Cloudflare dummy keys, so the check works without a secret on
disk. Dummy keys are never used on takt-it.com or www.
To verify against a real widget, set `TURNSTILE_SITEKEY` and
`TURNSTILE_SECRET` in the environment. Keep the secret out of
`WebHostingTemplate/` and out of client JavaScript. Site checks:

```bash
python3 scripts/test_takt_web.py
```

The public host is `takt-it.com`. The domain is registered at GoDaddy and DNS
is on Cloudflare. `https://takt-it.com` and `https://www.takt-it.com` serve the
Takt site. HTTP redirects to HTTPS. AASA uses Team ID `45X2FH2J64` from the
personal team. Universal Links still need a paid-team build with Associated
Domains; a Personal Team cannot provision that capability. The numeric App
Store id is still unknown, so the import page does not publish a Smart App Banner.

## Build & test

Open `PresentationTimer.xcodeproj` in Xcode and run the **PresentationTimer** scheme, or
from the command line (same as CI in `.github/workflows/ios.yml`):

```bash
xcodebuild \
  -project PresentationTimer.xcodeproj \
  -scheme PresentationTimer \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  test
```

CI also boots the iPhone Duo simulator, launches Takt there, and uploads a screenshot. The unit tests run on the iPhone 17 simulator.

## Repository layout

| Path | What it is |
| --- | --- |
| `PresentationTimer/` | App source: `Engine/` timer core, `Views/`, `Services/`, `Models/`, `Theme/`, `AppIntents/` |
| `PresentationTimerTests/` | XCTest unit tests (timer engine, preset share URLs) |
| `TaktWidgetExtension/` | Widgets + Live Activity extension |
| `WebHostingTemplate/` | Public site for `takt-it.com`: home, privacy, AASA file, `/import/` fallback, `_headers` / `_redirects` |
| `scripts/` | Helper scripts (see below) |
| `docs/` | `ARCHITECTURE.md`, `MagSafeListener.md`, `MacCheckout.md`, `DomainHosting.md`, unpublished Cloudflare deploy notes, `preset.schema.json`, `OptionalCloud.md` |
| `hardware/MagSafeListener/` | EVT-0 MagSafe listener prototype design, drawings, 3D model, and factory RFQ |

## Sharing & universal links (takt-it.com)

Preset share links are HTTPS URLs on `takt-it.com`, so they open in the app when installed
and fall back to a web page otherwise. Legacy `takt://import?p=…` links still import.
Personal-team Debug builds omit Associated Domains, so Universal Links need a paid-team
build after the domain is live.

To publish the fallback/AASA site:

1. The live hosts already serve the Takt site. Keep using `WebHostingTemplate/` for later deploys.
2. AASA already uses Team ID `45X2FH2J64`. Fill the numeric App Store id when it exists and produce a deploy-ready folder:

```bash
python3 scripts/configure_web_template.py \
  --team-id 45X2FH2J64 --appstore-id 1234567890 --zip
```

3. Deploy the output (`build/takt-web/`, or the generated zip) to the existing
   Cloudflare Worker and keep `takt-it.com` attached — click-path in
   `docs/CLOUDFLARE-PAGES.txt`. Do not upload `docs/` notes with the public site.
4. Verify AASA, then install the new iOS build so Universal Links match `takt-it.com`.

The app's Associated Domains (`applinks:takt-it.com`, `applinks:www.takt-it.com`) are
already configured in `PresentationTimer/PresentationTimer.entitlements`. See
[`docs/DomainHosting.md`](docs/DomainHosting.md) for the live-domain checklist.

## Scripts

| Script | Purpose |
| --- | --- |
| `scripts/check_mac_checkout.py` | Check the open Mac checkout, Debug personal entitlements, Release entitlements, and AASA Team ID |
| `scripts/serve_takt_web.py` | Serve `WebHostingTemplate/` locally on port 8080, including the Turnstile demo gate |
| `scripts/test_takt_web.py` | Check the public site pages, AASA content type, import redirect, and Turnstile gate |
| `scripts/turnstile_gate.py` | Local Turnstile verification for the timed demo |
| `workers/site.js` | Cloudflare Worker that serves the site and verifies Turnstile on the server |
| `scripts/test_check_mac_checkout.py` | Check the Mac checkout doctor |
| `scripts/configure_web_template.py` | Fill `TEAM_ID` / `APPSTORE_NUMERIC_ID` placeholders and package the web template for upload |
| `scripts/build_alternate_app_icons.py` | Regenerate alternate app icon PNGs from the master `AppIcon.png` |
| `scripts/generate_app_icon.py` | Thin wrapper that runs the alternate-icon builder |
| `scripts/prepare_duo_assets.py` | Prepare the iPhone Duo USD model and body textures for the public fold viewer |

## Privacy & architecture

Local-first: timers, presets, and haptics need no network. Optional cloud ideas
(Sign in with Apple, sync API, StoreKit, analytics) are captured in
[`docs/OptionalCloud.md`](docs/OptionalCloud.md).
