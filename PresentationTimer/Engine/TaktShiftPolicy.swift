import Foundation

/// Scene phase persisted so a relaunch can tell a background kill from a
/// foreground force-quit. iOS does not report which of those happened.
enum TaktPersistedScenePhase: String, Codable, Sendable {
    case active
    case inactive
    case background
}

/// What Takt should do with an unfinished meeting after launch or a halt.
enum TaktListenResumeDecision: Equatable, Sendable {
    case autoResume
    case offerResume
    case blockedMagSafe
    case blockedMicrophone
    case blockedConsent
    case none
}

/// Pure resume policy. Tests do not need a live audio session or a process kill.
enum TaktListenResumePolicy {
    /// A heartbeat this recent still counts as the same live meeting.
    static let sameSessionWindow: TimeInterval = 20 * 60

    struct Inputs: Equatable, Sendable {
        var listeningWasActive: Bool
        var unfinishedMeeting: Bool
        var consentRecorded: Bool
        var microphoneGranted: Bool
        var source: TaktListenSource
        var magSafeConnected: Bool
        var magSafeIsCurrentInput: Bool
        var lastScenePhase: TaktPersistedScenePhase
        var lastHeartbeatAt: Date?
        var now: Date
        var userStopped: Bool
    }

    static func decision(_ inputs: Inputs) -> TaktListenResumeDecision {
        guard inputs.unfinishedMeeting, !inputs.userStopped else { return .none }
        guard inputs.consentRecorded else { return .blockedConsent }
        if inputs.source == .magSafeListener {
            guard inputs.magSafeConnected, inputs.magSafeIsCurrentInput else {
                return .blockedMagSafe
            }
        }
        guard inputs.microphoneGranted else { return .blockedMicrophone }

        let recent = isSameSession(lastHeartbeatAt: inputs.lastHeartbeatAt, now: inputs.now)
        if inputs.listeningWasActive, inputs.lastScenePhase == .background {
            return .autoResume
        }
        if inputs.listeningWasActive, recent {
            return .autoResume
        }
        return .offerResume
    }

    static func isSameSession(lastHeartbeatAt: Date?, now: Date) -> Bool {
        guard let lastHeartbeatAt else { return false }
        return now.timeIntervalSince(lastHeartbeatAt) <= sameSessionWindow
    }

    static func magSafeResumeAllowed(
        source: TaktListenSource,
        magSafeConnected: Bool,
        magSafeIsCurrentInput: Bool
    ) -> Bool {
        guard source == .magSafeListener else { return true }
        return magSafeConnected && magSafeIsCurrentInput
    }

    static func blockedMessage(for decision: TaktListenResumeDecision) -> String? {
        switch decision {
        case .autoResume, .offerResume, .none:
            return nil
        case .blockedMagSafe:
            return "The MagSafe listener is not the microphone. Listening stayed off so the phone mic is not treated as the hardware."
        case .blockedMicrophone:
            return "Microphone access is off. Enable it in Settings to resume listening."
        case .blockedConsent:
            return "Consent was not stored for this recording, so listening stayed off."
        }
    }
}

/// Keep the screen awake only while the person is looking at a live talk or meeting.
enum TaktIdleTimerPolicy {
    static func shouldKeepScreenAwake(
        sceneIsActive: Bool,
        lookingAtLiveTalk: Bool,
        lookingAtLiveMeeting: Bool
    ) -> Bool {
        sceneIsActive && (lookingAtLiveTalk || lookingAtLiveMeeting)
    }
}

/// Slow or stop UI work while the phone is locked. Island clocks run from dates.
enum TaktBackgroundWorkPolicy {
    static let foregroundClockSeconds: TimeInterval = 1
    static let backgroundPersistSeconds: TimeInterval = 15
    static let foregroundDiarizationSeconds: TimeInterval = 2
    static let backgroundDiarizationSeconds: TimeInterval = 8

    static func clockInterval(sceneIsActive: Bool) -> TimeInterval {
        sceneIsActive ? foregroundClockSeconds : backgroundPersistSeconds
    }

    static func diarizationInterval(sceneIsActive: Bool) -> TimeInterval {
        sceneIsActive ? foregroundDiarizationSeconds : backgroundDiarizationSeconds
    }

    static func shouldPublishUIClock(sceneIsActive: Bool) -> Bool {
        sceneIsActive
    }
}

/// Decide whether Stop must re-read the CAF. A complete live transcript is enough.
/// Coverage is the span of final `spokenAt` values from near `startedAt` through
/// near `endedAt`. A recent `lastLiveCaptureAt` only shows capture was still
/// writing; it does not prove the opening was kept.
enum TaktTranscriptCoverage {
    /// Long meetings may sit silent this long at either edge and still count as covered.
    static let trailingGapSeconds: TimeInterval = 90
    static let openingGapSeconds: TimeInterval = 90
    /// Short clips still need a few seconds of slack around the first and last line.
    static let minimumEdgeSlackSeconds: TimeInterval = 8
    static let shortRecordingSeconds: TimeInterval = 1.5

    /// How far the first or last final line may sit from an edge and still cover it.
    /// Scales with duration so an 80-second clip and an hour-plus meeting share one rule.
    static func edgeSlack(for recordingDuration: TimeInterval) -> TimeInterval {
        let scaled = recordingDuration * 0.25
        return min(openingGapSeconds, max(minimumEdgeSlackSeconds, scaled))
    }

    static func needsFileReread(
        liveLines: [TaktTranscriptLine],
        startedAt: Date,
        endedAt: Date,
        recordingDuration: TimeInterval,
        lastLiveCaptureAt: Date?
    ) -> Bool {
        let finals = liveLines
            .filter {
                $0.isFinal && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            .sorted { $0.spokenAt < $1.spokenAt }
        if recordingDuration <= shortRecordingSeconds {
            return false
        }
        if finals.isEmpty {
            return true
        }
        guard let first = finals.first, let last = finals.last else {
            return true
        }
        let slack = edgeSlack(for: recordingDuration)
        let openingGap = first.spokenAt.timeIntervalSince(startedAt)
        if openingGap > slack {
            return true
        }
        let trailingGap = endedAt.timeIntervalSince(last.spokenAt)
        if trailingGap > slack {
            return true
        }
        // A heartbeat that died long before Stop is extra evidence the file may hold more.
        // A fresh heartbeat never overrides a late first line or an early last line.
        if let lastLiveCaptureAt,
           endedAt.timeIntervalSince(lastLiveCaptureAt) > trailingGapSeconds {
            return true
        }
        return false
    }
}
