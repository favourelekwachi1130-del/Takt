import XCTest
@testable import PresentationTimer

final class TaktPitchPacingTests: XCTestCase {
    private let engine = TaktHeuristicPitchPacingEngine()

    func testAllocationsSumToTalkTotal() async throws {
        let plan = try await engine.pacingPlan(for: .init(slideCount: 12, totalSeconds: 600))
        XCTAssertEqual(plan.allocations.reduce(0) { $0 + $1.seconds }, 600)
        XCTAssertEqual(plan.allocations.count, 12)
    }

    func testOddTotalsStillSumExactly() async throws {
        for total in [61, 97, 253, 1000] {
            let plan = try await engine.pacingPlan(
                for: .init(slideCount: 7, totalSeconds: TimeInterval(total), minimumSecondsPerSlide: 1)
            )
            XCTAssertEqual(plan.allocations.reduce(0) { $0 + $1.seconds }, total, "total \(total)")
        }
    }

    func testAverageSecondsPerSlide() async throws {
        let plan = try await engine.pacingPlan(for: .init(slideCount: 8, totalSeconds: 400))
        XCTAssertEqual(plan.averageSecondsPerSlide, 50, accuracy: 0.0001)
    }

    func testMinimumFloorIsRespected() async throws {
        // 20 slides in 400 s → raw average 20 s; bell-shaped shares would dip below 15 s
        // at the edges without the floor.
        let plan = try await engine.pacingPlan(for: .init(slideCount: 20, totalSeconds: 400, minimumSecondsPerSlide: 15))
        XCTAssertTrue(plan.allocations.allSatisfy { $0.seconds >= 15 })
        XCTAssertEqual(plan.allocations.reduce(0) { $0 + $1.seconds }, 400)
    }

    func testCoreSlidesGetMoreTimeThanEdges() async throws {
        let plan = try await engine.pacingPlan(for: .init(slideCount: 10, totalSeconds: 600))
        let first = try XCTUnwrap(plan.allocations.first)
        let middle = plan.allocations[plan.allocations.count / 2]
        XCTAssertGreaterThan(middle.seconds, first.seconds)
    }

    func testEmphasisRaisesShare() async throws {
        let slides = (0..<6).map { TaktPitchSlide(index: $0, emphasis: $0 == 2 ? 2 : 1) }
        let request = TaktPitchPacingRequest(slides: slides, totalSeconds: 360)
        let plan = try await engine.pacingPlan(for: request)
        let emphasized = plan.allocations[2]
        // Slide 3 sits left of center; with double emphasis it must beat its symmetric neighbors.
        XCTAssertGreaterThan(emphasized.seconds, plan.allocations[1].seconds)
        XCTAssertGreaterThan(emphasized.seconds, plan.allocations[3].seconds)
    }

    func testDeterministicForIdenticalRequests() async throws {
        let request = TaktPitchPacingRequest(slideCount: 15, totalSeconds: 747)
        let a = try await engine.pacingPlan(for: request)
        let b = try await engine.pacingPlan(for: request)
        XCTAssertEqual(a, b)
    }

    func testValidationErrors() async {
        await XCTAssertThrowsErrorAsync(
            try await engine.pacingPlan(for: .init(slideCount: 0, totalSeconds: 60))
        ) { XCTAssertEqual($0 as? TaktPitchPacingError, .noSlides) }

        await XCTAssertThrowsErrorAsync(
            try await engine.pacingPlan(for: .init(slideCount: 3, totalSeconds: 0))
        ) { XCTAssertEqual($0 as? TaktPitchPacingError, .nonPositiveTotal) }

        await XCTAssertThrowsErrorAsync(
            try await engine.pacingPlan(for: .init(slideCount: 10, totalSeconds: 100, minimumSecondsPerSlide: 15))
        ) { XCTAssertEqual($0 as? TaktPitchPacingError, .infeasibleMinimum) }
    }

    func testPresetFromPacingPlan() async throws {
        let plan = try await engine.pacingPlan(for: .init(slideCount: 4, totalSeconds: 240))
        let preset = Preset(pacingPlan: plan, name: "Deck")
        XCTAssertEqual(preset.name, "Deck")
        XCTAssertEqual(preset.segments.count, 4)
        XCTAssertEqual(preset.segments.map(\.durationSeconds), plan.allocations.map { TimeInterval($0.seconds) })
        XCTAssertEqual(preset.segments.first?.title, "Slide 1")
    }

    // MARK: - Helpers

    private func XCTAssertThrowsErrorAsync<T>(
        _ expression: @autoclosure () async throws -> T,
        _ check: (Error) -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await expression()
            XCTFail("expected error", file: file, line: line)
        } catch {
            check(error)
        }
    }
}
