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
enum TaktTranscriptCoverage {
    static let trailingGapSeconds: TimeInterval = 90
    static let openingGapSeconds: TimeInterval = 180

    static func needsFileReread(
        liveLines: [TaktTranscriptLine],
        startedAt: Date,
        endedAt: Date,
        recordingDuration: TimeInterval,
        lastLiveCaptureAt: Date?
    ) -> Bool {
        let finals = liveLines.filter {
            $0.isFinal && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if recordingDuration <= 1.5 {
            return finals.isEmpty && recordingDuration > 1.5
        }
        if finals.isEmpty {
            return true
        }
        if let lastLiveCaptureAt, endedAt.timeIntervalSince(lastLiveCaptureAt) > trailingGapSeconds {
            return true
        }
        if recordingDuration > 10 * 60,
           let first = finals.first {
            let openingGap = first.spokenAt.timeIntervalSince(startedAt)
            if openingGap > openingGapSeconds, openingGap > recordingDuration * 0.25 {
                return true
            }
        }
        if lastLiveCaptureAt == nil, let last = finals.last {
            let uncovered = endedAt.timeIntervalSince(last.spokenAt)
            if uncovered > max(trailingGapSeconds, recordingDuration * 0.35) {
                return true
            }
        }
        return false
    }
}
