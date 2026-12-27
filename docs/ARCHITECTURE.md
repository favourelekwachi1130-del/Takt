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
│  PresetStore  SessionStats  TaktWidgetSyncService                │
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
│  TaktMeetingInterpreterSlot  TaktMeetingToolDispatcher           │
│  TaktMeetingTools  TaktMeetingChat  TaktTranscriptLanguage       │
│  TaktSpeakerTurns  TaktVoiceAnalyzer  TaktListenerStress         │
│  TaktLocaleLane  TaktWindowLayout                                │
│  Models/Preset  Services/TaktPresetURL  TaktPresetMermaid        │
│  — fully unit-testable without a simulator                       │
├──────────────────────────────────────────────────────────────────┤
│ Infrastructure                                                   │
│  App Group defaults (TaktAppGroup)  CloudKit  ActivityKit        │
│  AVAudioSession  UserNotifications  WidgetKit (extension target) │
│  FluidAudio / WhisperKit / SpeechAnalyzer / SFSpeechRecognizer   │
│  AVSpeechSynthesizer                                             │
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
   that was spoken. Engines work together by measure, from the listener stress
   harness: the lowest word error rate supplies the words, the highest timed-line
   coverage supplies line times, and the highest speaker stability supplies the
   spans used to place speakers. A weaker word score does not remove an engine
   that won timing or speakers. Unit tests and the stress harness run on a Mac
   with Xcode. `scripts/stress_listener.sh` scores each engine and records those
   scores. Until that Mac run records scores, WhisperKit supplies the words,
   SpeechAnalyzer supplies times on iOS 26 when that path can run, and FluidAudio
   stays available. Apple on-device speech is used on iOS 17 through 25, and on
   an iOS 26 locale that neither SpeechTranscriber nor DictationTranscriber can
   cover. On iOS 26, SFSpeechRecognizer is not used when SpeechAnalyzer is
   available. If the listening engine already produced speech, a later failure
   does not replace that transcript. Stop-time CAF reread runs each engine that
   won a measure, plus the engine that listened, and combines them. An engine
   that won no measure stays out of that reread. Line text stays from the word engine.
   If no local engine can load, listening fails closed. Meeting audio never leaves
   the iPhone. Engines that detect language tag each line. When an engine does not,
   on-device text detection may name the language of that line. Unknown stays
   unknown rather than translating. One locale lane runs at a time, chosen by
   measured confidence. Interpretation may quote
   captured lines and retrieved knowledge cards; it does not invent decisions or
   speaker names. Speaker changes are clustered on-device when a local diarization
   model loads; overlapping windows keep the same anonymous cluster when the same
   voice occupies the overlap. Voice prints from pitch, harmonic strength, and
   spectrum then merge clusters that belong to the same speaker, even when the
   windows did not overlap. Extra clusters merge into a stable speaker when the
   extra voice is not clearly different, so a two-person recording cannot keep
   Speaker 3 and Speaker 4. `numClusters` stays automatic. Each transcript line
   stays whole and is assigned by overlap with those spans. Otherwise turns follow
   pauses, and a pause stays a new turn rather than a new person. When the
   diarizer is unavailable, line voice prints still separate distinct voices.
   A line the diarizer did not cover keeps the previous speaker. A returning
   voice keeps its earlier cluster even when the windows did not overlap.
   After assignment, line voice prints merge speaker numbers that are not
   clearly different voices. A line whose voice print clearly matches another
   speaker moves to that speaker. Turns and chat bubbles are rebuilt from those
   speaker indices, so two voices cannot share one bubble. A missing line end
   covers the spoken words, not the silence until the next speaker. The live
   partial line follows the voice speaking now. A missing speaker index displays
   as Speaker 1, never as the turn number. Diarization clustering uses the
   library default threshold so one conversation is not split into extra speakers.
   Labels stay anonymous (`Speaker 1`,
   `Speaker 2`) until the user types a name, and that name applies to the speaker
   across the meeting. The same tap also runs an on-device sound analyzer: the
   screen says Voice detected or Music detected as soon as the frames support it,
   and laughter, coughs, screams, and similar sounds are stored on the meeting.
   Room noise that lifts zero crossings does not hide a pitched voice. Interjections stay their own short turns. The meeting listener
   and the stage coach cannot hold the microphone at the same time. Stop and Interpret
   persists the meeting before the recap opens. The rooted interpreter is the default.
   A later local child model may use the same tools; ungrounded notes are rejected.

## The pitch agent seam (neural engine ready)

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

- **Today:** `TaktHeuristicPitchPacingEngine` (position-weighted shares, per-slide floor
  via water-filling, largest-remainder rounding — allocations always sum exactly to the
  talk total) and `TaktTemplatePitchWriter` (role/tone-keyed rhetorical templates:
  opening/core/closing × keynote/investor/lecture/celebration).
  `TaktPitchDeckComposer` runs both concurrently, applies role-based default emphasis
  (closings run long, openings tight — explicit user emphasis always wins), validates
  1:1 slide coverage, and returns a `TaktPitchDeck` with `averageSecondsPerSlide`.
  `Preset(pitchDeck:name:)` turns a deck into a runnable preset with each slide's **hook
  as the live speaker note** — the generated pitch appears on the timer at exactly the
  right moment.
- **Tomorrow:** a neural engine (Core ML / Foundation Models on the ANE) conforms to the
  same two protocols. Vision over slide renders lands in `TaktPitchSlide.text`
  (OCR/vision-extracted slide content); a content-aware model additionally sets
  per-slide `emphasis` and titles for the pacer, and writes hooks/bullets for the
  writer. One swap at the composer call site; keep the template implementations as the
  offline/model-unavailable fallback. Already text-aware: core slides with known text
  get a "don't read it verbatim" coaching bullet, and every speaker note carries its
  time target (`Target ~M:SS — …`).

Rules for neural implementations: keep both protocols `Sendable`; run inference off the
main actor; emit structured output that validates against `TaktSlidePitch` (1:1 slide
coverage or throw `.slideCoverageMismatch` via the composer); honor
`minimumSecondsPerSlide`; stay deterministic for identical inputs (seed any sampling);
degrade to the template writer rather than failing the whole compose.

## Rehearsal coach (ears → judgment → mouth)

The vocal interface is four objects with one job each. Mixing them is how this becomes
slop: a view that transcribes, a policy that embeds, a synthesizer that tracks time.

```
FluidAudio / WhisperKit / SpeechAnalyzer / Apple         AVSpeechSynthesizer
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
  strongest measured local model, then the next engine that still meets the
  quality bar. Fails closed if no local path works.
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
TaktRoutedSpeechTranscriber (measured on-device engines, quality-bar fallback)
        │
        ▼
TaktMeetingRecord.lines  ──►  TaktMeetingTools  ──►  TaktRootedMeetingInterpreter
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
  and spectrum, so the same speaker is not split across windows. Extra clusters
  merge into a stable speaker when they are not a clearly different voice.
  A transcript line is never cut in half to chase a guessed speaker boundary.
  Missing models fall back to pause-based turns. Interjections such as "wait"
  or "hold on" stay their own turns. The interpreter may cite `Speaker N` or a name
  the user typed; it never maps a voice to a person. The live card reports voice
  and music as soon as they are heard, and stores laughter, coughs, screams, and
  similar sounds with the meeting. `TaktListenerStress` builds DSP and
  synthesized multi-voice fixtures, then scores word error, timed-line coverage,
  speaker stability, and sound-event hits per engine. Run `scripts/stress_listener.sh`
  on a Mac. The ranking used in production is the measured order from that harness.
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
- **Pitch brief:** Home and Plans compose a deck with `TaktPitchDeckComposer` and save
  `Preset(pitchDeck:)`, including talking points.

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
        slides ─────────────────────────────────────────────┐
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
4. **Growth vectors that compound the niche** (in rough order): slide-file import
  (PDF/PPTX → `TaktPitchBrief`), pace-fingerprint analytics on rehearsal recaps, tone-
  specific pacing curves, shareable rehearsal reports (Gantt PNG exists), Siri/Shortcuts
  start (exists), Live Activity (exists).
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
