import XCTest

final class AutomaticColumnUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testAAutomaticResultListsAllKindsAndConfirmationKeepsUnknownBackFaces() {
        let app = launchAutomaticallyDetectedRoom()
        attachScreenshot(name: "合成範例：掃描結果自動標出 C1 至 C4")
        openEditor(app)
        let expectedKinds = [("C1", "靠牆柱"), ("C2", "獨立柱"), ("C3", "角柱"), ("C4", "角柱")]
        for (label, kind) in expectedKinds {
            let row = columnRow(label, app: app)
            XCTAssertTrue(row.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", kind)).firstMatch.exists)
        }

        columnRow("C3", app: app).tap()
        let selection = app.staticTexts["columns.selection"]
        assertLabel(selection, contains: "C3 角柱")
        assertLabel(selection, contains: "外露")
        assertLabel(selection, contains: "背面未觀測")
        assertLabel(selection, contains: "完整柱心未知")
        attachScreenshot(name: "自動角柱僅記錄外露面與參考範圍")

        let edit = app.buttons["columns.edit"]
        reveal(edit, in: editorScroll(app), direction: .down)
        edit.tap()
        let form = app.navigationBars["編輯 C3"]
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "框中心不是完整柱心")).firstMatch.exists)
        let complete = app.switches["column.completeSection"]
        XCTAssertTrue(complete.exists)
        XCTAssertEqual(complete.value as? String, "0")
        let confirmation = app.switches["column.confirmed"]
        let scroll = app.scrollViews.containing(.textField, identifier: "column.field.width").firstMatch
        reveal(confirmation, in: scroll)
        XCTAssertEqual(confirmation.value as? String, "0")
        confirmation.tap()
        XCTAssertEqual(confirmation.value as? String, "1")
        XCTAssertEqual(complete.value as? String, "0")
        attachScreenshot(name: "只確認自動角柱，保持完整斷面未提供")
        app.buttons["column.save"].tap()
        waitForDismissal(form)
        assertLabel(selection, contains: "已確認")
        assertLabel(selection, contains: "外露")
        assertLabel(selection, contains: "完整柱心未知")
        app.buttons["columns.done"].tap()
        assertLabel(app.staticTexts["roomplan.summary"], contains: "柱 4")
        attachScreenshot(name: "確認角柱後仍保留外露面幾何")
    }

    @MainActor
    func testBDeletingAutomaticCandidateUpdatesRoomAndDoesNotReturnOnReopeningEditor() {
        let app = launchAutomaticallyDetectedRoom()
        openEditor(app)
        columnRow("C3", app: app).tap()
        assertLabel(app.staticTexts["columns.selection"], contains: "C3 角柱")
        let delete = app.buttons["columns.delete"]
        reveal(delete, in: editorScroll(app), direction: .down)
        delete.tap()
        let alert = app.alerts["刪除 C3？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["刪除"].tap()
        waitForDismissal(alert)
        XCTAssertFalse(app.tables["columns.measurements"].cells["columns.row.C3"].exists)
        app.buttons["columns.done"].tap()
        assertLabel(app.staticTexts["roomplan.summary"], contains: "柱 3")
        XCTAssertTrue(app.buttons["roomplan.columns"].label.contains("（3）"))
        attachScreenshot(name: "刪除自動候選後平面圖與柱數同步")
        openEditor(app)
        for label in ["C1", "C2", "C4"] { _ = columnRow(label, app: app) }
        XCTAssertFalse(app.tables["columns.measurements"].cells["columns.row.C3"].exists)
        app.buttons["columns.done"].tap()
        assertLabel(app.staticTexts["roomplan.summary"], contains: "柱 3")
    }

    @MainActor
    func testCAutomaticColumnsRemainAccessibleAfterRotationAndAppearInComponents() {
        let app = launchAutomaticallyDetectedRoom()
        XCUIDevice.shared.orientation = .landscapeLeft
        let compact = app.buttons["roomplan.columns.compact"]
        XCTAssertTrue(compact.waitForExistence(timeout: 8))
        XCTAssertTrue(compact.isHittable)
        XCTAssertTrue(app.segmentedControls["roomplan.displayMode"].buttons["2D 平面圖"].isSelected)
        attachScreenshot(name: "橫向自動柱位圖保留柱位入口")
        compact.tap()
        XCTAssertTrue(app.segmentedControls["columns.tool"].waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .portrait
        let portrait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = app.windows.firstMatch.frame
            return frame.height > frame.width && app.buttons["columns.done"].isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 8), .completed)
        columnRow("C4", app: app).tap()
        assertLabel(app.staticTexts["columns.selection"], contains: "C4 角柱")
        assertLabel(app.staticTexts["columns.selection"], contains: "完整柱心未知")
        app.buttons["columns.done"].tap()

        let modes = app.segmentedControls["roomplan.displayMode"]
        XCTAssertTrue(modes.waitForExistence(timeout: 5))
        modes.buttons["構件清單"].tap()
        let table = app.tables["roomplan.components"]
        for label in ["C1", "C2", "C3", "C4"] {
            let row = table.cells["component.\(label)"]
            reveal(row, in: table)
            XCTAssertTrue(row.exists)
        }
        let corner = table.cells["component.C3"]
        reveal(corner, in: table, direction: .down)
        corner.tap()
        XCTAssertTrue(modes.buttons["2D 平面圖"].isSelected)
        assertLabel(app.staticTexts["roomplan.selection"], contains: "C3 角柱")
        assertLabel(app.staticTexts["roomplan.selection"], contains: "外露")
        assertLabel(app.staticTexts["roomplan.selection"], contains: "完整柱心未知")
        attachScreenshot(name: "自動角柱可由構件清單選取回平面圖")
    }

    @MainActor
    private func launchAutomaticallyDetectedRoom() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        // The fixture's payload starts empty. The result controller invokes the
        // same detector used after a real scan, rather than opening prebuilt C1s.
        app.launchArguments = ["--automatic-columns-preview"]
        app.launch()
        XCTAssertTrue(app.navigationBars["自動辨識範例（非實測）"].waitForExistence(timeout: 10))
        assertLabel(app.staticTexts["roomplan.summary"], contains: "柱 4", timeout: 20)
        assertLabel(app.staticTexts["roomplan.selection"], contains: "自動辨識 4 根柱")
        XCTAssertTrue(app.segmentedControls["roomplan.displayMode"].buttons["2D 平面圖"].isSelected)
        let button = app.buttons["roomplan.columns"]
        XCTAssertTrue(button.exists && button.isEnabled)
        return app
    }

    @MainActor
    private func openEditor(_ app: XCUIApplication) {
        let button = app.buttons["roomplan.columns"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        XCTAssertTrue(app.segmentedControls["columns.tool"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func editorScroll(_ app: XCUIApplication) -> XCUIElement {
        app.scrollViews.containing(.segmentedControl, identifier: "columns.tool").firstMatch
    }

    private enum Direction { case up, down }

    @MainActor
    @discardableResult
    private func reveal(_ element: XCUIElement, in scroll: XCUIElement, direction: Direction = .up,
                        required: Bool = true) -> Bool {
        for _ in 0..<8 {
            if element.exists && element.isHittable { return true }
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: direction == .up ? 0.82 : 0.25))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: direction == .up ? 0.25 : 0.82))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        let visible = element.exists && element.isHittable
        if required { XCTAssertTrue(visible, "Unable to reveal \(element.identifier)") }
        return visible
    }

    @MainActor
    @discardableResult
    private func columnRow(_ label: String, app: XCUIApplication) -> XCUIElement {
        let outer = editorScroll(app), table = app.tables["columns.measurements"]
        let viewport = app.windows.firstMatch.frame.insetBy(dx: 0, dy: 90)
        // Bring the table into the outer viewport before scrolling its rows;
        // table cells are virtualized once four candidates exceed its height.
        for _ in 0..<7 {
            if table.exists && table.isHittable && viewport.contains(table.frame) { break }
            let start = outer.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.82))
            let end = outer.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.25))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        let row = table.cells["columns.row.\(label)"]
        if !reveal(row, in: table, required: false) { reveal(row, in: table, direction: .down) }
        XCTAssertTrue(row.exists)
        return row
    }

    @MainActor
    private func assertLabel(_ element: XCUIElement, contains text: String, timeout: TimeInterval = 5) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label CONTAINS %@", text), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: timeout), .completed)
    }

    @MainActor
    private func waitForDismissal(_ element: XCUIElement) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed)
    }

    private func attachScreenshot(name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
