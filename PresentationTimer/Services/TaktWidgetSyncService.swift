import ActivityKit
import Foundation
import os.log
import WidgetKit

/// Pushes timer state to the App Group, Live Activities, and WidgetKit timelines.
///
/// **Event-driven:** the Dynamic Island, lock screen, and widgets count down natively from
/// `segmentEndDate` (`Text(_, style: .timer)`), so per-second pushes are pure cost — each
/// `Activity.update` is a cross-process, system-budgeted operation. We only push when the
/// semantic state changes (segment, pause, run state) plus a low-frequency safety re-push.
@MainActor
enum TaktWidgetSyncService {
    private static let logger = Logger(subsystem: "com.presentationtimer.PresentationTimer", category: "TaktWidgetSync")

    /// `StaticConfiguration(kind:)` of `TaktTimerLockWidget` — keep in sync with the widget extension.
    private static let widgetKind = "com.presentationtimer.timer"

    /// While nothing changed, re-push at this interval so a missed transition can never
    /// leave the Live Activity stale for long.
    static let safetyRepushInterval: TimeInterval = 20

    /// Semantic session state that widgets/Live Activities render. Excludes per-second values
    /// (`remainingSeconds`, `segmentEndDate`) which the system counts down on its own.
    struct PushFingerprint: Equatable, Sendable {
        var presetName: String
        var segmentIndex: Int
        var segmentCount: Int
        var segmentTitle: String
        var isPaused: Bool
        var runState: TimerRunState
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
        safetyInterval: TimeInterval = safetyRepushInterval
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

        // Catch up wall-clock elapsed whenever we publish state (foreground timer, background, or Island).
        // Without this, `remainingSeconds` freezes while suspended and Dynamic Island drifts from the in-app timer.
        if engine.runState == .running {
            _ = engine.tick(now: Date())
        }

        let segTitle = engine.currentSegment?.title ?? preset.name
        let fingerprint = PushFingerprint(
            presetName: preset.name,
            segmentIndex: engine.currentSegmentIndex,
            segmentCount: max(engine.segments.count, 1),
            segmentTitle: segTitle,
            isPaused: engine.runState == .paused,
            runState: engine.runState
        )

        let now = Date()
        guard shouldPush(
            fingerprint: fingerprint,
            lastFingerprint: lastFingerprint,
            lastPushAt: lastPushAt,
            now: now
        ) else { return }

        let semanticChange = fingerprint != lastFingerprint
        lastFingerprint = fingerprint
        lastPushAt = now

        let remaining = max(0, engine.remainingInSegment)
        let remainingInt = TaktTimeDisplay.countdownSeconds(remaining)
        let snap = TaktTimerSnapshot(
            updatedAt: now,
            sessionActive: true,
            presetName: preset.name,
            segmentTitle: segTitle,
            remainingSeconds: remainingInt,
            segmentEndDate: now.addingTimeInterval(remaining),
            segmentIndex: engine.currentSegmentIndex,
            segmentCount: max(engine.segments.count, 1),
            isPaused: engine.runState == .paused
        )
        snap.save()

        Task { @MainActor in
            await TaktLiveActivityController.shared.reconcileLiveActivity(
                engine: engine,
                snapshot: snap,
                presetName: preset.name
            )
        }

        // Widgets self-refresh on their own timeline policy and count down from
        // `segmentEndDate`; only wake them for semantic changes.
        if semanticChange {
            WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
        }
    }

    static func endSessionVisuals() {
        lastFingerprint = nil
        lastPushAt = .distantPast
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
            isPaused: false
        )
        idle.save()
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
    }
}

// MARK: - Live Activity (must run on main; Activity.request is synchronous throws)

@MainActor
private final class TaktLiveActivityController {
    static let shared = TaktLiveActivityController()

    private let log = Logger(subsystem: "com.presentationtimer.PresentationTimer", category: "LiveActivity")
    private var cached: Activity<TaktTimerAttributes>?

    func endAllLiveActivities() async {
        cached = nil
        guard #available(iOS 16.2, *) else { return }
        for activity in Activity<TaktTimerAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    func reconcileLiveActivity(
        engine: TimerEngine,
        snapshot: TaktTimerSnapshot,
        presetName: String
    ) async {
        guard #available(iOS 16.2, *) else { return }

        let auth = ActivityAuthorizationInfo()
        if !auth.areActivitiesEnabled {
            log.error("Live Activities are disabled (Settings → Takt → Live Activities, or system toggle).")
            return
        }

        let state = snapshot.contentState()
        let shouldShow: Bool = {
            switch engine.runState {
            case .running, .paused, .completed: return true
            case .idle: return false
            }
        }()

        if !shouldShow {
            await endAllLiveActivities()
            return
        }

        var existing = Activity<TaktTimerAttributes>.activities
        if existing.count > 1 {
            for extra in existing.dropFirst() {
                await extra.end(nil, dismissalPolicy: .immediate)
            }
            await Task.yield()
            existing = Activity<TaktTimerAttributes>.activities
        }
        if cached == nil {
            cached = existing.first
        }

        // Stale well past segment end so the system doesn’t clip updates; we push fresh state frequently.
        let stale = max(
            snapshot.segmentEndDate.addingTimeInterval(120),
            Date().addingTimeInterval(8 * 3600)
        )
        let content = ActivityContent(state: state, staleDate: stale)

        if cached == nil {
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
        } else {
            await cached?.update(content)
        }
    }
}
