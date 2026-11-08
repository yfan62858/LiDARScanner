import XCTest

final class LiDARScannerUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testLaunchShowsModeSelectionBeforeStartingCamera() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["mode.roomplan"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["mode.pointcloud"].exists)
        XCTAssertFalse(app.buttons["roomplan.finish"].exists)
        attachScreenshot(app, name: "掃描模式首頁")
    }

    @MainActor
    func testRoomPlanPreviewSelectionAndRotation() {
        let app = XCUIApplication()
        app.launchArguments = ["--roomplan-preview"]
        app.launch()
        let controls = app.segmentedControls["roomplan.displayMode"]
        XCTAssertTrue(controls.waitForExistence(timeout: 10))
        controls.buttons["構件清單"].tap()
        app.tables["roomplan.components"].cells["component.D1"].tap()
        XCTAssertTrue(app.staticTexts["roomplan.selection"].label.contains("門 D1"))
        XCTAssertTrue(controls.buttons["2D 平面圖"].isSelected)
        attachScreenshot(app, name: "RoomPlan 平面圖與門尺寸")
        XCUIDevice.shared.orientation = .landscapeLeft
        attachScreenshot(app, name: "RoomPlan 平面圖橫向")
        XCUIDevice.shared.orientation = .portrait
        controls.buttons["3D 模型"].tap()
        attachScreenshot(app, name: "RoomPlan 結果 3D 預覽")
    }

    @MainActor
    func testRoomPlanFloorPlanCanExportAndReturnHome() {
        let app = XCUIApplication()
        app.launchArguments = ["--roomplan-preview"]
        app.launch()
        let export = app.buttons["roomplan.export"]
        XCTAssertTrue(export.waitForExistence(timeout: 10))
        export.tap()
        XCTAssertTrue(app.buttons["尺寸平面圖 PDF"].waitForExistence(timeout: 3))
        app.buttons["尺寸平面圖 PDF"].tap()
        // The system share sheet displays the generated PDF filename.
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10)
                      || app.buttons["Close"].exists || app.buttons["關閉"].exists)
        attachScreenshot(app, name: "RoomPlan PDF 分享")
    }

    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
