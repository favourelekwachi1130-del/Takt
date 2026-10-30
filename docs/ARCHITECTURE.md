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
│  — coordinates domain ↔ infrastructure, coalesces side effects   │
├──────────────────────────────────────────────────────────────────┤
│ Domain (pure Swift, no SwiftUI / no I/O / deterministic)         │
│  TimerEngine (+ injected clock)  TaktPitchPacingEngine           │
│  Models/Preset  Services/TaktPresetURL  TaktPresetMermaid        │
│  — fully unit-testable without a simulator                       │
├──────────────────────────────────────────────────────────────────┤
│ Infrastructure                                                   │
│  App Group defaults (TaktAppGroup)  CloudKit  ActivityKit        │
│  AVAudioSession  UserNotifications  WidgetKit (extension target) │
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
3. **Event-driven sync.** `TaktWidgetSyncService` pushes to the App Group / Live Activity
   / WidgetKit only when a semantic fingerprint changes, plus a 20 s safety re-push.
   The Island, lock screen, and widgets count down natively from `segmentEndDate`
   (`Text(_, style: .timer)`) — the app never pushes per-second.
4. **Coalesced persistence.** `PresetStore` collapses edit bursts into one encode + atomic
   write + index publish per 250 ms of quiet; `flushSaves()` runs on backgrounding so the
   debounce window never loses data.
5. **Deterministic domain.** The engine takes a `nowProvider` clock; the pacing engine is
   pure. Everything in the domain layer is testable without sleeping or a simulator.

## The pitch-pacing seam (neural engine ready)

`Engine/TaktPitchPacing.swift` defines the contract the upcoming **AI neural pitch
engine** will implement:

```swift
protocol TaktPitchPacingEngine: Sendable {
    func pacingPlan(for request: TaktPitchPacingRequest) async throws -> TaktPitchPacingPlan
}
```

- **Today:** `TaktHeuristicPitchPacingEngine` — on-device, O(n), deterministic. Slides are
  weighted by position (title/outro shorter, core longer) × per-slide `emphasis`, floored
  at a per-slide minimum via water-filling, and rounded by largest-remainder so
  allocations **always sum exactly to the talk total**. The plan carries
  `averageSecondsPerSlide` — the number a speaker rehearses against.
- **Tomorrow:** `TaktNeuralPitchPacingEngine` (Core ML / ANE) analyzes slide content,
  sets per-slide `emphasis` (and possibly titles), and either delegates the distribution
  to the same water-fill or returns its own plan. Same protocol, same errors, one swap at
  the call site. `Preset(pacingPlan:name:)` already turns any plan into a runnable preset.

Rules for the neural implementation: keep the protocol `Sendable`, run inference off the
main actor, honor `minimumSecondsPerSlide` (or throw `.infeasibleMinimum`), and stay
deterministic for identical inputs (seed any sampling).

## Performance budget (per session, before → after)

| Cost center | Before | After | Reduction |
| --- | --- | --- | --- |
| View tree re-renders during a run | Whole TabView shell + Home + overlay @ 1 Hz | 2 small views @ 1 Hz; rest on transitions | ~10× |
| Live Activity updates | 60 / min (per-second `Activity.update`) | ~3 / min (20 s safety) + transitions | ~18× |
| Widget timeline reloads | Every 15 s (`reloadAllTimelines`) | Semantic changes only, one kind | ~100× for typical talks |
| App Group snapshot writes | 60 / min | ~3 / min | ~20× |
| Editor disk writes | Full encode + 2 writes per keystroke | One per 250 ms quiet window | 10–50× while typing |
| AVAudioSession queries | 60 / min poll | Route-change notifications only | ~∞ |

Throughput baselines live in `PresentationTimerTests/TaktPerformanceTests.swift`
(`measure`-based; set baselines in Xcode and let CI flag regressions).

## Data flow during a session

```
start → TimerEngine.start()                       (domain, clock-stamped)
1 Hz  → MiniTimerOverlay | RunSessionView beat → engine.tick(now:)
      → cues (haptics/sound) + local label refresh
      → TaktWidgetSyncService.syncSession
          fingerprint unchanged → return (no I/O)
          changed / 20 s       → snapshot → App Group → Live Activity → widget reload
edit  → PresetStore.upsert → scheduleSave → (250 ms quiet) → encode+write+index+cloud
bg    → scenePhase .background → flushSaves() + notification reschedule + sync
```

## Testing strategy

- **Domain:** exhaustive unit tests, no simulator — engine cue timing (manual clock),
  URL round-trips, pacing-plan invariants (exact sums, floors, determinism), sync
  fingerprint decisions.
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
