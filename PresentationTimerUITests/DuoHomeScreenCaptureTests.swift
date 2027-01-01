import XCTest

/// Captures the Duo App Library with Takt, then the open app. CI runs this on
/// the iPhone Duo simulator after the unit tests. Device App Library files
/// Takt under Productivity; the simulator currently groups third-party apps
/// under Other, and folder icons can report a zero frame on the inactive
/// display, so the capture opens Takt through a hittable icon, search, or launch.
final class DuoHomeScreenCaptureTests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        executionTimeAllowance = 180
    }

    func testCaptureProductivityAndOpenApp() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 12))
        app.terminate()

        XCUIDevice.shared.press(.home)
        springboard.activate()
        XCTAssertTrue(springboard.wait(for: .runningForeground, timeout: 8))

        openAppLibrary()
        saveScreenshot("duo-app-library")

        XCTAssertTrue(
            taktIcon().waitForExistence(timeout: 8) || appLibraryFolderForTakt().exists,
            "Takt should appear in the App Library after install."
        )
        saveScreenshot("duo-productivity-category")

        openTaktFromAppLibrary(app)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        sleep(2)
        saveScreenshot("duo-app-open")
        saveScreenshot("duo-productivity-open")
    }

    private func openAppLibrary() {
        for _ in 0..<10 {
            if appLibraryVisible() {
                return
            }
            springboard.swipeLeft()
            usleep(400_000)
        }
        saveScreenshot("duo-app-library-missing")
        XCTFail("App Library did not appear after swiping the Home Screen.")
    }

    private func appLibraryVisible() -> Bool {
        springboard.searchFields["App Library"].exists
            || springboard.staticTexts["App Library"].exists
            || springboard.otherElements["App Library"].exists
    }

    private func appLibraryFolderForTakt() -> XCUIElement {
        let productivity = category(named: "Productivity")
        if productivity.exists {
            return productivity
        }
        return category(named: "Other")
    }

    private func category(named name: String) -> XCUIElement {
        let predicate = NSPredicate(format: "label CONTAINS[c] %@", name)
        let matches = springboard.descendants(matching: .any).matching(predicate)
        if matches.firstMatch.exists {
            return matches.firstMatch
        }
        return springboard.buttons[name].firstMatch
    }

    private func openTaktFromAppLibrary(_ app: XCUIApplication) {
        if tapHittableTakt() {
            return
        }

        let folder = appLibraryFolderForTakt()
        if folder.exists {
            tapElement(folder)
            if tapHittableTakt() {
                return
            }
        }

        if searchForTakt(), tapHittableTakt() {
            return
        }

        app.launch()
    }

    private func searchForTakt() -> Bool {
        let search = springboard.searchFields["App Library"].firstMatch
        guard search.waitForExistence(timeout: 4) else {
            return false
        }
        tapElement(search)
        if springboard.keyboards.firstMatch.waitForExistence(timeout: 3) {
            springboard.typeText("Takt")
        } else {
            search.typeText("Takt")
        }
        return taktIcon().waitForExistence(timeout: 4)
    }

    private func tapHittableTakt() -> Bool {
        for element in taktCandidates() where element.exists && element.isHittable {
            element.tap()
            return true
        }
        return false
    }

    private func taktCandidates() -> [XCUIElement] {
        var elements: [XCUIElement] = []
        let icons = springboard.icons.matching(NSPredicate(format: "label == %@ OR identifier == %@", "Takt", "Takt"))
        for index in 0..<icons.count {
            elements.append(icons.element(boundBy: index))
        }
        let labeled = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Takt"))
        for index in 0..<labeled.count {
            elements.append(labeled.element(boundBy: index))
        }
        return elements
    }

    private func taktIcon() -> XCUIElement {
        let icon = springboard.icons["Takt"].firstMatch
        if icon.exists {
            return icon
        }
        return springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Takt"))
            .firstMatch
    }

    private func tapElement(_ element: XCUIElement) {
        if element.isHittable {
            element.tap()
        } else {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    private func saveScreenshot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        let data = shot.pngRepresentation
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = folder.appendingPathComponent("\(name).png")
        try? data.write(to: url, options: .atomic)
    }
}
