import XCTest
@testable import PresentationTimer

final class TaktPitchWriterTests: XCTestCase {
    private let writer = TaktTemplatePitchWriter()

    private func brief(
        slideCount: Int = 8,
        tone: TaktPitchTone = .keynote,
        topic: String = "ambient computing"
    ) -> TaktPitchBrief {
        TaktPitchBrief(
            topic: topic,
            audience: "product leads",
            slideCount: slideCount,
            totalSeconds: 600,
            tone: tone
        )
    }

    // MARK: - Writer

    func testEverySlideGetsAPitchInOrder() async throws {
        let pitches = try await writer.writePitch(for: brief(slideCount: 12))
        XCTAssertEqual(pitches.count, 12)
        XCTAssertEqual(pitches.map(\.index), Array(0..<12))
    }

    func testRolesFollowTheArc() async throws {
        let pitches = try await writer.writePitch(for: brief(slideCount: 5))
        XCTAssertEqual(pitches.first?.role, .opening)
        XCTAssertEqual(pitches.last?.role, .closing)
        XCTAssertTrue(pitches[1...3].allSatisfy { $0.role == .core })
    }

    func testSingleSlideDeckIsOpening() async throws {
        let pitches = try await writer.writePitch(for: brief(slideCount: 1))
        XCTAssertEqual(pitches.first?.role, .opening)
    }

    func testHooksPresentAndLastTransitionEmpty() async throws {
        let pitches = try await writer.writePitch(for: brief())
        XCTAssertTrue(pitches.allSatisfy { !$0.hook.isEmpty })
        XCTAssertTrue(pitches.allSatisfy { !$0.talkingPoints.isEmpty })
        XCTAssertTrue(pitches.dropLast().allSatisfy { !$0.transition.isEmpty })
        XCTAssertEqual(pitches.last?.transition, "")
    }

    func testToneChangesPhrasing() async throws {
        let keynote = try await writer.writePitch(for: brief(tone: .keynote))
        let investor = try await writer.writePitch(for: brief(tone: .investor))
        XCTAssertNotEqual(keynote.first?.hook, investor.first?.hook)
        XCTAssertNotEqual(keynote.last?.hook, investor.last?.hook)
    }

    func testDeterministicForIdenticalBriefs() async throws {
        let a = try await writer.writePitch(for: brief())
        let b = try await writer.writePitch(for: brief())
        XCTAssertEqual(a, b)
    }

    // MARK: - Composer

    func testComposeProducesPacingThatSumsToTotal() async throws {
        let composer = TaktPitchDeckComposer()
        let deck = try await composer.composeDeck(for: brief(slideCount: 10))
        XCTAssertEqual(deck.pacing.allocations.reduce(0) { $0 + $1.seconds }, 600)
        XCTAssertEqual(deck.averageSecondsPerSlide, 60, accuracy: 0.0001)
        XCTAssertEqual(deck.slides.count, deck.pacing.allocations.count)
    }

    func testClosingRunsLongerThanOpeningByDefault() async throws {
        let composer = TaktPitchDeckComposer()
        let deck = try await composer.composeDeck(for: brief(slideCount: 10))
        let opening = try XCTUnwrap(deck.pacing.allocations.first)
        let closing = try XCTUnwrap(deck.pacing.allocations.last)
        XCTAssertGreaterThan(closing.seconds, opening.seconds)
    }

    func testExplicitEmphasisIsRespectedOverRoleDefault() async throws {
        let composer = TaktPitchDeckComposer()
        var custom = brief(slideCount: 10)
        custom.slides[0].emphasis = 2
        let boosted = try await composer.composeDeck(for: custom)
        let plain = try await composer.composeDeck(for: brief(slideCount: 10))
        XCTAssertGreaterThan(
            try XCTUnwrap(boosted.pacing.allocations.first).seconds,
            try XCTUnwrap(plain.pacing.allocations.first).seconds
        )
    }

    func testComposerRejectsIncompleteCoverage() async {
        struct BrokenWriter: TaktPitchWriterEngine {
            func writePitch(for brief: TaktPitchBrief) async throws -> [TaktSlidePitch] { [] }
        }
        let composer = TaktPitchDeckComposer(writer: BrokenWriter())
        do {
            _ = try await composer.composeDeck(for: brief())
            XCTFail("expected slideCoverageMismatch")
        } catch {
            XCTAssertEqual(error as? TaktPitchComposeError, .slideCoverageMismatch)
        }
    }

    func testSlideWithKnownTextGetsCallOutBullet() async throws {
        var slides = (0..<4).map { TaktPitchSlide(index: $0, title: "Slide \($0 + 1)") }
        slides[1].text = "Revenue grew 3× in 2025"
        let b = TaktPitchBrief(topic: "growth", slides: slides, totalSeconds: 300)
        let pitches = try await writer.writePitch(for: b)
        let withText = pitches[1]
        XCTAssertTrue(withText.talkingPoints.contains { $0.contains("Revenue grew 3× in 2025") })
        XCTAssertGreaterThan(withText.talkingPoints.count, pitches[2].talkingPoints.count)
    }

    func testInvestorOpeningNamesTheTopic() async throws {
        let pitches = try await writer.writePitch(for: brief(tone: .investor, topic: "ambient computing"))
        XCTAssertTrue(pitches.first?.hook.contains("ambient computing") == true)
    }

    func testTalkingPointsAreSpeakableAndUseTheTopic() async throws {
        let pitches = try await writer.writePitch(for: brief(topic: "ambient computing"))
        XCTAssertTrue(pitches[0].talkingPoints.contains { $0.contains("ambient computing") })
        XCTAssertFalse(pitches[1].talkingPoints.contains { $0.hasPrefix("Claim:") })
    }

    // MARK: - Preset bridge

    func testPresetFromPitchDeckCarriesHooksAsSpeakerNotes() async throws {
        let composer = TaktPitchDeckComposer()
        let deck = try await composer.composeDeck(for: brief(slideCount: 4))
        let preset = Preset(pitchDeck: deck, name: "Deck talk")
        XCTAssertEqual(preset.segments.count, 4)
        // Speaker notes pair the slide's time target with its hook: "Target ~M:SS — <hook>".
        let expectedNotes = zip(deck.slides, deck.pacing.allocations).map { pitch, allocation in
            "Target ~\(String(format: "%d:%02d", allocation.seconds / 60, allocation.seconds % 60)) — \(pitch.hook)"
        }
        XCTAssertEqual(preset.segments.map(\.speakerNote), expectedNotes)
        XCTAssertEqual(
            preset.segments.map(\.durationSeconds),
            deck.pacing.allocations.map { TimeInterval($0.seconds) }
        )
        XCTAssertTrue(preset.segments.allSatisfy { !$0.title.isEmpty })
    }

    func testShortSlidesKeepFewerTalkingPointsThanLongSlides() async throws {
        let composer = TaktPitchDeckComposer()
        let short = try await composer.composeDeck(
            for: TaktPitchBrief(topic: "clocks", audience: "leads", slideCount: 6, totalSeconds: 120)
        )
        let long = try await composer.composeDeck(
            for: TaktPitchBrief(topic: "clocks", audience: "leads", slideCount: 6, totalSeconds: 1200)
        )
        XCTAssertTrue(short.pacing.allocations.contains { $0.seconds < 25 })
        for (slide, allocation) in zip(short.slides, short.pacing.allocations) where allocation.seconds < 25 {
            XCTAssertLessThanOrEqual(slide.talkingPoints.count, 2)
            XCTAssertTrue(slide.hook.contains("Keep it to one beat"))
        }
        let shortPoints = short.slides.reduce(0) { $0 + $1.talkingPoints.count }
        let longPoints = long.slides.reduce(0) { $0 + $1.talkingPoints.count }
        XCTAssertGreaterThan(longPoints, shortPoints)
    }
}
