import XCTest
@testable import PresentationTimer

/// The rehearsal coach's judgment, verified deterministically: coverage tracking (did the
/// speaker say the thing?), interruption policy (is it worth speaking up?), and phrasing.
final class TaktCoachTests: XCTestCase {

    // MARK: - Fixtures

    private func makeDeck(points: [[String]]) -> TaktPitchDeck {
        let slides = points.enumerated().map { index, pts in
            TaktSlidePitch(
                index: index,
                title: "Slide \(index)",
                role: .core,
                hook: "hook",
                talkingPoints: pts,
                transition: ""
            )
        }
        let count = max(1, slides.count)
        let plan = TaktPitchPacingPlan(
            allocations: slides.map {
                TaktPitchSlideAllocation(
                    index: $0.index,
                    title: $0.title,
                    seconds: 60,
                    shareOfTalk: 1 / Double(count)
                )
            },
            totalSeconds: TimeInterval(60 * slides.count),
            averageSecondsPerSlide: 60
        )
        return TaktPitchDeck(slides: slides, pacing: plan)
    }

    private func coverage(
        _ fraction: Double,
        slideIndex: Int = 0,
        firstUncoveredPoint: String? = nil,
        heardSpeech: Bool = true
    ) -> TaktSlideCoverage {
        TaktSlideCoverage(
            slideIndex: slideIndex,
            coveredPoints: fraction >= 0.999 ? [true, true] : [true, false],
            coveredFraction: fraction,
            firstUncoveredPoint: firstUncoveredPoint,
            heardSpeech: heardSpeech
        )
    }

    private func input(
        elapsed: TimeInterval,
        duration: TimeInterval,
        coverage: TaktSlideCoverage,
        lastIntervention: TimeInterval? = nil
    ) -> TaktCoachInput {
        TaktCoachInput(
            segmentElapsed: elapsed,
            segmentDuration: duration,
            coverage: coverage,
            elapsedAtLastIntervention: lastIntervention
        )
    }

    // MARK: - Coverage tracker

    func testTrackerCoversPointWhenSalientTokensSaid() {
        var tracker = TaktCoverageTracker(deck: makeDeck(points: [["Revenue doubled this year"]]))
        tracker.ingest(transcript: "Our revenue doubled, absolutely doubled", slideIndex: 0)
        let c = tracker.coverage(for: 0)
        XCTAssertEqual(c.coveredPoints, [true])
        XCTAssertEqual(c.coveredFraction, 1, accuracy: 0.001)
        XCTAssertNil(c.firstUncoveredPoint)
    }

    func testTrackerMatchesPluralsByPrefix() {
        var tracker = TaktCoverageTracker(deck: makeDeck(points: [["Revenue growth is compounding"]]))
        // "revenues" should satisfy "revenue"; "growth" said exactly.
        tracker.ingest(transcript: "revenues growth", slideIndex: 0)
        XCTAssertEqual(tracker.coverage(for: 0).coveredPoints, [true])
    }

    func testTrackerIgnoresStopwords() {
        var tracker = TaktCoverageTracker(deck: makeDeck(points: [["The team and the vision"]]))
        // Only "team" and "vision" are checkable; the glue words carry no signal.
        tracker.ingest(transcript: "our team shares one vision", slideIndex: 0)
        XCTAssertEqual(tracker.coverage(for: 0).coveredPoints, [true])
    }

    func testTrackerReportsFirstUncoveredPoint() {
        var tracker = TaktCoverageTracker(deck: makeDeck(points: [[
            "Revenue doubled this year",
            "Churn fell below two percent"
        ]]))
        tracker.ingest(transcript: "revenue doubled year", slideIndex: 0)
        let c = tracker.coverage(for: 0)
        XCTAssertEqual(c.coveredPoints, [true, false])
        XCTAssertEqual(c.firstUncoveredPoint, "Churn fell below two percent")
    }

    func testTrackerCoverageIsMonotone() {
        var tracker = TaktCoverageTracker(deck: makeDeck(points: [["Revenue doubled this year"]]))
        tracker.ingest(transcript: "revenue doubled year", slideIndex: 0)
        XCTAssertEqual(tracker.coverage(for: 0).coveredPoints, [true])
        // Unrelated later speech must not un-cover a point (noise tolerance).
        tracker.ingest(transcript: "completely unrelated words about weather", slideIndex: 0)
        XCTAssertEqual(tracker.coverage(for: 0).coveredPoints, [true])
    }

    func testTrackerRequiresTwoThirdsOfLongPoints() {
        var tracker = TaktCoverageTracker(deck: makeDeck(points: [["alpha beta gamma delta"]]))
        tracker.ingest(transcript: "alpha beta gamma", slideIndex: 0)
        XCTAssertEqual(tracker.coverage(for: 0).coveredPoints, [true])
        var partial = TaktCoverageTracker(deck: makeDeck(points: [["alpha beta gamma delta"]]))
        partial.ingest(transcript: "alpha beta", slideIndex: 0)
        XCTAssertEqual(partial.coverage(for: 0).coveredPoints, [false])
    }

    func testTrackerUncheckablePointNeedsSpeechBeforeItCounts() {
        var tracker = TaktCoverageTracker(deck: makeDeck(points: [["the and for with"]]))
        XCTAssertEqual(tracker.coverage(for: 0).coveredPoints, [false])
        XCTAssertFalse(tracker.coverage(for: 0).heardSpeech)
        tracker.ingest(transcript: "hello there", slideIndex: 0)
        XCTAssertEqual(tracker.coverage(for: 0).coveredPoints, [true])
        XCTAssertTrue(tracker.coverage(for: 0).heardSpeech)
    }

    func testTrackerDoesNotTreatBarePrefixesAsHits() {
        var tracker = TaktCoverageTracker(deck: makeDeck(points: [["Plan the launch"]]))
        tracker.ingest(transcript: "the planet is fine", slideIndex: 0)
        XCTAssertEqual(tracker.coverage(for: 0).coveredPoints, [false])
    }

    func testTrackerIgnoresOutOfRangeSlides() {
        var tracker = TaktCoverageTracker(deck: makeDeck(points: [["Revenue doubled this year"]]))
        tracker.ingest(transcript: "revenue doubled year", slideIndex: 7)
        XCTAssertEqual(tracker.coverage(for: 0).coveredPoints, [false])
        // Coverage for an unknown slide reads as fully covered (nothing to nag about).
        XCTAssertEqual(tracker.coverage(for: 7).coveredFraction, 1, accuracy: 0.001)
    }

    // MARK: - Policy

    func testPolicySilentDuringGracePeriod() {
        let result = TaktCoachPolicy.evaluate(input(elapsed: 3, duration: 100, coverage: coverage(0)))
        XCTAssertNil(result)
    }

    func testPolicyRespectsCooldown() {
        let config = TaktCoachConfiguration()
        let duringCooldown = TaktCoachPolicy.evaluate(
            input(elapsed: 55, duration: 90, coverage: coverage(0.2), lastIntervention: 40),
            configuration: config
        )
        XCTAssertNil(duringCooldown)

        let afterCooldown = TaktCoachPolicy.evaluate(
            input(elapsed: 61, duration: 90, coverage: coverage(0.2), lastIntervention: 40),
            configuration: config
        )
        XCTAssertEqual(afterCooldown, .paceBehind(coveredFraction: 0.2, uncoveredPoint: nil))
    }

    func testPolicyFlagsPaceBehind() {
        let result = TaktCoachPolicy.evaluate(input(elapsed: 65, duration: 100, coverage: coverage(0.3)))
        XCTAssertEqual(result, .paceBehind(coveredFraction: 0.3, uncoveredPoint: nil))
    }

    func testPolicyDoesNotWrapUpWithoutSpeech() {
        let silent = coverage(1, heardSpeech: false)
        XCTAssertNil(TaktCoachPolicy.evaluate(input(elapsed: 92, duration: 100, coverage: silent)))
        XCTAssertNil(TaktCoachPolicy.evaluate(input(elapsed: 30, duration: 100, coverage: silent)))
    }

    func testPolicyPaceBehindNamesTheUncoveredPoint() {
        let result = TaktCoachPolicy.evaluate(
            input(elapsed: 65, duration: 100, coverage: coverage(0.3, firstUncoveredPoint: "Land the ask"))
        )
        XCTAssertEqual(result, .paceBehind(coveredFraction: 0.3, uncoveredPoint: "Land the ask"))
        XCTAssertTrue(TaktCoachPhrases.phrase(for: result!).contains("Land the ask"))
    }

    func testPolicyFlagsPaceAhead() {
        let result = TaktCoachPolicy.evaluate(input(elapsed: 30, duration: 100, coverage: coverage(1)))
        XCTAssertEqual(result, .paceAhead)
    }

    func testPolicyFlagsMissedPointNearEnd() {
        let result = TaktCoachPolicy.evaluate(
            input(elapsed: 95, duration: 100, coverage: coverage(0.5, firstUncoveredPoint: "Land the ask"))
        )
        XCTAssertEqual(result, .missedPoint("Land the ask"))
    }

    func testPolicySuggestsWrapUpWhenCoveredNearEnd() {
        let result = TaktCoachPolicy.evaluate(input(elapsed: 92, duration: 100, coverage: coverage(1)))
        XCTAssertEqual(result, .wrapUp)
    }

    func testPolicyWrapUpWindowWinsOverPaceBehind() {
        // Deep behind but inside the wrap-up window: name the missing point, don't re-scold pace.
        let result = TaktCoachPolicy.evaluate(
            input(elapsed: 91, duration: 100, coverage: coverage(0.2, firstUncoveredPoint: "Land the ask"))
        )
        XCTAssertEqual(result, .missedPoint("Land the ask"))
    }

    func testPolicySilentWhenOnTrack() {
        let result = TaktCoachPolicy.evaluate(input(elapsed: 50, duration: 100, coverage: coverage(0.6)))
        XCTAssertNil(result)
    }

    func testPolicySilentForZeroDuration() {
        let result = TaktCoachPolicy.evaluate(input(elapsed: 10, duration: 0, coverage: coverage(0)))
        XCTAssertNil(result)
    }

    // MARK: - Phrases

    func testPhrasesAreNonEmptyForEveryIntervention() {
        let interventions: [TaktCoachIntervention] = [
            .paceBehind(coveredFraction: 0.25, uncoveredPoint: nil),
            .missedPoint("Land the ask"),
            .wrapUp,
            .paceAhead
        ]
        for intervention in interventions {
            XCTAssertFalse(TaktCoachPhrases.phrase(for: intervention).isEmpty)
        }
    }

    func testMissedPointPhraseEmbedsThePoint() {
        XCTAssertTrue(TaktCoachPhrases.phrase(for: .missedPoint("Land the ask")).contains("Land the ask"))
    }
}
