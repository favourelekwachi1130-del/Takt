import ActivityKit
import Foundation
import os.log
import WidgetKit

/// Pushes timer state to the App Group, Live Activities, and WidgetKit timelines.
///
/// The Dynamic Island counts from the recorded segment end date, so a missed push
/// cannot freeze remaining time. Pushes still happen when the displayed second
/// changes, plus a short heartbeat while a talk is running, so segment changes land.
@MainActor
enum TaktWidgetSyncService {
    private static let logger = Logger(subsystem: "com.presentationtimer.PresentationTimer", category: "TaktWidgetSync")

    /// `StaticConfiguration(kind:)` of `TaktTimerLockWidget` — keep in sync with the widget extension.
    private static let widgetKind = "com.presentationtimer.timer"

    /// Unit tests host the app, and a meeting start would otherwise launch the
    /// widget extension on the Island. Tests stay inside the app process.
    fileprivate static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    /// Heartbeat while a talk is running. If these pushes stop, the Island goes stale
    /// and freezes instead of counting on its own after Takt is closed.
    static let safetyRepushInterval: TimeInterval = 5

    /// Session state that widgets/Live Activities render, including the displayed second
    /// so the Island can move without running an independent timer.
    struct PushFingerprint: Equatable, Sendable {
        var presetName: String
        var segmentIndex: Int
        var segmentCount: Int
        var segmentTitle: String
        var remainingSeconds: Int
        var isPaused: Bool
        var runState: TimerRunState
        var accentPaletteRaw: String
    }

    private static var lastFingerprint: PushFingerprint?
    private static var lastPushAt: Date = .distantPast

    /// Pure decision, unit-tested: push on first sync or semantic change; otherwise only
    /// after `safetyInterval` has elapsed since the last push.
    static func shouldPush(
        fingerprint: PushFingerprint,
        lastFingerprint: PushFingerprint?,
        lastPushAt: Date,
        now: Date,
        safetyInterval: TimeInterval = 5
    ) -> Bool {
        guard let lastFingerprint else { return true }
        if fingerprint != lastFingerprint { return true }
        return now.timeIntervalSince(lastPushAt) >= safetyInterval
    }

    static func syncSession(engine: TimerEngine, preset: Preset?, sessionActive: Bool) {
        guard sessionActive, let preset else {
            endSessionVisuals()
            return
        }

        // One recorded sample for widgets, Live Activity, and the in-app clock.
        let record = engine.recordTiming()
        if record.runState == .completed || record.runState == .idle {
            endSessionVisuals()
            return
        }
        let segTitle = record.segmentTitle.isEmpty ? preset.name : record.segmentTitle
        let fingerprint = PushFingerprint(
            presetName: preset.name,
            segmentIndex: record.segmentIndex,
            segmentCount: max(record.segmentCount, 1),
            segmentTitle: segTitle,
            remainingSeconds: record.displaySegmentSeconds,
            isPaused: record.runState == .paused,
            runState: record.runState,
            accentPaletteRaw: currentAccentPaletteRaw()
        )

        let now = record.sampledAt
        guard shouldPush(
            fingerprint: fingerprint,
            lastFingerprint: lastFingerprint,
            lastPushAt: lastPushAt,
            now: now
        ) else { return }

        let semanticChange = fingerprint != lastFingerprint
        lastFingerprint = fingerprint
        lastPushAt = now

        let snap = TaktTimerSnapshot(
            updatedAt: record.sampledAt,
            sessionActive: true,
            presetName: preset.name,
            segmentTitle: segTitle,
            remainingSeconds: record.displaySegmentSeconds,
            segmentEndDate: record.segmentEndDate ?? record.sampledAt.addingTimeInterval(record.remainingInSegment),
            segmentIndex: record.segmentIndex,
            segmentCount: max(record.segmentCount, 1),
            isPaused: record.runState == .paused,
            talkRemainingSeconds: record.displayTalkSeconds,
            talkEndDate: record.talkEndDate ?? record.sampledAt.addingTimeInterval(record.remainingInTalk),
            segmentDurationSeconds: max(0, Int(record.segmentDuration.rounded())),
            accentPaletteRaw: currentAccentPaletteRaw()
        )
        snap.save()

        // Request the Live Activity on this turn so leaving the app hands the session
        // to the Island instead of waiting for the next run-loop hop.
        TaktLiveActivityController.shared.startIfNeeded(
            engine: engine,
            snapshot: snap,
            presetName: preset.name
        )
        Task { @MainActor in
            await TaktLiveActivityController.shared.reconcileLiveActivity(
                engine: engine,
                snapshot: snap,
                presetName: preset.name
            )
        }

        // Widgets self-refresh on their own timeline policy and count down from
        // `segmentEndDate` until zero; only wake them for semantic changes.
        if semanticChange, !isRunningTests {
            WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
        }
    }

    /// One second after the current segment ends, the Island re-renders and holds 0:00
    /// instead of letting `timerInterval` jump back to the full duration.
    static let liveActivityStaleGrace: TimeInterval = 1

    /// Pure helper: a running segment stays live until it ends. The Island counts
    /// from `segmentEndDate` between pushes. A paused talk stays fresh so a long
    /// pause does not freeze the Island at the old remaining time.
    static func liveActivityStaleDate(
        talkEndDate: Date,
        segmentEndDate: Date,
        updatedAt: Date,
        isPaused: Bool = false,
        grace: TimeInterval = liveActivityStaleGrace
    ) -> Date {
        _ = talkEndDate
        if isPaused {
            return updatedAt.addingTimeInterval(8 * 3600)
        }
        return max(segmentEndDate, updatedAt).addingTimeInterval(grace)
    }

    static func currentAccentPaletteRaw() -> String {
        UserDefaults.standard.string(forKey: TaktUserSettings.accentPaletteKey) ?? "tangerine"
    }

    /// Meeting recording occupies the Island with the Takt mark instead of the system mic.
    static func syncMeeting(
        title: String,
        elapsed: TimeInterval,
        listening: Bool,
        startedAt: Date? = nil
    ) {
        let seconds = max(0, Int(elapsed.rounded(.down)))
        let start = startedAt ?? Date().addingTimeInterval(-elapsed)
        if listening {
            TaktMeetingLiveActivityController.shared.startIfNeeded(
                title: title,
                elapsedSeconds: seconds,
                startedAt: start,
                accentPaletteRaw: currentAccentPaletteRaw()
            )
            Task { @MainActor in
                await TaktMeetingLiveActivityController.shared.reconcile(
                    title: title,
                    elapsedSeconds: seconds,
                    startedAt: start,
                    accentPaletteRaw: currentAccentPaletteRaw()
                )
            }
        } else {
            Task { @MainActor in
                await TaktMeetingLiveActivityController.shared.endAll()
            }
        }
    }

    static func endMeetingVisuals() {
        Task { @MainActor in
            await TaktMeetingLiveActivityController.shared.endAll()
        }
    }

    static func endSessionVisuals() {
        lastFingerprint = nil
        lastPushAt = .distantPast
        TaktLiveActivityController.shared.invalidate()
        Task { @MainActor in
            await TaktLiveActivityController.shared.endAllLiveActivities()
        }
        let idle = TaktTimerSnapshot(
            updatedAt: .now,
            sessionActive: false,
            presetName: "Takt",
            segmentTitle: "No active talk",
            remainingSeconds: 0,
            segmentEndDate: .now,
            segmentIndex: 0,
            segmentCount: 0,
            isPaused: false,
            talkRemainingSeconds: 0,
            accentPaletteRaw: currentAccentPaletteRaw()
        )
        idle.save()
        if !isRunningTests {
            WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
        }
    }
}

// MARK: - Live Activity (must run on main; Activity.request is synchronous throws)

@MainActor
private final class TaktLiveActivityController {
    static let shared = TaktLiveActivityController()

    private let log = Logger(subsystem: "com.presentationtimer.PresentationTimer", category: "LiveActivity")
    private var cached: Activity<TaktTimerAttributes>?
    /// Bumped when a talk ends so a late in-flight update cannot start the Island again.
    private var epoch = 0

    func invalidate() {
        epoch += 1
        cached = nil
    }

    func endAllLiveActivities() async {
        cached = nil
        guard #available(iOS 16.2, *) else { return }
        for activity in Activity<TaktTimerAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
            log.debug("Live Activity ended.")
        }
    }

    /// Starts the Island immediately when a talk is live and no activity is cached.
    func startIfNeeded(
        engine: TimerEngine,
        snapshot: TaktTimerSnapshot,
        presetName: String
    ) {
        guard #available(iOS 16.2, *) else { return }
        guard !TaktWidgetSyncService.isRunningTests else { return }
        guard cached == nil, isLiveTalk(engine) else { return }
        // A leftover activity from a previous launch must be ended first so the Island
        // does not keep drawing with an old widget.
        guard Activity<TaktTimerAttributes>.activities.isEmpty else { return }
        let auth = ActivityAuthorizationInfo()
        guard auth.areActivitiesEnabled else { return }

        let state = snapshot.contentState()
        let stale = TaktWidgetSyncService.liveActivityStaleDate(
            talkEndDate: snapshot.talkEndDate,
            segmentEndDate: snapshot.segmentEndDate,
            updatedAt: snapshot.updatedAt,
            isPaused: snapshot.isPaused
        )
        let content = ActivityContent(state: state, staleDate: stale)
        do {
            cached = try Activity.request(
                attributes: TaktTimerAttributes(presetName: presetName),
                content: content,
                pushType: nil
            )
            log.debug("Live Activity started.")
        } catch {
            log.error("Live Activity request failed: \(error.localizedDescription, privacy: .public)")
            cached = nil
        }
    }

    func reconcileLiveActivity(
        engine: TimerEngine,
        snapshot: TaktTimerSnapshot,
        presetName: String
    ) async {
        guard #available(iOS 16.2, *) else { return }

        let started = epoch
        let auth = ActivityAuthorizationInfo()
        if !auth.areActivitiesEnabled {
            log.error("Live Activities are disabled (Settings → Takt → Live Activities, or system toggle).")
            return
        }

        let state = snapshot.contentState()
        guard isLiveTalk(engine), started == epoch else {
            await endAllLiveActivities()
            return
        }

        // Never reuse a Live Activity from an earlier install. The Island keeps
        // drawing with the widget that started it, including an old countdown
        // that jumps back to the full duration after the talk finishes.
        if cached == nil {
            await endAllLiveActivities()
        }

        // Stay fresh until this segment ends, then re-render at 0:00.
        let stale = TaktWidgetSyncService.liveActivityStaleDate(
            talkEndDate: snapshot.talkEndDate,
            segmentEndDate: snapshot.segmentEndDate,
            updatedAt: snapshot.updatedAt,
            isPaused: snapshot.isPaused
        )
        let content = ActivityContent(state: state, staleDate: stale)

        guard isLiveTalk(engine), started == epoch else {
            await endAllLiveActivities()
            return
        }

        if cached == nil {
            startIfNeeded(engine: engine, snapshot: snapshot, presetName: presetName)
        } else {
            await cached?.update(content)
        }

        if !isLiveTalk(engine) || started != epoch {
            await endAllLiveActivities()
        }
    }

    private func isLiveTalk(_ engine: TimerEngine) -> Bool {
        engine.runState == .running || engine.runState == .paused
    }
}

@MainActor
private final class TaktMeetingLiveActivityController {
    static let shared = TaktMeetingLiveActivityController()

    private let log = Logger(subsystem: "com.presentationtimer.PresentationTimer", category: "MeetingLiveActivity")
    private var cached: Activity<TaktMeetingAttributes>?

    func startIfNeeded(title: String, elapsedSeconds: Int, startedAt: Date, accentPaletteRaw: String) {
        guard #available(iOS 16.2, *) else { return }
        guard !TaktWidgetSyncService.isRunningTests else { return }
        guard cached == nil else { return }
        guard Activity<TaktMeetingAttributes>.activities.isEmpty else { return }
        let auth = ActivityAuthorizationInfo()
        guard auth.areActivitiesEnabled else { return }

        let state = TaktMeetingAttributes.ContentState(
            title: title,
            elapsedSeconds: elapsedSeconds,
            accentPaletteRaw: accentPaletteRaw,
            startedAt: startedAt
        )
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(8 * 3600))
        do {
            cached = try Activity.request(
                attributes: TaktMeetingAttributes(meetingTitle: title),
                content: content,
                pushType: nil
            )
            log.debug("Meeting Live Activity started.")
        } catch {
            log.error("Meeting Live Activity request failed: \(error.localizedDescription, privacy: .public)")
            cached = nil
        }
    }

    func reconcile(title: String, elapsedSeconds: Int, startedAt: Date, accentPaletteRaw: String) async {
        guard #available(iOS 16.2, *) else { return }
        let auth = ActivityAuthorizationInfo()
        if !auth.areActivitiesEnabled {
            log.error("Live Activities are disabled (Settings → Takt → Live Activities, or system toggle).")
            return
        }

        let state = TaktMeetingAttributes.ContentState(
            title: title,
            elapsedSeconds: elapsedSeconds,
            accentPaletteRaw: accentPaletteRaw,
            startedAt: startedAt
        )
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(8 * 3600))

        if cached == nil {
            await endAll()
            startIfNeeded(
                title: title,
                elapsedSeconds: elapsedSeconds,
                startedAt: startedAt,
                accentPaletteRaw: accentPaletteRaw
            )
        } else {
            await cached?.update(content)
        }
    }

    func endAll() async {
        cached = nil
        guard #available(iOS 16.2, *) else { return }
        for activity in Activity<TaktMeetingAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
            log.debug("Meeting Live Activity ended.")
        }
    }
}
