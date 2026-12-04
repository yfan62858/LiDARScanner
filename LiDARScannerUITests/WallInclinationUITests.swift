import XCTest

final class WallInclinationUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }
    @MainActor
    private func launch(_ preview: Bool = true, largeText: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [preview ? "--wall-inclination-preview" : "--roomplan-preview"]
        if largeText { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        let button = app.buttons["roomplan.inclination"]
        XCTAssertTrue(button.waitForExistence(timeout: 15))
        button.tap()
        XCTAssertTrue(app.tables["inclination.walls"].waitForExistence(timeout: 5))
        return app
    }
    @MainActor
    private func reveal(_ element: XCUIElement, app: XCUIApplication, down: Bool = false) {
        let table = app.tables["inclination.walls"]
        for _ in 0..<8 {
            if element.exists && element.isHittable { return }
            if down { table.swipeDown() } else { table.swipeUp() }
        }
        XCTAssertTrue(element.exists && element.isHittable)
    }
    @MainActor
    func testAnglesThresholdAndMissingDataAreDistinctAndSurviveRotation() {
        let app = launch()
        XCTAssertEqual(app.staticTexts["inclination.selectedAngle"].label, "1.50°")
        XCTAssertTrue(app.staticTexts["inclination.source"].label.contains("合成範例"))
        XCTAssertTrue(app.staticTexts["inclination.offset"].label.contains("6.8 公分"))
        XCTAssertTrue(app.staticTexts["inclination.observedSpan"].label.contains("2.60 公尺"))
        XCTAssertTrue(app.images["inclination.profile"].exists)
        XCTAssertTrue(app.images["inclination.directionPlan"].value.debugDescription.contains("平面圖下"))
        screenshot("直觀傾角：觀測高度內偏移6.8公分與平面圖方向")
        let tilted = app.tables["inclination.walls"].cells["inclination.wall.W2"]
        reveal(tilted, app: app)
        XCTAssertTrue(tilted.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "超過設定門檻")).firstMatch.exists)
        XCTAssertTrue(tilted.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "88.50°")).firstMatch.exists)
        let thresholds = app.segmentedControls["inclination.threshold"]
        reveal(thresholds, app: app, down: true)
        thresholds.buttons["2.0°"].tap()
        XCTAssertTrue(app.staticTexts["inclination.direction"].label.contains("低於 2.0°"))
        reveal(tilted, app: app)
        XCTAssertTrue(tilted.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "低於設定門檻")).firstMatch.exists)
        let missing = app.tables["inclination.walls"].cells["inclination.wall.W3"]
        reveal(missing, app: app); missing.tap()
        let angle = app.staticTexts["inclination.selectedAngle"]
        XCTAssertEqual(angle.label, "未量測")
        XCTAssertTrue(app.images["inclination.profile"].value.debugDescription.contains("未量測"))
        reveal(tilted, app: app, down: true); tilted.tap()
        XCTAssertEqual(angle.label, "1.50°")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.navigationBars["牆面傾角"].waitForExistence(timeout: 5))
        XCTAssertEqual(angle.label, "1.50°")
        XCUIDevice.shared.orientation = .portrait
        reveal(thresholds, app: app, down: true)
        screenshot("牆面傾角：重力偏垂、地坪夾角與資料不足")
    }
    @MainActor
    func testQuickWallSelectionAndQualityDisclosureKeepUnknownDataSeparate() {
        let app = launch()
        let selector = app.buttons["inclination.chooseWall"]
        selector.tap(); app.buttons["牆 W1"].tap()
        XCTAssertEqual(app.staticTexts["inclination.selectedAngle"].label, "0.00°")
        XCTAssertTrue(app.staticTexts["inclination.offset"].label.contains("0.0 公分"))
        selector.tap(); app.buttons["牆 W3"].tap()
        XCTAssertEqual(app.staticTexts["inclination.selectedAngle"].label, "未量測")
        XCTAssertTrue(app.staticTexts["inclination.offset"].label.contains("尚未量到"))
        XCTAssertTrue(app.images["inclination.directionPlan"].value.debugDescription.contains("方向未量測"))
        screenshot("選取缺資料牆面時不畫出傾角估值")
        selector.tap(); app.buttons["牆 W2"].tap()
        let details = app.buttons["inclination.details"]
        reveal(details, app: app)
        details.tap()
        XCTAssertEqual(details.value as? String, "已展開")
        let quality = app.staticTexts["inclination.quality"]
        reveal(quality, app: app)
        XCTAssertTrue(quality.label.contains("RMSE"))
        XCTAssertTrue(quality.label.contains("未外推整面牆"))
        details.tap()
        XCTAssertEqual(details.value as? String, "已收合")
    }
    @MainActor
    func testLargeTextKeepsWallSelectionAndObservedOffsetAvailable() {
        let app = launch(largeText: true)
        let selector = app.buttons["inclination.chooseWall"]
        XCTAssertTrue(selector.isHittable)
        selector.tap(); app.buttons["牆 W1"].tap()
        let offset = app.staticTexts["inclination.offset"]
        reveal(offset, app: app, down: true)
        XCTAssertTrue(offset.label.contains("0.0 公分"))
        screenshot("放大字體仍可換牆與查看觀測偏移")
    }
    @MainActor
    func testOldRoomPlanFileNeverInventsZeroTiltAndDisablesReportExport() {
        let app = launch(false)
        XCTAssertTrue(app.staticTexts["inclination.source"].label.contains("沒有牆面傾角量測"))
        XCTAssertEqual(app.staticTexts["inclination.selectedAngle"].label, "未量測")
        XCTAssertFalse(app.buttons["inclination.export"].isEnabled)
        let first = app.tables["inclination.walls"].cells["inclination.wall.W1"]
        reveal(first, app: app)
        XCTAssertTrue(first.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "資料不足")).firstMatch.exists)
        screenshot("舊檔沒有傾角資料時明確顯示未量測")
    }
    @MainActor
    func testPDFAndCSVReportCanBeShared() {
        let app = launch()
        app.buttons["inclination.export"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10)
            || app.buttons["Close"].exists || app.buttons["關閉"].exists)
        screenshot("傾角報告 PDF 與 CSV 分享")
    }
    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
