import Foundation

/// Cues emitted by the engine (two pacing cues per segment, then segment end, then session end).
enum TimerCue: Equatable, Sendable {
    case firstPacing(segmentIndex: Int)
    case secondPacing(segmentIndex: Int)
    case segmentEnd(segmentIndex: Int)
    case sessionComplete
}

/// High-level run state for the presentation timer.
enum TimerRunState: Equatable, Sendable {
    case idle
    case running
    case paused
    case completed
}

/// Single source of truth for elapsed time, segment index, and cue thresholds.
///
/// Uses wall-clock deltas while running so background/foreground transitions stay consistent
/// when the app updates `tick(now:)` on resume.
final class TimerEngine: ObservableObject {
    @Published private(set) var runState: TimerRunState = .idle
    @Published private(set) var currentSegmentIndex: Int = 0
    /// Elapsed time within the current segment (may exceed duration until processed).
    ///
    /// Deliberately **not** `@Published`: it changes every tick (1 Hz) and would invalidate every
    /// view observing the engine. Countdown UI refreshes from its own 1 Hz beat instead; only
    /// semantic transitions (`runState`, `currentSegmentIndex`) are published.
    private(set) var elapsedInCurrentSegment: TimeInterval = 0
    /// Monotonic segment durations from the active preset.
    private(set) var segments: [Segment] = []
    /// First pacing cue threshold (fraction of segment length). From Settings.
    private(set) var firstCueFraction: Double = 0.75
    /// Second pacing cue threshold (fraction of segment length). From Settings.
    private(set) var secondCueFraction: Double = 0.9
    /// Wall-clock start of the current session (for summary stats).
    private(set) var sessionStartedAt: Date?
    /// Wall time spent in each completed segment (same order as `segments` indices), for rehearsal recap.
    @Published private(set) var completedSegmentActualElapsed: [TimeInterval] = []
    /// Last frozen timing sample. UI, widgets, notifications, coach, and recap read this.
    private(set) var recordedTiming: TaktTimingRecord?
    /// Instant the session completed or was stopped. Recap uses this so session time cannot grow after the talk ends.
    private(set) var sessionEndedAt: Date?

    private var lastTickDate: Date?
    /// Per-segment flags so each cue fires once per segment.
    private var firedFirstPacing: Set<Int> = []
    private var firedSecondPacing: Set<Int> = []
    private var firedEnd: Set<Int> = []

    /// Injectable time source — production uses the wall clock; tests drive a manual clock
    /// so cue timing is verified without sleeping. Architecture: see docs/ARCHITECTURE.md.
    private let nowProvider: () -> Date

    init(nowProvider: @escaping () -> Date = Date.init) {
        self.nowProvider = nowProvider
    }

    var currentSegment: Segment? {
        guard segments.indices.contains(currentSegmentIndex) else { return nil }
        return segments[currentSegmentIndex]
    }

    var currentSegmentDuration: TimeInterval {
        currentSegment?.durationSeconds ?? 0
    }

    var remainingInSegment: TimeInterval {
        max(0, currentSegmentDuration - elapsedInCurrentSegment)
    }

    /// Remaining time in the whole talk: this segment plus every later segment.
    var remainingInTalk: TimeInterval {
        guard !segments.isEmpty, currentSegmentIndex < segments.count else { return 0 }
        let later = segments.suffix(from: currentSegmentIndex + 1).reduce(0) { $0 + $1.durationSeconds }
        return remainingInSegment + later
    }

    /// Planned length of the loaded talk.
    var plannedTalkDuration: TimeInterval {
        segments.reduce(0) { $0 + $1.durationSeconds }
    }

    /// 0...1 progress within current segment, from the same remaining the countdown shows.
    var progressInSegment: Double {
        TaktTimeDisplay.progress(remaining: remainingInSegment, duration: currentSegmentDuration)
    }

    /// 0...1 progress through the whole talk.
    var progressInTalk: Double {
        TaktTimeDisplay.progress(remaining: remainingInTalk, duration: plannedTalkDuration)
    }

    /// Elapsed wall-clock time since `start()`. After completion, frozen at `sessionEndedAt`.
    func sessionWallElapsed(at now: Date? = nil) -> TimeInterval? {
        guard let s = sessionStartedAt else { return nil }
        let end = sessionEndedAt ?? now ?? nowProvider()
        return max(0, end.timeIntervalSince(s))
    }

    /// Ticks if running, then stores one sample. Call this before any path reads time.
    @discardableResult
    func recordTiming(at now: Date? = nil) -> TaktTimingRecord {
        let sampledAt = now ?? nowProvider()
        if runState == .running {
            _ = tick(now: sampledAt)
        }
        let record = makeTimingRecord(at: sampledAt)
        recordedTiming = record
        return record
    }

    /// Loads segments and resets to idle (does not start). Cue positions come from Settings.
    func loadPreset(_ preset: Preset) {
        stop(resetToIdle: true)
        firstCueFraction = TaktUserSettings.resolvedFirstCueFraction
        secondCueFraction = TaktUserSettings.resolvedSecondCueFraction
        segments = preset.segments.filter { $0.durationSeconds > 0 }
        if segments.isEmpty {
            runState = .idle
            return
        }
        currentSegmentIndex = 0
        elapsedInCurrentSegment = 0
        firedFirstPacing = []
        firedSecondPacing = []
        firedEnd = []
        lastTickDate = nil
        sessionStartedAt = nil
        sessionEndedAt = nil
        completedSegmentActualElapsed = []
        runState = .idle
        recordedTiming = makeTimingRecord(at: nowProvider())
    }

    /// Restores a talk that was running when the process died. Wall-clock catch-up
    /// happens on the next `tick` / `recordTiming` if the talk was running.
    func restore(
        preset: Preset,
        runState restoredState: TimerRunState,
        segmentIndex: Int,
        elapsedInSegment: TimeInterval,
        sessionStartedAt: Date?,
        sessionEndedAt: Date?,
        completedSegmentActualElapsed: [TimeInterval],
        sampledAt: Date
    ) {
        loadPreset(preset)
        guard !segments.isEmpty else { return }
        currentSegmentIndex = min(max(segmentIndex, 0), segments.count - 1)
        elapsedInCurrentSegment = max(0, elapsedInSegment)
        self.sessionStartedAt = sessionStartedAt
        self.sessionEndedAt = sessionEndedAt
        self.completedSegmentActualElapsed = completedSegmentActualElapsed
        markFiredCuesThroughCurrentElapsed()
        switch restoredState {
        case .running:
            lastTickDate = sampledAt
            runState = .running
            recordedTiming = makeTimingRecord(at: sampledAt)
            _ = tick(now: nowProvider())
        case .paused:
            lastTickDate = nil
            runState = .paused
            recordedTiming = makeTimingRecord(at: nowProvider())
        case .completed:
            lastTickDate = nil
            runState = .completed
            if self.sessionEndedAt == nil {
                self.sessionEndedAt = sampledAt
            }
            recordedTiming = makeTimingRecord(at: nowProvider())
        case .idle:
            runState = .idle
            recordedTiming = makeTimingRecord(at: nowProvider())
        }
    }

    /// Starts or restarts from the first segment.
    func start() {
        guard !segments.isEmpty else { return }
        currentSegmentIndex = 0
        elapsedInCurrentSegment = 0
        firedFirstPacing = []
        firedSecondPacing = []
        firedEnd = []
        completedSegmentActualElapsed = []
        let now = nowProvider()
        lastTickDate = now
        sessionStartedAt = now
        sessionEndedAt = nil
        runState = .running
        recordedTiming = makeTimingRecord(at: now)
    }

    func pause() {
        guard runState == .running else { return }
        let now = nowProvider()
        consolidateElapsed(to: now)
        lastTickDate = nil
        runState = .paused
        recordedTiming = makeTimingRecord(at: now)
    }

    func resume() {
        guard runState == .paused, !segments.isEmpty else { return }
        let now = nowProvider()
        lastTickDate = now
        runState = .running
        recordedTiming = makeTimingRecord(at: now)
    }

    /// Ends the current segment now and records the time actually spent.
    /// Uses the same clock as `tick`. Returns the cues a natural segment end would emit.
    @discardableResult
    func skipToNextSegment(at now: Date? = nil) -> [TimerCue] {
        let sampledAt = now ?? nowProvider()
        guard runState == .running || runState == .paused else { return [] }
        if runState == .running {
            consolidateElapsed(to: sampledAt)
        }
        guard segments.indices.contains(currentSegmentIndex) else { return [] }

        var cues: [TimerCue] = []
        let idx = currentSegmentIndex
        if !firedEnd.contains(idx) {
            firedEnd.insert(idx)
            completedSegmentActualElapsed.append(elapsedInCurrentSegment)
            cues.append(.segmentEnd(segmentIndex: idx))
        }

        let next = idx + 1
        if next >= segments.count {
            elapsedInCurrentSegment = currentSegmentDuration
            lastTickDate = nil
            sessionEndedAt = sampledAt
            runState = .completed
            cues.append(.sessionComplete)
            recordedTiming = makeTimingRecord(at: sampledAt)
            return cues
        }

        currentSegmentIndex = next
        elapsedInCurrentSegment = 0
        if runState == .running {
            lastTickDate = sampledAt
        }
        recordedTiming = makeTimingRecord(at: sampledAt)
        return cues
    }

    /// Stops and optionally clears to idle (no preset).
    func stop(resetToIdle: Bool = false) {
        let now = nowProvider()
        if runState == .running {
            consolidateElapsed(to: now)
        }
        lastTickDate = nil
        if resetToIdle {
            sessionStartedAt = nil
            sessionEndedAt = nil
        } else if sessionStartedAt != nil, sessionEndedAt == nil {
            sessionEndedAt = now
        }
        runState = resetToIdle || segments.isEmpty ? .idle : .completed
        if resetToIdle {
            segments = []
            currentSegmentIndex = 0
            elapsedInCurrentSegment = 0
            firedFirstPacing = []
            firedSecondPacing = []
            firedEnd = []
            completedSegmentActualElapsed = []
        }
        recordedTiming = makeTimingRecord(at: now)
    }

    /// Call from a 1 Hz timer or on scene phase active; returns emitted cues in order.
    func tick(now: Date = .now) -> [TimerCue] {
        guard runState == .running else {
            recordedTiming = makeTimingRecord(at: now)
            return []
        }
        consolidateElapsed(to: now)

        var cues: [TimerCue] = []

        while runState == .running {
            guard let seg = currentSegment else {
                sessionEndedAt = now
                runState = .completed
                cues.append(.sessionComplete)
                recordedTiming = makeTimingRecord(at: now)
                return cues
            }

            let duration = seg.durationSeconds
            let idx = currentSegmentIndex
            let tFirst = firstCueFraction * duration
            let tSecond = secondCueFraction * duration
            let secondEffective = max(tSecond, tFirst + 0.001)

            if elapsedInCurrentSegment >= tFirst, !firedFirstPacing.contains(idx) {
                firedFirstPacing.insert(idx)
                cues.append(.firstPacing(segmentIndex: idx))
            }

            if elapsedInCurrentSegment >= secondEffective, !firedSecondPacing.contains(idx) {
                firedSecondPacing.insert(idx)
                cues.append(.secondPacing(segmentIndex: idx))
            }

            if elapsedInCurrentSegment < duration { break }

            if !firedEnd.contains(idx) {
                firedEnd.insert(idx)
                completedSegmentActualElapsed.append(elapsedInCurrentSegment)
                cues.append(.segmentEnd(segmentIndex: idx))
            }

            let overflow = elapsedInCurrentSegment - duration
            let next = idx + 1
            if next >= segments.count {
                elapsedInCurrentSegment = duration
                lastTickDate = nil
                sessionEndedAt = now
                runState = .completed
                cues.append(.sessionComplete)
                recordedTiming = makeTimingRecord(at: now)
                return cues
            }

            currentSegmentIndex = next
            elapsedInCurrentSegment = overflow
            // Keep the tick's clock. Resetting to `nowProvider()` mixed two clocks
            // and made the next remaining sample jump.
            lastTickDate = now
        }

        recordedTiming = makeTimingRecord(at: now)
        return cues
    }

    private func makeTimingRecord(at sampledAt: Date) -> TaktTimingRecord {
        let remainingSegment = remainingInSegment
        let remainingTalk = remainingInTalk
        let running = runState == .running
        return TaktTimingRecord(
            sampledAt: sampledAt,
            runState: runState,
            segmentIndex: currentSegmentIndex,
            segmentCount: segments.count,
            segmentTitle: currentSegment?.title ?? "",
            segmentDuration: currentSegmentDuration,
            elapsedInSegment: elapsedInCurrentSegment,
            remainingInSegment: remainingSegment,
            remainingInTalk: remainingTalk,
            plannedTalkDuration: plannedTalkDuration,
            sessionWallElapsed: sessionWallElapsed(at: sampledAt),
            segmentEndDate: running ? sampledAt.addingTimeInterval(remainingSegment) : nil,
            talkEndDate: running ? sampledAt.addingTimeInterval(remainingTalk) : nil,
            displaySegmentSeconds: TaktTimeDisplay.countdownSeconds(remainingSegment),
            displayTalkSeconds: TaktTimeDisplay.countdownSeconds(remainingTalk),
            progressInSegment: progressInSegment,
            progressInTalk: progressInTalk,
            completedSegmentActualElapsed: completedSegmentActualElapsed
        )
    }

    private func consolidateElapsed(to now: Date) {
        guard runState == .running, let last = lastTickDate else { return }
        let delta = now.timeIntervalSince(last)
        lastTickDate = now
        elapsedInCurrentSegment += delta
    }

    private func markFiredCuesThroughCurrentElapsed() {
        for index in 0..<currentSegmentIndex {
            firedFirstPacing.insert(index)
            firedSecondPacing.insert(index)
            firedEnd.insert(index)
        }
        guard let segment = currentSegment else { return }
        let duration = segment.durationSeconds
        let tFirst = firstCueFraction * duration
        let tSecond = max(secondCueFraction * duration, tFirst + 0.001)
        if elapsedInCurrentSegment >= tFirst {
            firedFirstPacing.insert(currentSegmentIndex)
        }
        if elapsedInCurrentSegment >= tSecond {
            firedSecondPacing.insert(currentSegmentIndex)
        }
        if elapsedInCurrentSegment >= duration {
            firedEnd.insert(currentSegmentIndex)
        }
    }
}
