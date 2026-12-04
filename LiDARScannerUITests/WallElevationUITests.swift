import XCTest

final class WallElevationUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testRoomPlanElevationHasFourDirectionsWithDoorWindowSelectionAndRotation() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--roomplan-preview"]
        app.launch()
        let modes = app.segmentedControls["roomplan.displayMode"]
        XCTAssertTrue(modes.waitForExistence(timeout: 10))
        modes.buttons["立面圖"].tap()
        let directions = app.segmentedControls["roomplan.elevation.direction"]
        XCTAssertTrue(directions.waitForExistence(timeout: 5))
        XCTAssertEqual(directions.buttons.count, 4)
        XCTAssertTrue(directions.buttons["前"].isSelected)
        let canvas = app.descendants(matching: .any).matching(identifier: "roomplan.elevation.canvas").firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        attachScreenshot(app, name: "前立面與四方向切換")
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["roomplan.selection"].label.contains("窗 F1"))
        XCTAssertTrue(app.staticTexts["roomplan.selection"].label.contains("底高 0.75 m"))
        attachScreenshot(app, name: "立面圖與窗台高度")
        directions.buttons["後"].tap()
        XCTAssertTrue(app.staticTexts["roomplan.selection"].label.contains("後立面"))
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["roomplan.selection"].label.contains("門 D1"))
        attachScreenshot(app, name: "後立面與門的位置")
        directions.buttons["左"].tap()
        XCTAssertTrue(app.staticTexts["roomplan.selection"].label.contains("左立面"))
        directions.buttons["右"].tap()
        XCTAssertTrue(app.staticTexts["roomplan.selection"].label.contains("右立面"))
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["roomplan.selection"].label.contains("開口 O1"))
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(app, canvas: canvas, landscape: true)
        XCTAssertTrue(directions.buttons["右"].isSelected)
        directions.buttons["前"].tap()
        XCTAssertTrue(app.staticTexts["roomplan.selection"].label.contains("前立面"))
        XCUIDevice.shared.orientation = .portrait
        waitForLayout(app, canvas: canvas, landscape: false)
        XCTAssertTrue(directions.buttons["前"].isSelected)
    }

    @MainActor
    private func waitForLayout(_ app: XCUIApplication, canvas: XCUIElement, landscape: Bool) {
        var previousFrame = CGRect.null
        var stableSince = Date()
        let predicate = NSPredicate { _, _ in
            let window = app.windows.firstMatch.frame, chart = canvas.frame
            guard (landscape ? window.width > window.height : window.height > window.width),
                  chart.width > 100, chart.height > 100, window.contains(chart) else { previousFrame = .null; return false }
            if chart != previousFrame { previousFrame = chart; stableSince = Date(); return false }
            return Date().timeIntervalSince(stableSince) >= 0.6
        }
        let ready = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
    }

    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
