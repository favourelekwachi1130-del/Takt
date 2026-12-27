import XCTest
@testable import PresentationTimer

final class TaktMeetingToolsTests: XCTestCase {

    func testVerbatimTranscriptKeepsSlangAndIncompleteSentences() {
        let meeting = meeting(lines: [
            line("yo we gonna ship it tho", language: "en", offset: 1),
            line("idk maybe friday??", language: "en", offset: 2),
            line("wait—", language: "en", offset: 3)
        ])
        let tools = TaktMeetingTools(meeting: meeting)

        XCTAssertEqual(
            tools.fullVerbatimTranscript(),
            "yo we gonna ship it tho idk maybe friday?? wait—"
        )
        XCTAssertEqual(tools.messages().map(\.text), [
            "yo we gonna ship it tho",
            "idk maybe friday??",
            "wait—"
        ])
        XCTAssertFalse(tools.fullVerbatimTranscript().contains("going to"))
        XCTAssertFalse(tools.fullVerbatimTranscript().localizedCaseInsensitiveContains("I do not know"))
    }

    func testLanguageTagIsKeptAndUnknownIsNotTranslated() {
        let meeting = meeting(lines: [
            line("We decided to keep notes on device.", language: "en", offset: 1),
            line("On décide de garder ça ici.", language: "fr", offset: 2),
            line("vale, seguimos", language: nil, offset: 3)
        ])
        let tools = TaktMeetingTools(meeting: meeting)

        XCTAssertEqual(tools.messages().map(\.language), ["en", "fr", nil])
        XCTAssertEqual(tools.languagesPresent(), ["en", "fr", "und"])
        XCTAssertEqual(tools.fullVerbatimTranscript(), "We decided to keep notes on device. On décide de garder ça ici. vale, seguimos")
        XCTAssertFalse(tools.fullVerbatimTranscript().contains("We decide to keep that here"))
        XCTAssertEqual(TaktTranscriptLanguage.normalized("und"), nil)
        XCTAssertEqual(TaktTranscriptLanguage.normalized("es-MX"), "es")
        XCTAssertEqual(TaktTranscriptLanguage.normalized("english"), "en")
        XCTAssertEqual(TaktTranscriptLanguage.normalized("spa"), "es")
        XCTAssertEqual(TaktTranscriptLanguage.normalized("yue"), "yue")
        XCTAssertEqual(
            TaktTranscriptLanguage.carried(detected: nil, previous: "fr", text: "Oui."),
            "fr"
        )
        XCTAssertNil(
            TaktTranscriptLanguage.carried(
                detected: nil,
                previous: "fr",
                text: "This longer line stays unknown when the window could not name a language."
            )
        )
        XCTAssertEqual(
            TaktTranscriptLanguage.carried(detected: "de", previous: "fr", text: "Guten Morgen zusammen."),
            "de"
        )
        XCTAssertNil(
            TaktTranscriptLanguage.carried(
                detected: nil,
                previous: "fr",
                text: "Oui.",
                mixedMeeting: true
            )
        )
        XCTAssertEqual(TaktListenHints.terms(from: [
            TaktKnowledgeCard(
                id: UUID(),
                topic: "TaktDock",
                note: "listener",
                meetingID: nil,
                learnedAt: Date(),
                hitCount: 0,
                kind: .vocabulary,
                userEntered: true
            )
        ]), ["TaktDock", "listener"])
        XCTAssertEqual(
            TaktTranscriptAccuracy.wordErrorRate(
                reference: "we decided to ship",
                hypothesis: "we decided to ship"
            ),
            0,
            accuracy: 0.001
        )
        XCTAssertGreaterThan(
            TaktTranscriptAccuracy.wordErrorRate(
                reference: "we decided to ship",
                hypothesis: "we decided to wait"
            ),
            0
        )
        XCTAssertNil(meeting.lines[2].language)
    }

    func testIMessageGroupingClustersConsecutiveTurnsFromTheSameSpeaker() {
        let start = Date(timeIntervalSince1970: 500)
        let lines = [
            TaktTranscriptLine(spokenAt: start, text: "Kickoff is Monday.", isFinal: true, speakerIndex: 1, turnIndex: 0),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(1), text: "Bring the deck.", isFinal: true, speakerIndex: 1, turnIndex: 1),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(2), text: "Wait.", isFinal: true, speakerIndex: 2, turnIndex: 2),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(3), text: "Monday works.", isFinal: true, speakerIndex: 1, turnIndex: 3)
        ]

        let clusters = TaktMeetingChat.clusters(from: lines)

        XCTAssertEqual(clusters.count, 3)
        XCTAssertEqual(clusters[0].speakerIndex, 1)
        XCTAssertEqual(clusters[0].bubbles.map(\.text), ["Kickoff is Monday.", "Bring the deck."])
        XCTAssertEqual(clusters[1].speakerIndex, 2)
        XCTAssertEqual(clusters[1].bubbles.map(\.text), ["Wait."])
        XCTAssertEqual(clusters[2].speakerIndex, 1)
        XCTAssertEqual(clusters[2].bubbles.map(\.text), ["Monday works."])
        XCTAssertFalse(clusters[0].alignTrailing)
        XCTAssertTrue(clusters[1].alignTrailing)
        XCTAssertEqual(clusters[1].bubbles.count, 1)
    }

    func testTwoSpeakersInOneTurnStayInSeparateBubbles() {
        let start = Date(timeIntervalSince1970: 520)
        let lines = [
            TaktTranscriptLine(spokenAt: start, text: "Kickoff is Monday.", isFinal: true, speakerIndex: 1, turnIndex: 0),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(1), text: "Monday works.", isFinal: true, speakerIndex: 2, turnIndex: 0)
        ]

        let clusters = TaktMeetingChat.clusters(from: lines)

        XCTAssertEqual(clusters.count, 2)
        XCTAssertEqual(clusters[0].bubbles.map(\.text), ["Kickoff is Monday."])
        XCTAssertEqual(clusters[1].bubbles.map(\.text), ["Monday works."])
        XCTAssertEqual(clusters.map(\.speakerIndex), [1, 2])
    }

    func testPartialLineFollowsTheSpeakerTalkingNow() {
        let start = Date(timeIntervalSince1970: 540)
        let lines = [
            TaktTranscriptLine(spokenAt: start, text: "Kickoff is Monday.", isFinal: true, speakerIndex: 1, turnIndex: 0)
        ]
        let clusters = TaktMeetingChat.clusters(
            from: lines,
            partialText: "I can do Tuesday.",
            partialSpeakerIndex: 2,
            now: start.addingTimeInterval(2)
        )
        XCTAssertEqual(clusters.last?.speakerIndex, 2)
        XCTAssertEqual(clusters.last?.bubbles.last?.text, "I can do Tuesday.")
        XCTAssertEqual(clusters.last?.speakerLabel, "Speaker 2")
    }

    func testTranscriptDisplayTogglesAndSessionMemory() {
        TaktTranscriptDisplaySession.reset()
        var display = TaktTranscriptDisplay.default
        XCTAssertTrue(display.showsTimestamps)
        XCTAssertTrue(display.showsSpeakerLabels)
        XCTAssertTrue(display.prefersTypedNames)
        XCTAssertTrue(display.showsLanguageTags)
        XCTAssertFalse(display.collapsesClusters)

        display.toggleTimestamps()
        display.toggleSpeakerLabels()
        display.toggleLanguageTags()
        display.toggleNameStyle()
        display.toggleCollapsedClusters()
        XCTAssertFalse(display.showsTimestamps)
        XCTAssertFalse(display.showsSpeakerLabels)
        XCTAssertFalse(display.showsLanguageTags)
        XCTAssertFalse(display.prefersTypedNames)
        XCTAssertTrue(display.collapsesClusters)
        XCTAssertEqual(display.speakerLabel(displayName: "Riley", speakerIndex: 1), "Speaker 1")
        XCTAssertFalse(display.shouldShowLanguageTags(mixedLanguages: true))

        display.prefersTypedNames = true
        XCTAssertEqual(display.speakerLabel(displayName: "Riley", speakerIndex: 1), "Riley")

        let start = Date(timeIntervalSince1970: 700)
        let bubbles = [
            TaktChatBubble(
                id: UUID(),
                turnIndex: 0,
                speakerIndex: 1,
                speakerLabel: "Riley",
                lines: [TaktTranscriptLine(spokenAt: start, text: "Kickoff is Monday.", isFinal: true, speakerIndex: 1, turnIndex: 0)],
                isPartial: false
            ),
            TaktChatBubble(
                id: UUID(),
                turnIndex: 1,
                speakerIndex: 1,
                speakerLabel: "Riley",
                lines: [TaktTranscriptLine(spokenAt: start.addingTimeInterval(1), text: "Bring the deck.", isFinal: true, speakerIndex: 1, turnIndex: 1)],
                isPartial: false
            )
        ]
        XCTAssertEqual(display.visibleBubbles(bubbles, collapsed: true).map(\.text), ["Bring the deck."])
        XCTAssertEqual(display.hiddenBubbleCount(bubbles, collapsed: true), 1)
        XCTAssertEqual(display.visibleBubbles(bubbles, collapsed: false).count, 2)

        TaktTranscriptDisplaySession.current = display
        TaktTranscriptDisplaySession.tapTimeUsed = true
        XCTAssertEqual(TaktTranscriptDisplaySession.current, display)
        XCTAssertTrue(TaktTranscriptDisplaySession.tapTimeUsed)
        TaktTranscriptDisplaySession.reset()
        XCTAssertEqual(TaktTranscriptDisplaySession.current, .default)
        XCTAssertFalse(TaktTranscriptDisplaySession.tapTimeUsed)
    }

    func testHasTypedNamesOnlyWhenTheUserTypedASpeaker() {
        let start = Date(timeIntervalSince1970: 800)
        var lines = [
            TaktTranscriptLine(spokenAt: start, text: "Hello", isFinal: true, speakerIndex: 1, turnIndex: 0),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(1), text: "Wait.", isFinal: true, speakerIndex: 2, turnIndex: 1)
        ]
        XCTAssertFalse(TaktMeetingChat.hasTypedNames(in: lines))
        lines = TaktMeetingChat.rename(speakerIndex: 2, to: "Riley", in: lines)
        XCTAssertTrue(TaktMeetingChat.hasTypedNames(in: lines))
    }

    func testRenameAppliesToThatSpeakerAcrossTurns() {
        let start = Date(timeIntervalSince1970: 600)
        var lines = [
            TaktTranscriptLine(spokenAt: start, text: "Hello", isFinal: true, speakerIndex: 1, turnIndex: 0),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(1), text: "Wait.", isFinal: true, speakerIndex: 2, turnIndex: 1),
            TaktTranscriptLine(spokenAt: start.addingTimeInterval(2), text: "Still me", isFinal: true, speakerIndex: 1, turnIndex: 2)
        ]

        lines = TaktMeetingChat.rename(speakerIndex: 1, to: "Riley", in: lines)

        XCTAssertEqual(lines.map { TaktSpeakerTurns.displayName(for: $0) }, ["Riley", "Speaker 2", "Riley"])
        XCTAssertEqual(lines.map(\.speakerLabel), ["Riley", nil, "Riley"])
        XCTAssertEqual(lines.map(\.text), ["Hello", "Wait.", "Still me"])

        let tools = TaktMeetingTools(meeting: meeting(lines: lines))
        XCTAssertEqual(tools.speakers().map(\.label), ["Riley", "Speaker 2"])
        XCTAssertEqual(tools.messages(bySpeaker: 1).map(\.text), ["Hello", "Still me"])
    }

    func testInterpreterToolsReturnVerbatimQuotesAndSpeakerLabels() {
        var recorded = meeting(lines: [
            line("We decided to ship the listener in March.", language: "en", speakerIndex: 1, offset: 1),
            line("Wait.", language: "en", speakerIndex: 2, offset: 2),
            line("Who will own packaging?", language: "en", speakerIndex: 1, offset: 3)
        ])
        recorded.lines = TaktSpeakerTurns.assign(recorded.lines)
        let tools = TaktMeetingTools(meeting: recorded)

        XCTAssertEqual(tools.search("ship the listener").map(\.text), [
            "We decided to ship the listener in March."
        ])
        XCTAssertEqual(tools.search("Wait.").map(\.text), ["Wait."])
        XCTAssertEqual(
            tools.surroundingContext(for: recorded.lines[1].id, radius: 1).map(\.text),
            [
                "We decided to ship the listener in March.",
                "Wait.",
                "Who will own packaging?"
            ]
        )

        let interpretation = TaktRootedMeetingInterpreter().interpret(meeting: recorded, knowledge: [])
        XCTAssertEqual(interpretation.decisions.first?.text, "We decided to ship the listener in March.")
        XCTAssertEqual(interpretation.decisions.first?.sourceID, recorded.lines[0].id.uuidString)
        XCTAssertTrue(interpretation.decisions.first?.sourceLabel.contains(TaktSpeakerTurns.displayName(for: recorded.lines[0])) == true)
        XCTAssertEqual(tools.quote(for: recorded.lines[0]).text, recorded.lines[0].text)
        XCTAssertFalse(interpretation.summary.localizedCaseInsensitiveContains("Alice"))
    }

    func testEightySecondCoverageStillKeepsOpeningAndEndingWithLanguage() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let chunks = [
            TaktTranscriptChunk(text: "I've seen things you people wouldn't believe.", isFinal: true, language: "en"),
            TaktTranscriptChunk(text: "On décide de garder l'ouverture.", isFinal: true, language: "fr"),
            TaktTranscriptChunk(text: "Time to die.", isFinal: true, language: "en")
        ]
        let lines = TaktSessionTranscript.lines(
            from: chunks,
            startedAt: start,
            endedAt: start.addingTimeInterval(80)
        )
        let meeting = TaktMeetingRecord(
            id: UUID(),
            title: "Eighty second clip",
            startedAt: start,
            endedAt: start.addingTimeInterval(80),
            source: .iPhoneMicrophone,
            lines: TaktSpeakerTurns.assign(lines),
            interpretation: nil
        )
        let tools = TaktMeetingTools(meeting: meeting)

        XCTAssertTrue(tools.fullVerbatimTranscript().contains("I've seen things you people wouldn't believe."))
        XCTAssertTrue(tools.fullVerbatimTranscript().contains("On décide de garder l'ouverture."))
        XCTAssertTrue(tools.fullVerbatimTranscript().contains("Time to die."))
        XCTAssertEqual(Set(tools.languagesPresent()), Set(["en", "fr"]))
        XCTAssertEqual(meeting.lines.first?.language, "en")
        XCTAssertEqual(meeting.lines.last?.text.contains("Time to die."), true)
    }

    func testRecordingLinesFollowAudioOffsetsWhenTheEngineProvidesThem() {
        let start = Date(timeIntervalSince1970: 50)
        let chunks = [
            TaktTranscriptChunk(
                text: "Opening stays.",
                isFinal: true,
                language: "en",
                audioOffset: 2
            ),
            TaktTranscriptChunk(
                text: "The close stays.",
                isFinal: true,
                language: "en",
                audioOffset: 70
            )
        ]
        let lines = TaktSessionTranscript.lines(
            from: chunks,
            startedAt: start,
            endedAt: start.addingTimeInterval(80)
        )

        XCTAssertEqual(lines[0].spokenAt.timeIntervalSince(start), 2, accuracy: 0.01)
        XCTAssertEqual(lines[0].spokenUntil?.timeIntervalSince(start) ?? -1, 2.76, accuracy: 0.01)
        XCTAssertEqual(lines[1].spokenAt.timeIntervalSince(start), 70, accuracy: 0.01)
        XCTAssertEqual(lines[1].spokenUntil?.timeIntervalSince(start) ?? -1, 71.14, accuracy: 0.01)
        XCTAssertEqual(lines.map(\.text), ["Opening stays.", "The close stays."])
    }

    func testCAFRereadPreservesLanguageWhenLiveLinesAlreadyHadTags() {
        let start = Date(timeIntervalSince1970: 10)
        let live = [
            TaktTranscriptLine(
                spokenAt: start.addingTimeInterval(70),
                text: "Time to die.",
                isFinal: true,
                language: "en"
            )
        ]
        let recording = TaktSessionTranscript.lines(
            from: "I've seen things you people wouldn't believe. Time to die.",
            startedAt: start,
            endedAt: start.addingTimeInterval(80)
        )
        let merged = TaktSessionTranscript.preservingLanguage(recordingLines: recording, liveLines: live)

        XCTAssertTrue(merged.contains { $0.text.contains("I've seen things") })
        XCTAssertEqual(merged.last?.language, "en")
        XCTAssertEqual(merged.last?.text, "Time to die.")
    }

    func testSpeakerAssignmentDoesNotRewriteVerbatimWordsOrLanguage() {
        let start = Date(timeIntervalSince1970: 20)
        let lines = [
            TaktTranscriptLine(
                spokenAt: start,
                text: "On décide de garder ça ici.",
                isFinal: true,
                language: "fr"
            )
        ]
        let assigned = TaktSpeakerTurns.assign(lines)
        XCTAssertEqual(assigned[0].text, "On décide de garder ça ici.")
        XCTAssertEqual(assigned[0].language, "fr")
        XCTAssertNil(assigned[0].speakerLabel)
    }

    private func meeting(lines: [TaktTranscriptLine]) -> TaktMeetingRecord {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        return TaktMeetingRecord(
            id: UUID(),
            title: "Verbatim review",
            startedAt: start,
            endedAt: start.addingTimeInterval(90),
            source: .iPhoneMicrophone,
            lines: lines,
            interpretation: nil
        )
    }

    private func line(
        _ text: String,
        language: String?,
        speakerIndex: Int? = nil,
        offset: TimeInterval = 1
    ) -> TaktTranscriptLine {
        TaktTranscriptLine(
            spokenAt: Date(timeIntervalSince1970: 1_800_000_000 + offset),
            text: text,
            isFinal: true,
            language: language,
            speakerIndex: speakerIndex
        )
    }
}
