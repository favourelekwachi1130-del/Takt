import XCTest
@testable import PresentationTimer

/// Throughput baselines for the per-second hot paths. Run in Xcode; `measure` records
/// baselines so regressions show up as test failures.
final class TaktPerformanceTests: XCTestCase {
    /// Deterministic clock — no sleeping in perf tests.
    private final class ManualClock {
        private(set) var now = Date(timeIntervalSince1970: 1_700_000_000)
        func advance(by seconds: TimeInterval) {
            now = now.addingTimeInterval(seconds)
        }
    }

    private func makeDeck(segmentCount: Int) -> Preset {
        Preset(
            name: "Perf",
            segments: (0..<segmentCount).map { Segment(title: "S\($0)", durationSeconds: 300) }
        )
    }

    /// 10k engine ticks across 20 segments (≈5.5 h of talk time simulated).
    func testTickThroughput() {
        measure {
            let clock = ManualClock()
            let engine = TimerEngine(nowProvider: { clock.now })
            engine.loadPreset(makeDeck(segmentCount: 20))
            engine.start()
            for _ in 0..<10_000 {
                clock.advance(by: 2)
                _ = engine.tick(now: clock.now)
            }
        }
    }

    /// Pacing-plan generation for very large decks (the AI seam's heuristic stand-in).
    func testPitchPacingThroughput() {
        let engine = TaktHeuristicPitchPacingEngine()
        let request = TaktPitchPacingRequest(slideCount: 500, totalSeconds: 9_000)
        measure {
            let expectation = expectation(description: "plan")
            Task {
                _ = try? await engine.pacingPlan(for: request)
                expectation.fulfill()
            }
            wait(for: [expectation], timeout: 5)
        }
    }
}
