import XCTest
@testable import PresentationTimer

final class TaktWindowLayoutTests: XCTestCase {
    func testOuterPortraitKeepsAStackedTalk() {
        XCTAssertFalse(TaktWindowLayout.usesTalkColumns(width: 466, height: 678))
    }

    func testInnerOpenUsesTalkColumns() {
        XCTAssertTrue(TaktWindowLayout.usesTalkColumns(width: 951, height: 669))
    }

    func testInnerTurnedStaysStackedWhenTallerThanWide() {
        XCTAssertFalse(TaktWindowLayout.usesTalkColumns(width: 669, height: 951))
    }

    func testOpenTurnedWindowStaysStackedWithoutALaptopFold() {
        XCTAssertFalse(TaktWindowLayout.usesTalkPanes(width: 669, height: 951))
        XCTAssertFalse(TaktWindowLayout.usesTalkPanes(width: 466, height: 678))
    }

    func testLaptopFoldUsesTalkPanesAndBookFoldDoesNot() {
        let laptop = CGRect(x: 0, y: 455.5, width: 669, height: 40)
        let book = CGRect(x: 455.5, y: 0, width: 40, height: 669)
        XCTAssertTrue(TaktWindowLayout.usesLaptopSplit([laptop]))
        XCTAssertFalse(TaktWindowLayout.usesLaptopSplit([book]))
        XCTAssertFalse(TaktWindowLayout.usesLaptopSplit([]))
        XCTAssertTrue(TaktWindowLayout.usesTalkPanes(width: 669, height: 951, divisions: [laptop]))
        XCTAssertFalse(TaktWindowLayout.usesTalkPanes(width: 951, height: 669, divisions: [book]))
    }

    func testBookFoldIsVerticalAndLaptopFoldIsHorizontal() {
        XCTAssertTrue(TaktWindowLayout.foldIsVertical(CGRect(x: 455.5, y: 0, width: 40, height: 669)))
        XCTAssertFalse(TaktWindowLayout.foldIsVertical(CGRect(x: 0, y: 455.5, width: 669, height: 40)))
    }

    func testRingShrinksOnTheOuterDisplay() {
        let diameter = TaktWindowLayout.ringDiameter(preferred: 236, availableWidth: 320, availableHeight: 420)
        XCTAssertLessThan(diameter, 236)
        XCTAssertGreaterThanOrEqual(diameter, 132)
    }

    func testRingShrinksBelowTheOldFloorInAnIslandSizedWindow() {
        let diameter = TaktWindowLayout.ringDiameter(preferred: 236, availableWidth: 180, availableHeight: 160)
        XCTAssertLessThan(diameter, 132)
        XCTAssertGreaterThanOrEqual(diameter, 64)
        XCTAssertLessThanOrEqual(diameter, 180 - 48)
    }

    func testRingKeepsPreferredSizeWhenTheWindowIsLarge() {
        XCTAssertEqual(
            TaktWindowLayout.ringDiameter(preferred: 236, availableWidth: 900, availableHeight: 640),
            236
        )
    }

    func testVerticalBarsReplaceTheBottomTabInset() {
        let chrome = TaktWindowLayout.miniBarChrome(
            safe: .init(top: 20, leading: 0, bottom: 20, trailing: 0),
            verticalBar: .trailing
        )
        XCTAssertEqual(chrome.bottom, 20)
        XCTAssertEqual(chrome.trailing, 72)
        XCTAssertEqual(chrome.leading, 0)
    }

    func testHorizontalTabBarStillReservesBottomSpace() {
        let chrome = TaktWindowLayout.miniBarChrome(
            safe: .init(top: 59, leading: 0, bottom: 34, trailing: 0),
            verticalBar: nil
        )
        XCTAssertEqual(chrome.bottom, 83)
    }

    func testMiniBarMovesOffAHorizontalFold() {
        let bounds = CGRect(x: 0, y: 0, width: 669, height: 951)
        let bar = CGRect(x: 180, y: 430, width: 280, height: 72)
        let fold = CGRect(x: 0, y: 455.5, width: 669, height: 40)
        let placed = TaktWindowLayout.frameAvoidingReservedRegions(
            bar,
            divisions: [fold],
            occlusions: [],
            in: bounds
        )
        XCTAssertFalse(placed.intersects(fold))
        XCTAssertTrue(bounds.contains(placed))
    }

    func testMiniBarMovesOffAVerticalFold() {
        let bounds = CGRect(x: 0, y: 0, width: 951, height: 669)
        let bar = CGRect(x: 430, y: 560, width: 280, height: 72)
        let fold = CGRect(x: 460, y: 0, width: 28, height: 669)
        let placed = TaktWindowLayout.frameAvoidingReservedRegions(
            bar,
            divisions: [fold],
            occlusions: [],
            in: bounds
        )
        XCTAssertFalse(placed.intersects(fold))
        XCTAssertTrue(bounds.contains(placed))
    }

    func testGanttLabelsStayNarrowOnTheOuterDisplay() {
        XCTAssertLessThan(TaktWindowLayout.ganttLabelWidth(totalWidth: 280), 118)
        XCTAssertGreaterThan(TaktWindowLayout.ganttLabelWidth(totalWidth: 900), 118)
    }
}
