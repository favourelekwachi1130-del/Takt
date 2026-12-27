import XCTest
@testable import PresentationTimer

/// Engine selection and fallback, without loading Core ML models or opening the mic.
final class TaktSpeechEngineTests: XCTestCase {

    private let allLinked = TaktSpeechEngineAvailability(
        fluidAudioLinked: true,
        whisperKitLinked: true,
        appleOnDeviceAvailable: true,
        speechAnalyzerAvailable: false,
        osMajorVersion: 17
    )

    private let ios26Analyzer = TaktSpeechEngineAvailability(
        fluidAudioLinked: true,
        whisperKitLinked: true,
        appleOnDeviceAvailable: true,
        speechAnalyzerAvailable: true,
        osMajorVersion: 26
    )

    func testAutomaticPrefersWhisperKitThenFluidAudioThenApple() {
        XCTAssertEqual(
            TaktSpeechEngineSelector.candidateOrder(
                for: .automatic,
                availability: allLinked,
                measurements: []
            ),
            [.whisperKit, .fluidAudio, .appleOnDevice]
        )
        XCTAssertEqual(
            TaktSpeechEngineSelector.preferredLinkedEngine(preference: .automatic, availability: allLinked),
            .whisperKit
        )
    }

    func testStrongestMeasuredEngineIsFirst() {
        let measurements = [
            TaktSpeechEngineMeasurement(kind: .whisperKit, wordErrorRate: 0.18, timedLineCoverage: 1, speakerStability: 0.9, loaded: true),
            TaktSpeechEngineMeasurement(kind: .speechAnalyzer, wordErrorRate: 0.11, timedLineCoverage: 1, speakerStability: 0.92, loaded: true),
            TaktSpeechEngineMeasurement(kind: .fluidAudio, wordErrorRate: 0.16, timedLineCoverage: 1, speakerStability: 0.88, loaded: true)
        ]
        XCTAssertEqual(
            TaktSpeechEngineSelector.candidateOrder(
                for: .automatic,
                availability: ios26Analyzer,
                measurements: measurements
            ).first,
            .speechAnalyzer
        )
        XCTAssertEqual(
            TaktSpeechEngineSelector.preferredLinkedEngine(
                preference: .automatic,
                availability: ios26Analyzer,
                measurements: measurements
            ),
            .speechAnalyzer
        )
    }

    func testEnginesWinDifferentMeasuresAndStayTogether() {
        let measurements = [
            TaktSpeechEngineMeasurement(kind: .whisperKit, wordErrorRate: 0.10, timedLineCoverage: 0.4, speakerStability: 0.7, loaded: true),
            TaktSpeechEngineMeasurement(kind: .fluidAudio, wordErrorRate: 0.22, timedLineCoverage: 0.6, speakerStability: 0.95, loaded: true),
            TaktSpeechEngineMeasurement(kind: .speechAnalyzer, wordErrorRate: 0.18, timedLineCoverage: 1, speakerStability: 0.8, loaded: true)
        ]
        let roles = TaktSpeechEngineQualityBar.roles(
            availability: ios26Analyzer,
            measurements: measurements
        )
        XCTAssertEqual(roles.words, .whisperKit)
        XCTAssertEqual(roles.timing, .speechAnalyzer)
        XCTAssertEqual(roles.speakerTiming, .fluidAudio)
        let order = TaktSpeechEngineSelector.candidateOrder(
            for: .automatic,
            availability: ios26Analyzer,
            measurements: measurements
        )
        XCTAssertEqual(order.first, .whisperKit)
        XCTAssertTrue(order.contains(.fluidAudio))
        XCTAssertTrue(order.contains(.speechAnalyzer))
    }

    func testUnmeasuredEngineStillJoinsForAMeasureItCanSupply() {
        let measurements = [
            TaktSpeechEngineMeasurement(kind: .whisperKit, wordErrorRate: 0.10, timedLineCoverage: 1, speakerStability: 0.9, loaded: true)
        ]
        let order = TaktSpeechEngineSelector.candidateOrder(
            for: .automatic,
            availability: ios26Analyzer,
            measurements: measurements
        )
        XCTAssertTrue(order.contains(.whisperKit))
        XCTAssertTrue(order.contains(.speechAnalyzer))
        XCTAssertTrue(order.contains(.fluidAudio))
    }

    func testSFSpeechRecognizerAbsentFromIOS26ChainWhenAnalyzerIsAvailable() {
        let order = TaktSpeechEngineSelector.candidateOrder(
            for: .automatic,
            availability: ios26Analyzer,
            measurements: []
        )
        XCTAssertFalse(order.contains(.appleOnDevice))
        XCTAssertTrue(order.contains(.speechAnalyzer))
        XCTAssertEqual(
            TaktSpeechEngineSelector.linkedCandidates(
                preference: .automatic,
                availability: ios26Analyzer,
                measurements: []
            ).contains(.appleOnDevice),
            false
        )
    }

    func testApplePathRemainsOnIOS26WhenAnalyzerCannotCoverTheLocale() {
        let availability = TaktSpeechEngineAvailability(
            fluidAudioLinked: true,
            whisperKitLinked: true,
            appleOnDeviceAvailable: true,
            speechAnalyzerAvailable: false,
            osMajorVersion: 26
        )
        let order = TaktSpeechEngineSelector.candidateOrder(
            for: .automatic,
            availability: availability,
            measurements: []
        )
        XCTAssertFalse(order.contains(.speechAnalyzer))
        XCTAssertTrue(order.contains(.appleOnDevice))
    }

    func testAlternateEngineUsesCompressedLargeTurbo() {
        XCTAssertEqual(TaktWhisperKitTranscriber.modelName, "large-v3-v20240930_turbo_632MB")
    }

    func testExplicitWhisperKitFallsBackToFluidAudioThenApple() {
        XCTAssertEqual(
            TaktSpeechEngineSelector.candidateOrder(
                for: .whisperKit,
                availability: allLinked,
                measurements: []
            ),
            [.whisperKit, .fluidAudio, .appleOnDevice]
        )
    }

    func testApplePreferenceDoesNotPromoteLocalModels() {
        XCTAssertEqual(
            TaktSpeechEngineSelector.candidateOrder(
                for: .appleOnDevice,
                availability: allLinked,
                measurements: []
            ),
            [.appleOnDevice]
        )
        XCTAssertEqual(
            TaktSpeechEngineSelector.linkedCandidates(preference: .appleOnDevice, availability: allLinked),
            [.appleOnDevice]
        )
        XCTAssertEqual(
            TaktSpeechEngineSelector.candidateOrder(
                for: .appleOnDevice,
                availability: ios26Analyzer,
                measurements: []
            ),
            [.speechAnalyzer]
        )
    }

    func testUnlinkedLocalEnginesAreSkipped() {
        let availability = TaktSpeechEngineAvailability(
            fluidAudioLinked: false,
            whisperKitLinked: true,
            appleOnDeviceAvailable: true,
            speechAnalyzerAvailable: false,
            osMajorVersion: 17
        )
        XCTAssertEqual(
            TaktSpeechEngineSelector.linkedCandidates(preference: .automatic, availability: availability),
            [.whisperKit, .appleOnDevice]
        )
        XCTAssertEqual(
            TaktSpeechEngineSelector.preferredLinkedEngine(preference: .fluidAudio, availability: availability),
            .whisperKit
        )
    }

    func testFallbackAfterFailedWhisperDownload() {
        XCTAssertEqual(
            TaktSpeechEngineSelector.fallbacks(
                after: .whisperKit,
                preference: .automatic,
                availability: allLinked,
                measurements: []
            ),
            [.fluidAudio, .appleOnDevice]
        )
    }

    func testFailClosedWhenNoLocalPathWorks() {
        let availability = TaktSpeechEngineAvailability(
            fluidAudioLinked: false,
            whisperKitLinked: false,
            appleOnDeviceAvailable: false,
            speechAnalyzerAvailable: false,
            osMajorVersion: 17
        )
        XCTAssertNil(
            TaktSpeechEngineSelector.preferredLinkedEngine(preference: .automatic, availability: availability)
        )
        XCTAssertTrue(
            TaktSpeechEngineSelector.linkedCandidates(preference: .automatic, availability: availability).isEmpty
        )
    }

    func testRoutedTranscriberUsesFirstEngineWhoseModelsPrepare() async throws {
        let fluid = FakePreparingEngine(name: "fluid", prepareError: nil, chunks: [
            TaktTranscriptChunk(text: "from fluid", isFinal: true)
        ])
        let whisper = FakePreparingEngine(name: "whisper", prepareError: nil, chunks: [
            TaktTranscriptChunk(text: "from whisper", isFinal: true)
        ])
        let apple = FakeEngine(chunks: [TaktTranscriptChunk(text: "from apple", isFinal: true)])
        let availability = allLinked
        let routed = TaktRoutedSpeechTranscriber(
            preferenceProvider: { .automatic },
            availabilityProvider: { availability },
            fluidAudio: fluid,
            whisperKit: whisper,
            apple: apple
        )

        let engine = try await routed.resolveEngine()
        XCTAssertTrue(engine is FakePreparingEngine)
        XCTAssertEqual((engine as? FakePreparingEngine)?.name, "whisper")
        XCTAssertEqual(whisper.prepareCount, 1)
        XCTAssertEqual(fluid.prepareCount, 0)
    }

    func testRoutedTranscriberFallsBackWhenLocalModelsFail() async throws {
        let fluid = FakePreparingEngine(
            name: "fluid",
            prepareError: TaktTranscriberError.localModelsUnavailable,
            chunks: []
        )
        let whisper = FakePreparingEngine(
            name: "whisper",
            prepareError: TaktTranscriberError.localModelsUnavailable,
            chunks: []
        )
        let apple = FakeEngine(chunks: [TaktTranscriptChunk(text: "from apple", isFinal: true)])
        let availability = allLinked
        let routed = TaktRoutedSpeechTranscriber(
            preferenceProvider: { .automatic },
            availabilityProvider: { availability },
            fluidAudio: fluid,
            whisperKit: whisper,
            apple: apple
        )

        let engine = try await routed.resolveEngine()
        XCTAssertTrue(engine is FakeEngine)
        XCTAssertEqual(fluid.prepareCount, 1)
        XCTAssertEqual(whisper.prepareCount, 1)
    }

    func testRoutedTranscriberFailsClosedWhenAppleAlsoUnavailable() async {
        let fluid = FakePreparingEngine(
            name: "fluid",
            prepareError: TaktTranscriberError.localModelsUnavailable,
            chunks: []
        )
        let whisper = FakePreparingEngine(
            name: "whisper",
            prepareError: TaktTranscriberError.localModelsUnavailable,
            chunks: []
        )
        let apple = FakeEngine(chunks: [])
        let routed = TaktRoutedSpeechTranscriber(
            preferenceProvider: { .automatic },
            availabilityProvider: {
                TaktSpeechEngineAvailability(
                    fluidAudioLinked: true,
                    whisperKitLinked: true,
                    appleOnDeviceAvailable: false,
                    speechAnalyzerAvailable: false,
                    osMajorVersion: 17
                )
            },
            fluidAudio: fluid,
            whisperKit: whisper,
            apple: apple
        )

        do {
            _ = try await routed.resolveEngine()
            XCTFail("Expected fail-closed error")
        } catch let error as TaktTranscriberError {
            XCTAssertEqual(error, .localModelsUnavailable)
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testResolveEngineFailsClosedWhenNothingIsLinked() async {
        let routed = TaktRoutedSpeechTranscriber(
            preferenceProvider: { .automatic },
            availabilityProvider: {
                TaktSpeechEngineAvailability(
                    fluidAudioLinked: false,
                    whisperKitLinked: false,
                    appleOnDeviceAvailable: false,
                    speechAnalyzerAvailable: false,
                    osMajorVersion: 17
                )
            },
            fluidAudio: FakePreparingEngine(name: "fluid", prepareError: nil, chunks: []),
            whisperKit: FakePreparingEngine(name: "whisper", prepareError: nil, chunks: []),
            apple: FakeEngine(chunks: [])
        )

        do {
            _ = try await routed.resolveEngine()
            XCTFail("Expected fail-closed error")
        } catch let error as TaktTranscriberError {
            XCTAssertEqual(error, .noOnDeviceEngineAvailable)
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testListeningLabelsHideSDKBrandNames() {
        for kind in TaktSpeechEngineKind.allCases {
            XCTAssertFalse(
                TaktUserFacingSpeechCopy.containsBrandName(kind.displayName),
                "Picker label leaked a brand: \(kind.displayName)"
            )
            XCTAssertFalse(
                TaktUserFacingSpeechCopy.containsBrandName(kind.settingsFooter),
                "Listening footer leaked a brand: \(kind.settingsFooter)"
            )
        }
        XCTAssertEqual(TaktSpeechEngineKind.automatic.displayName, "Enhanced")
        XCTAssertEqual(TaktSpeechEngineKind.fluidAudio.displayName, "Enhanced")
        XCTAssertEqual(TaktSpeechEngineKind.whisperKit.displayName, "Enhanced")
        XCTAssertEqual(TaktSpeechEngineKind.speechAnalyzer.displayName, "Enhanced")
        XCTAssertEqual(TaktSpeechEngineKind.appleOnDevice.displayName, "Apple on-device")
        XCTAssertEqual(TaktSpeechEngineKind.pickerCases, [.automatic, .appleOnDevice])
        XCTAssertEqual(TaktSpeechEngineKind.fluidAudio.pickerValue, .automatic)
        XCTAssertEqual(TaktSpeechEngineKind.whisperKit.pickerValue, .automatic)
        XCTAssertEqual(TaktSpeechEngineKind.speechAnalyzer.pickerValue, .automatic)
        XCTAssertFalse(TaktUserFacingSpeechCopy.containsBrandName("Enhanced"))
        XCTAssertTrue(TaktUserFacingSpeechCopy.containsBrandName("SpeechAnalyzer failed"))
    }

    func testSilenceFilterKeepsASpokenWindow() {
        XCTAssertTrue(TaktWhisperSegmentFilter.keep(text: "We should ship on Friday.", noSpeechProb: 0.91))
        XCTAssertFalse(TaktWhisperSegmentFilter.keep(text: "Thank you.", noSpeechProb: 0.91))
        XCTAssertFalse(TaktWhisperSegmentFilter.keep(text: "[BLANK_AUDIO]", noSpeechProb: 0.1))
        XCTAssertTrue(TaktWhisperSegmentFilter.keep(text: "Thank you.", noSpeechProb: 0.2))
    }

    func testRoutedStreamFallsBackWhenTheFirstEngineNeverHearsSpeech() async throws {
        let whisper = FakePreparingEngine(
            name: "whisper",
            prepareError: nil,
            chunks: [],
            streamError: TaktTranscriberError.localModelsUnavailable
        )
        let fluid = FakePreparingEngine(
            name: "fluid",
            prepareError: nil,
            chunks: [TaktTranscriptChunk(text: "from fluid", isFinal: true)]
        )
        let apple = FakeEngine(chunks: [TaktTranscriptChunk(text: "from apple", isFinal: true)])
        let availability = allLinked
        let routed = TaktRoutedSpeechTranscriber(
            preferenceProvider: { .automatic },
            availabilityProvider: { availability },
            fluidAudio: fluid,
            whisperKit: whisper,
            apple: apple
        )

        var heard: [String] = []
        for try await chunk in routed.transcriptStream(preferMagSafeListener: false, recordingURL: nil) {
            heard.append(chunk.text)
        }
        XCTAssertEqual(heard, ["from fluid"])
    }

    func testUserFacingSpeechCopyStripsBrandNamesFromErrors() {
        XCTAssertEqual(
            TaktUserFacingSpeechCopy.sanitized(
                "Listening stopped: WhisperKit failed to load",
                fallback: "Listening stopped. Meeting audio stayed on this iPhone."
            ),
            "Listening stopped. Meeting audio stayed on this iPhone."
        )
        XCTAssertEqual(
            TaktUserFacingSpeechCopy.sanitized(
                "Microphone access was denied. Enable it in Settings to listen.",
                fallback: "Listening stopped. Meeting audio stayed on this iPhone."
            ),
            "Microphone access was denied. Enable it in Settings to listen."
        )
    }

    func testSpeakerTurnsStayPauseBasedAndDoNotInventNames() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let lines = [
            TaktTranscriptLine(spokenAt: start, text: "Hello", isFinal: true),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(8), text: "Someone else", isFinal: true)
        ]
        let grouped = TaktTranscriptTurns.assign(lines)
        XCTAssertEqual(grouped.map(\.turnIndex), [0, 1])
        XCTAssertTrue(grouped.allSatisfy { $0.speakerLabel == nil })
        XCTAssertEqual(grouped.map { TaktSpeakerTurns.displayName(for: $0) }, ["Speaker 1", "Speaker 2"])
    }
}

private final class FakePreparingEngine: TaktSpeechModelPreparing, @unchecked Sendable {
    let name: String
    let prepareError: Error?
    let chunks: [TaktTranscriptChunk]
    let streamError: Error?
    private(set) var prepareCount = 0

    init(name: String, prepareError: Error?, chunks: [TaktTranscriptChunk], streamError: Error? = nil) {
        self.name = name
        self.prepareError = prepareError
        self.chunks = chunks
        self.streamError = streamError
    }

    func prepareModels() async throws {
        prepareCount += 1
        if let prepareError {
            throw prepareError
        }
    }

    func transcriptStream(
        preferMagSafeListener: Bool,
        recordingURL: URL?
    ) -> AsyncThrowingStream<TaktTranscriptChunk, Error> {
        AsyncThrowingStream { continuation in
            if let streamError {
                continuation.finish(throwing: streamError)
                return
            }
            for chunk in chunks {
                continuation.yield(chunk)
            }
            continuation.finish()
        }
    }
}

private final class FakeEngine: TaktSpeechTranscribing, @unchecked Sendable {
    let chunks: [TaktTranscriptChunk]

    init(chunks: [TaktTranscriptChunk]) {
        self.chunks = chunks
    }

    func transcriptStream(
        preferMagSafeListener: Bool,
        recordingURL: URL?
    ) -> AsyncThrowingStream<TaktTranscriptChunk, Error> {
        AsyncThrowingStream { continuation in
            for chunk in chunks {
                continuation.yield(chunk)
            }
            continuation.finish()
        }
    }
}
