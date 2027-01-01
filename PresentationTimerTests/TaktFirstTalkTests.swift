import XCTest
@testable import PresentationTimer

final class TaktFirstTalkTests: XCTestCase {
    func testFirstLaunchTalkIsOneMinuteAndStartable() {
        let talk = Preset.sample
        XCTAssertEqual(talk.name, "One minute")
        XCTAssertEqual(talk.segments.count, 3)
        XCTAssertEqual(talk.plannedDuration, 60)
        XCTAssertFalse(talk.segments.isEmpty)
        XCTAssertTrue(talk.segments.allSatisfy { $0.durationSeconds > 0 })
        XCTAssertTrue(talk.segments.allSatisfy { !$0.speakerNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        XCTAssertEqual(talk.segments.map(\.title), ["Opening", "The point", "Close"])
    }

    func testAppDeclaresProductivityCategory() {
        let category = Bundle.main.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String
        XCTAssertEqual(category, "public.app-category.productivity")
    }

    func testFocusReminderStaysOffUntilAsked() {
        let defaults = UserDefaults.standard
        let key = "askAboutFocusBeforeTalk"
        let previous = defaults.object(forKey: key)
        defaults.removeObject(forKey: key)
        XCTAssertFalse(AppSettings.askAboutFocusBeforeTalk)
        if let previous {
            defaults.set(previous, forKey: key)
        }
    }
}
