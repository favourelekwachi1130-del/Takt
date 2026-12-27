# Takt — Architecture

A local-first iOS presentation timer, organized as four layers with explicit dependency
direction and a small set of enforced invariants. This document is the map; the code is
the territory. When they disagree, fix one of them.

```
┌──────────────────────────────────────────────────────────────────┐
│ Presentation (SwiftUI)                                           │
│  Views/  ContentView  RunSessionView  MiniTimerOverlay  Theme/   │
│  — renders state, owns *local* 1 Hz beats, no persistence, no I/O│
├──────────────────────────────────────────────────────────────────┤
│ Application (orchestration, @MainActor)                          │
│  PresetStore  SessionStats  TaktWidgetSyncService  TaktOfficeModel│
│  NotificationCueScheduler  TaktICloudSyncService                 │
│  TaktRehearsalCoach (conductor: ears → judgment → mouth)         │
│  TaktMeetingAssistant  TaktMeetingStore  TaktMagSafeListener     │
│  — coordinates domain ↔ infrastructure, coalesces side effects   │
├──────────────────────────────────────────────────────────────────┤
│ Domain (pure Swift, no SwiftUI / no I/O / deterministic)         │
│  TimerEngine (+ injected clock)                                  │
│  TaktPitchPacingEngine  TaktPitchWriterEngine  PitchDeckComposer │
│  TaktCoverageTracker  TaktCoachPolicy  TaktCoachPhrases          │
│  TaktRAGStore  TaktRAGEmbedder  TaktTextTokens                   │
│  TaktRootedMeetingInterpreter  TaktKnowledgeLearner              │
│  TaktOfficeReasoner  TaktOfficeRuntime  TaktOfficeGrounding      │
│  TaktMeetingInterpreterSlot  TaktMeetingToolDispatcher           │
│  TaktMeetingTools  TaktMeetingChat  TaktTranscriptLanguage       │
│  TaktSpeakerTurns  TaktVoiceAnalyzer  TaktListenerStress         │
│  TaktWindowLayout                                                │
│  Models/Preset  Services/TaktPresetURL  TaktPresetMermaid        │
│  — fully unit-testable without a simulator                       │
├──────────────────────────────────────────────────────────────────┤
│ Infrastructure                                                   │
│  App Group defaults (TaktAppGroup)  CloudKit  ActivityKit        │
│  AVAudioSession  UserNotifications  WidgetKit (extension target) │
│  FluidAudio / WhisperKit / SFSpeechRecognizer  AVSpeechSynthesizer │
└──────────────────────────────────────────────────────────────────┘
Dependencies point DOWN only. Domain never imports SwiftUI or talks to the system.
```

## Invariants

1. **Transition-only publishing.** `TimerEngine` publishes `runState` and
   `currentSegmentIndex` only. Per-second elapsed time is *read*, not observed; the two
   views that display seconds (`RunSessionView`, `MiniTimerOverlay`) own a private 1 Hz
   beat. Everything else re-renders on semantic transitions alone.
2. **One ticking clock per presentation surface.** Exactly one `Timer.publish` exists per
   visible timer surface (full-screen XOR minimized). No timers in background tabs.
   Those beats stop while the scene is not active. The screen stays awake only while
   the person is looking at a live talk or the Meetings tab during capture.
3. **Live Island clock.** The Island counts down from the recorded `segmentEndDate`
   and holds 0:00 at the end of the closed interval, so a missed push cannot freeze
   remaining time or jump back to the full duration. Meeting elapsed counts from
   `startedAt`. Finishing a talk, or launching with no restored talk, ends the Live Activity.
   Starting a talk or meeting requests the Live Activity immediately. Compact and
   minimal presentations keep the Takt mark; expanded converts that mark to a
   microphone. Tapping the Island opens `takt://live/talk` or `takt://live/meeting`
   and lands on the live session.
4. **Coalesced persistence.** `PresetStore` collapses edit bursts into one encode + atomic
   write + index publish per 250 ms of quiet; `flushSaves()` runs on backgrounding so the
   debounce window never loses data.
5. **Deterministic domain.** The engine takes a `nowProvider` clock; the pacing engine is
   pure. Everything in the domain layer is testable without sleeping or a simulator.
6. **Rehearsal audio never leaves the device.** Local FluidAudio and WhisperKit
   models run on-device. Apple's fallback sets `requiresOnDeviceRecognition = true`
   whenever the hardware supports it and *fails loudly* (`onDeviceRecognitionUnsupported`)
   when it doesn't — server fallback is an explicit constructor opt-out, never a silent
   default. First use may download model weights; the pitch audio itself is not uploaded.
   An unreleased pitch is confidential; a coach that uploads it is a liability, not a feature.
7. **One recorded timing sample.** `TimerEngine.recordTiming` / `tick` freezes a
   `TaktTimingRecord` (sampled-at, remaining, end dates, display seconds, actuals).
   The live clock, mini bar, widgets, Live Activity, notifications, coach, and recap
   read that record. Countdown faces use ceiling seconds; planned/elapsed/recap faces
   use nearest seconds. No path formats time with its own `Int(...)` truncation or a
   second `Date()`.
8. **Meeting capture is consented, on-device, and rooted.** Listening starts only after
   an explicit consent toggle, and that timestamp is stored on the meeting. Audio is
   transcribed on-device and the same buffers are kept as a CAF file until the meeting
   is deleted. Lines are written to the store as they finish so a crash can be recovered.
   Live sample RAM keeps a short window; stop-time diarization reads the CAF in bounded
   windows. Audio interruptions pause the same meeting and resume when the original
   source is still valid. A killed process restores the unfinished meeting and
   auto-resumes listening when consent, microphone permission, and the original source
   still hold. Stop re-reads the CAF when a recording exists, so a complete-looking
   live window is not treated as the final transcript. The live transcript stays if
   the file re-read is empty or shorter. A recent live-capture timestamp is not proof
   that the opening was kept.
   The MagSafe source runs only when the Takt listener is the current audio input; a
   missing accessory fails closed and never falls back to the phone mic. The transcript is verbatim speech in the language
   that was spoken. Automatic listening prefers the stronger local multilingual
   model when the device can load it. Engines that detect language tag each line. When an engine does not,
   on-device text detection may name the language of that line. Unknown stays
   unknown rather than translating. Interpretation may quote
   captured lines and retrieved knowledge cards; it does not invent decisions or
   speaker names. Speaker changes are clustered on-device when a local diarization
   model loads; overlapping windows keep the same anonymous cluster when the same
   voice occupies the overlap. Voice prints from pitch, harmonic strength, and
   spectrum then merge clusters that belong to the same speaker, even when the
   windows did not overlap. Otherwise turns follow pauses. Labels stay anonymous (`Speaker 1`,
   `Speaker 2`) until the user types a name, and that name applies to the speaker
   across the meeting. The same tap also runs an on-device sound analyzer: the
   screen says Voice detected or Music detected as soon as the frames support it,
   and laughter, coughs, screams, and similar sounds are stored on the meeting. Interjections stay their own short turns. The meeting listener
   and the stage coach cannot hold the microphone at the same time. Stop and Interpret
   persists the meeting before the recap opens. The rooted interpreter is the default.
   The office model may use the same tools; ungrounded notes are rejected.

## The pitch agent seam

Two protocols split the agent's job the way speakers think about it — **numbers** and
**words** — plus a composer that fuses them:

```swift
protocol TaktPitchPacingEngine: Sendable {   // how LONG each slide gets
    func pacingPlan(for request: TaktPitchPacingRequest) async throws -> TaktPitchPacingPlan
}
protocol TaktPitchWriterEngine: Sendable {   // WHAT to say on each slide
    func writePitch(for brief: TaktPitchBrief) async throws -> [TaktSlidePitch]
}
```

- **Shipping:** `TaktPresentationAnalyzer` reads a PDF, PowerPoint deck, slide image,
  or text deck on this iPhone. PDF text comes from PDFKit; a page with almost no text
  is rendered and read with Vision OCR. The extracted title and body land in
  `TaktPitchSlide`. `TaktHeuristicPitchPacingEngine` still assigns the seconds.
  `TaktOfficeRuntime` indexes original slide text, meeting lines, and knowledge.
  The office writer speaks the slide claim, proof, ask, and any overlapping
  meeting line. Hooks are the slide facts, not template wrappers. After writing,
  `TaktOfficeGrounding` drops any hook or point that
  invents a number or leaves the slide text. A claim must share enough of its
  own words with the source; one overlapping token is not enough. Remembered
  lines stay only when they overlap that slide. Original analyzed decks are
  stored in `TaktOfficeDeckStore` with the same Data Protection as meetings,
  and each deck keeps its own slide IDs so two talks cannot overwrite each
  other in the index. `TaktOfficeModel` is the main-actor facade.
  The office model loads on this iPhone and runs on every supported OS.
  Meeting interpretation reads `TaktMeetingTools` through the dispatcher,
  adds imperative actions that quote a captured line, drops a question once a
  later line answers it, then the citation gate. Catch-up uses that same gate.
  The office interpreter reports `officeRuntimeReady`. It is the on-device
  office runtime, not a neural child model. Summary lines that
  quote a decision, action, or assigned task stay only when the quoted words
  are in the captured transcript. A task is assigned from a nearby line only
  when that line addresses you.
  After launch, the office model interprets a finished meeting that still has
  no recap and writes a Now briefing: what is unfinished, what you own, and
  which pitch has not been rehearsed.
  `TaktTemplatePitchWriter` stays the draft for a count-only brief with no slide text.
  `TaktPitchDeckComposer` runs pacing and writing concurrently, applies role-based
  default emphasis and word-count emphasis from the extracted text, validates 1:1
  slide coverage, and returns a `TaktPitchDeck` with `averageSecondsPerSlide`.
  `Preset(pitchDeck:name:)` turns a deck into a runnable preset with each slide's **hook
  as the live speaker note** — the generated pitch appears on the timer at exactly the
  right moment. Every speaker note carries its time target (`Target ~M:SS — …`).

`TaktOfficeModel` keeps both protocols `Sendable` and writes from the extracted
slide text on this iPhone. Compose does not wait for Apple Intelligence.

## Rehearsal coach (ears → judgment → mouth)

The vocal interface is four objects with one job each. Mixing them is how this becomes
slop: a view that transcribes, a policy that embeds, a synthesizer that tracks time.

```
FluidAudio / WhisperKit / Apple         AVSpeechSynthesizer
        │                                        ▲
        ▼                                        │
TaktRoutedSpeechTranscriber ──ingest──► TaktCoverageTracker
        │                                  │
        │ upsert transcript slot           │ coverage fraction
        ▼                                  ▼
 TaktRAGStore (dedicated)          TaktCoachPolicy.evaluate
        ▲                                  │
        │ retrieve only on intervention    ▼
        └────────────── TaktRehearsalCoach ──► TaktCoachAnnouncing
                              ▲
                    1 Hz beat reads TimerEngine
                    (no embed, no retrieve, no speech)
```

- **Ears** (`TaktRoutedSpeechTranscriber`): streaming on-device STT. Tries the
  selected local model, then Apple on-device speech. Fails closed if no local path works.
- **Coverage** (`TaktCoverageTracker`): cheap keyword/inflection match, monotone. Runs on
  every transcript chunk. Not RAG. A point is covered only when enough of its own
  words were heard.
- **Policy** (`TaktCoachPolicy`): pure. Grace 5 s, cooldown 20 s, wrap-up window 10 s.
  Wrap-up and pace-ahead require speech on that slide. A coach that talks constantly
  gets fired.
- **Mouth** (`TaktCoachAnnouncing`): performs a phrase. Hush on slide change / stop.
- **Conductor** (`TaktRehearsalCoach`): owns the 1 Hz beat *only* to read engine
  timing and call `evaluate`. Retrieval happens iff an intervention actually fires.

## Meeting assistant (listen → rooted interpretation → memory)

The meeting loop is a second conductor, separate from the stage coach:

```
consent + visible Recording state
        │
        ▼
TaktMagSafeListener (fail closed)  or  iPhone microphone
        │
        ▼
TaktRoutedSpeechTranscriber (on-device local models, Apple fallback)
        │
        ▼
TaktMeetingRecord.lines  ──►  TaktMeetingTools  ──►  TaktMeetingInterpreterSlot
                                                      ├─ TaktOfficeMeetingInterpreter
                                                      └─ TaktRootedMeetingInterpreter
        ▲                              │
        │                              ▼
TaktMeetingStore.knowledge  ◄──  TaktKnowledgeLearner
```

- **Hardware seam** (`TaktMagSafeListener`): the accessory is an audio input whose
  name contains `Takt` and a listener/MagSafe token. Status is read from the route;
  the app does not invent a connection. MagSafe capture stays fail-closed unless
  that accessory is the current input; a listed-but-not-current port never counts
  as the active microphone, and the phone mic is never a fallback.
- **Verbatim lines** (`TaktTranscriptLine`): each finished line keeps `id`, `spokenAt`,
  the spoken words, optional language, anonymous `speakerIndex`, display label, and
  `turnIndex`. CAF re-reads that replace a truncated live window keep the full
  recording text, then re-apply speaker turns.
- **Speaker turns** (`TaktSpeakerTurns`, `TaktMeetingChat`): live and recap transcripts
  group consecutive bubbles from the same speaker into a Messages-style cluster.
  On-device diarization, when models load, assigns anonymous clusters. Overlapping
  windows remap a later cluster onto the earlier one when the same voice covers the
  overlap. Voice prints then merge clusters that share pitch, harmonic strength,
  and spectrum, so the same speaker is not split across windows. Missing models
  fall back to pause-based turns. Interjections such as "wait"
  or "hold on" stay their own turns. The interpreter may cite `Speaker N` or a name
  the user typed; it never maps a voice to a person. The live card reports voice
  and music as soon as they are heard, and stores laughter, coughs, screams, and
  similar sounds with the meeting. `TaktListenerStress` builds DSP and
  synthesized multi-voice fixtures, then scores word error, speaker stability,
  and sound-event hits. Run `scripts/stress_listener.sh` on a Mac.
- **Meeting tools** (`TaktMeetingTools`): on-device APIs for the full verbatim
  transcript, ordered turns, messages by speaker, phrase search, surrounding context,
  speaker list, and languages present. The interpreter reads these records instead of
  scraping UI strings.
- **Interpreter** (`TaktRootedMeetingInterpreter`): decisions, actions, and questions
  are transcript lines that match explicit, unnegated cues. Quotes stay verbatim and
  cite the speaker label. Remembered notes come from `TaktRAGStore` hits against this
  user's cards, and only when the card shares words with the captured transcript. The
  summary explains what happened (opening, turn, close), what was decided, and what
  is still open, quoting the captured lines and the speaker who said them. If nothing
  was decided, it says so plainly and still quotes the captured thread.
- **Transcript chrome** (`TaktTranscriptDisplay`): live and recap Messages threads
  can hide timestamps, speaker labels, or language tags, switch typed names and
  Speaker N, and collapse a speaker cluster. The last choice stays for the session.
- **Learner** (`TaktKnowledgeLearner`): the same topic and note raise `hitCount`
  instead of duplicating the card.
- **Store** (`TaktMeetingStore`): meetings, profile knowledge, and audio persist under
  Application Support. Nothing is uploaded. Unfinished meetings can be interpreted or
  discarded. Delete removes the transcript, extracted cards, and the audio file.
- **Coach on the live talk:** `RunSessionView` starts `TaktRehearsalCoach` against
  `TaktCoachDeckBuilder.deck(from:)`. Talking points saved on the preset win; otherwise
  the speaker note or title is the coverage target.
- **Pitch brief:** Home and Plans read a presentation on this iPhone, compose a deck
  with `TaktPitchDeckComposer` and `TaktOnDevicePitchWriter`, and save
  `Preset(pitchDeck:)`, including talking points taken from the slide text.

A later neural interpreter conforms to `TaktMeetingInterpreting` and must keep the
same citation rule: every claim points at a transcript line or a stored card.

## On-device RAG (dedicated interface)

Retrieval is a first-class domain module (`Engine/TaktRAG.swift`), not a helper
sprinkled through the coach. The store is the only type allowed to hold vectors.

```swift
protocol TaktRAGEmbedder: Sendable {
    var dimensions: Int { get }
    func embed(_ text: String) -> [Float]
}
protocol TaktRAGStore: Sendable {
    mutating func upsert(_ chunk: TaktRAGChunk)
    func retrieve(_ query: TaktRAGQuery) -> TaktRAGResult
}
```

- **Today:** `TaktHashedLexicalEmbedder` (48-dim feature-hashed bag of tokens, L2
  normalized) + `TaktInMemoryRAGStore` (cosine linear scan). Deck-scale index:
  one chunk per title/hook/talking-point/transition, plus **one** transcript slot
  per slide. Partials replace; they never append. Identical `contentHash` is a no-op
  (no re-embed).
- **Tomorrow:** a Neural Engine embedder conforms to `TaktRAGEmbedder` and is passed
  into the store's `init`. Query shape (`topK` capped at 16, `minScore`, optional
  slide/kind filters) does not change.
- **Shared tokenizer** (`TaktTextTokens`) is used by coverage *and* RAG so "on point"
  and "retrieved" cannot drift into two vocabularies.

Rules that keep this fast:

1. Never embed or retrieve on the 1 Hz beat.
2. Never index the whole recap history into a live rehearsal — session store, reset
   on `startCoaching`.
3. Linear scan is correct at tens of chunks. Do not add a graph, ANN, or SQLite
   until a corpus is actually large.
4. `topK` is a hard cap, not a suggestion.

## The agent loop & the niche

The niche is **owning your time on stage**. Takt is not a slide tool and not a notes
app — it is the only artifact that closes this loop on-device:

```
        presentation ─► on-device analyzer ─► slides ───────┐
          │                                                 │
          ▼                                                 │
  TaktPitchDeckComposer ──► pitch deck (hook, bullets,      │
          │                  transition per slide)          │
          │                + pacing plan (per-slide secs,   │
          │                  talk average)                  │
          ▼                                                 │
  Preset(pitchDeck:) ──► timed rehearsal + vocal coach      │
          │               (cues, haptics, Live Activity,    │
          │                speaker notes, on-device RAG)    │
          ▼                                                 │
  recap: planned vs actual per segment ─────────────────────┘
        (next deck starts from real pace data)
```

Why this grows the app and stays in niche:

1. **The loop is the moat.** Every rehearsal produces `completedSegmentActualElapsed` —
  real pace data nobody else has. The next brief can start from *your* drift pattern
  ("you always overrun slide 3"), not a generic template. Each turn makes the user
  measurably better and the app harder to leave.
2. **On-device is the product.** Pitch content is pre-release and confidential; running
  on the Neural Engine means no uploads, no accounts, no per-token cost, and it works in
  a conference basement. Privacy is a feature checkbox competitors renting GPUs can't tick.
3. **Productivity math a user can feel.** Building a run-of-show by hand is 30–45 minutes
  per talk; the composer drafts one in seconds and the human edits minutes. The recap
  then proves the value (planned vs actual) in the app's own Gantt export.
4. **Growth vectors that compound the niche** (in rough order): pace-fingerprint
  analytics on rehearsal recaps, tone-specific pacing curves, shareable rehearsal
  reports (Gantt PNG exists), Siri/Shortcuts start (exists), Live Activity (exists).
  Slide-file import now ships: a presentation becomes a pitch, and that pitch can
  be rehearsed.
5. **Explicit non-goals** (scope discipline): slide design/authoring, video teleprompting,
  social/sharing networks, anything requiring an account to function.

## Performance budget (per session, before → after)

| Cost center | Before | After | Reduction |
| --- | --- | --- | --- |
| View tree re-renders during a run | Whole TabView shell + Home + overlay @ 1 Hz | 2 small views @ 1 Hz; rest on transitions | ~10× |
| Live Activity updates | 60 / min (per-second `Activity.update`) | 60 / min while Takt is open; frozen when closed | Island stops with the app |
| Widget timeline reloads | Every 15 s (`reloadAllTimelines`) | Semantic changes only, one kind | ~100× for typical talks |
| App Group snapshot writes | 60 / min | ~3 / min | ~20× |
| Editor disk writes | Full encode + 2 writes per keystroke | One per 250 ms quiet window | 10–50× while typing |
| AVAudioSession queries | 60 / min poll | Route-change notifications only | ~∞ |
| Coach RAG embed/retrieve | n/a | Deck ingest once + 1 transcript slot/slide; retrieve only on intervention | never on the 1 Hz path |

Throughput baselines live in `PresentationTimerTests/TaktPerformanceTests.swift`
(`measure`-based; set baselines in Xcode and let CI flag regressions).

## Data flow during a session

```
start → TimerEngine.start()                       (domain, clock-stamped)
1 Hz  → MiniTimerOverlay | RunSessionView beat → engine.tick(now:)
      → cues (haptics/sound) + local label refresh
      → TaktWidgetSyncService.syncSession
          fingerprint unchanged → return (no I/O)
          displayed second / 5 s → snapshot → App Group → Live Activity → widget reload
edit  → PresetStore.upsert → scheduleSave → (250 ms quiet) → encode+write+index+cloud
bg    → scenePhase .background → flushSaves() + notification reschedule + sync
```

## Testing strategy

- **Domain:** exhaustive unit tests, no simulator — engine cue timing (manual clock),
  URL round-trips, pacing-plan invariants (exact sums, floors, determinism), sync
  fingerprint decisions, coach policy (grace/cooldown/behind/ahead), RAG (dedup,
  slide filter, topK cap, deterministic embeddings, rooted meeting interpretation,
  knowledge merge, MagSafe name check, consented listen, crash recovery, delete,
  cue precision, unique blank titles, coach-deck construction from a preset,
  anonymous speaker turns, interjection preservation, no auto-naming, verbatim
  language tags, Messages grouping, speaker rename across turns, and meeting tools).
- **Application:** exercised through domain tests + fingerprints; persistence coalescing
  is intentionally thin (logic is "cancel + reschedule + flush").
- **Presentation:** previews per view; UI behavior verified on device.
- **Performance:** `measure` blocks for tick throughput and pacing generation.

## Deliberate non-changes (and why)

- `.id(accentPaletteRaw)` rebuilds the tab tree on accent change. Rare, user-initiated,
  and the correct fix (environment-injected theming) touches ~40 call sites — deferred.
- Home hero tagline rotation (4.2 s cadence) stays: 0.24 Hz is below the noise floor.
- `Preset.firstCueFraction` remains in the JSON schema for backward compatibility even
  though live sessions read cue timing from Settings.
