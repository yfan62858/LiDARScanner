import XCTest

final class ColumnUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testAManualColumnCanBeConfirmedEditedAndSelectedInRoomPlan() {
        let app = launchColumnEditor()
        beginManualColumn(app)
        fill(app.textFields["column.field.width"], with: "0.45")
        fill(app.textFields["column.field.depth"], with: "0.55")
        let confirmation = app.switches["column.confirmed"]
        reveal(confirmation, in: formScroll(app), app: app)
        confirmation.tap()
        XCTAssertEqual(confirmation.value as? String, "1")
        app.buttons["column.save"].tap()
        waitForDismissal(app.navigationBars["新增 C3"])
        assertLabel(app.staticTexts["columns.selection"], contains: "C3")
        assertLabel(app.staticTexts["columns.selection"], contains: "已確認")
        assertLabel(app.staticTexts["columns.selection"], contains: "柱高未量測")
        let added = columnRow("C3", app: app)
        XCTAssertTrue(added.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "寬 0.450 × 深 0.550")).firstMatch.exists)
        attachScreenshot(name: "手動定位方柱並確認尺寸")

        let edit = app.buttons["columns.edit"]
        reveal(edit, in: editorScroll(app), app: app, direction: .down)
        edit.tap()
        XCTAssertTrue(app.navigationBars["編輯 C3"].waitForExistence(timeout: 5))
        fill(app.textFields["column.field.width"], with: "0.65")
        app.buttons["column.save"].tap()
        waitForDismissal(app.navigationBars["編輯 C3"])
        assertLabel(app.staticTexts["columns.selection"], contains: "寬 0.650 × 深 0.550")

        app.buttons["columns.done"].tap()
        let modes = app.segmentedControls["roomplan.displayMode"]
        XCTAssertTrue(modes.waitForExistence(timeout: 5))
        modes.buttons["構件清單"].tap()
        let table = app.tables["roomplan.components"]
        let component = table.cells["component.C3"]
        reveal(component, in: table, app: app)
        XCTAssertTrue(component.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "0.650")).firstMatch.exists)
        component.tap()
        XCTAssertTrue(modes.buttons["2D 平面圖"].isSelected)
        assertLabel(app.staticTexts["roomplan.selection"], contains: "C3")
        assertLabel(app.staticTexts["roomplan.selection"], contains: "0.650")
        attachScreenshot(name: "新增柱在 RoomPlan 平面圖與構件清單同步")
    }

    @MainActor
    func testBMissingAndNegativeDimensionsAreRejectedWithoutCreatingColumn() {
        let app = launchColumnEditor()
        beginManualColumn(app)
        app.buttons["column.save"].tap()
        let alert = app.alerts["請檢查柱尺寸"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "寬、深")).firstMatch.exists)
        attachScreenshot(name: "空白尺寸不能儲存為柱")
        alert.buttons["知道了"].tap()
        XCTAssertTrue(app.navigationBars["新增 C3"].exists)
        fill(app.textFields["column.field.width"], with: "-0.45")
        fill(app.textFields["column.field.depth"], with: "0.55")
        app.buttons["column.save"].tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "大於 0")).firstMatch.exists)
        alert.buttons["知道了"].tap()
        app.navigationBars["新增 C3"].buttons["取消"].tap()
        waitForDismissal(app.navigationBars["新增 C3"])
        XCTAssertFalse(app.tables["columns.measurements"].cells["columns.row.C3"].exists)
        app.buttons["columns.done"].tap()
        XCTAssertTrue(app.buttons["roomplan.columns"].label.contains("（2）"))
    }

    @MainActor
    func testCDeleteCanBeCancelledAndConfirmedWithoutRemovingOtherColumns() {
        let app = launchColumnEditor()
        beginManualColumn(app)
        fill(app.textFields["column.field.width"], with: "0.45")
        fill(app.textFields["column.field.depth"], with: "0.55")
        app.buttons["column.save"].tap()
        waitForDismissal(app.navigationBars["新增 C3"])
        assertLabel(app.staticTexts["columns.selection"], contains: "C3")
        let delete = app.buttons["columns.delete"]
        reveal(delete, in: editorScroll(app), app: app)
        delete.tap()
        let alert = app.alerts["刪除 C3？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["取消"].tap()
        assertLabel(app.staticTexts["columns.selection"], contains: "C3")
        delete.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["刪除"].tap()
        waitForDismissal(alert)
        assertLabel(app.staticTexts["columns.selection"], contains: "C1")
        XCTAssertFalse(app.tables["columns.measurements"].cells["columns.row.C3"].exists)
        _ = columnRow("C1", app: app)
        _ = columnRow("C2", app: app)
        attachScreenshot(name: "刪除指定柱並保留其餘柱")
        app.buttons["columns.done"].tap()
        XCTAssertTrue(app.buttons["roomplan.columns"].label.contains("（2）"))
    }

    @MainActor
    func testDMeshSectionFitsAndCanBeSaved() throws {
        let app = launchColumnEditor()
        app.segmentedControls["columns.tool"].buttons["斷面擬合"].tap()
        app.segmentedControls["columns.radius"].buttons["0.5 m"].tap()
        let canvas = app.descendants(matching: .any).matching(identifier: "columns.canvas").firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        // This fixture contains an unselected, complete four-face section at
        // X=0.85/Z=-1.05. Its 0.4 × 0.5 m rectangle is isolated in this radius.
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.59, dy: 0.35)).tap()
        let form = app.navigationBars["編輯 C3"]
        XCTAssertTrue(form.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "候選來自 Mesh 四面斷面")).firstMatch.exists)
        let width = try XCTUnwrap(Double(app.textFields["column.field.width"].value as? String ?? ""))
        let depth = try XCTUnwrap(Double(app.textFields["column.field.depth"].value as? String ?? ""))
        // Equivalent width/depth axes may be exchanged by a rectangle fit.
        let sizes = [width, depth].sorted()
        XCTAssertEqual(sizes[0], 0.4, accuracy: 0.015)
        XCTAssertEqual(sizes[1], 0.5, accuracy: 0.015)
        XCTAssertEqual(width * depth, 0.2, accuracy: 0.01)
        attachScreenshot(name: "Mesh 四面斷面產生待確認方柱候選")
        app.buttons["column.save"].tap()
        waitForDismissal(form)
        assertLabel(app.staticTexts["columns.selection"], contains: "C3")
        assertLabel(app.staticTexts["columns.selection"], contains: "Mesh 斷面擬合")
        assertLabel(app.staticTexts["columns.selection"], contains: "待確認")
        assertLabel(app.staticTexts["columns.selection"], contains: "柱高未量測")
        _ = columnRow("C3", app: app)
        app.buttons["columns.done"].tap()
        let modes = app.segmentedControls["roomplan.displayMode"]
        XCTAssertTrue(modes.waitForExistence(timeout: 5))
        modes.buttons["構件清單"].tap()
        let table = app.tables["roomplan.components"]
        let component = table.cells["component.C3"]
        reveal(component, in: table, app: app)
        component.tap()
        XCTAssertTrue(modes.buttons["2D 平面圖"].isSelected)
        assertLabel(app.staticTexts["roomplan.selection"], contains: "C3")
        assertLabel(app.staticTexts["roomplan.selection"], contains: "Mesh 斷面擬合")
        attachScreenshot(name: "Mesh 擬合方柱保存並同步到 RoomPlan")
    }

    /// The last test intentionally leaves the app displaying C1/C2 so its
    /// synthetic column section and distance overlay can be inspected manually.
    @MainActor
    func testDemoMissingMeshIsRejectedAndColumnDistanceCanBeInspected() {
        let app = launchColumnEditor()
        let tools = app.segmentedControls["columns.tool"]
        tools.buttons["斷面擬合"].tap()
        app.segmentedControls["columns.radius"].buttons["0.5 m"].tap()
        let canvas = app.descendants(matching: .any).matching(identifier: "columns.canvas").firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        // The fixture has no section points near the room origin. A tap there
        // must report missing evidence instead of inventing another column.
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let alert = app.alerts["無法建立方柱"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "資料不足")).firstMatch.exists)
        attachScreenshot(name: "缺少柱面資料時拒絕自動補背面")
        alert.buttons["知道了"].tap()
        tools.buttons["選取柱"].tap()

        columnRow("C1", app: app).tap()
        let table = app.tables["columns.measurements"]
        let distance = table.cells["columns.distance.C2"]
        reveal(distance, in: editorScroll(app), app: app, assertVisible: false)
        if !distance.isHittable { reveal(distance, in: table, app: app) }
        XCTAssertTrue(distance.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "柱心距 2.221 m")).firstMatch.exists)
        XCTAssertTrue(distance.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "最短淨距")).firstMatch.exists)
        distance.tap()
        attachScreenshot(name: "C1 與 C2 柱心距及最短淨距")
        scrollEditorToTop(app)
        XCTAssertTrue(app.navigationBars["柱位與柱距"].exists)
        attachScreenshot(name: "柱位範例：方柱輪廓、Mesh 斷面與柱心連線")
    }

    @MainActor
    func testEColumnEditorRemainsReachableFromLandscapeResult() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--columns-preview"]
        app.launch()
        XCTAssertTrue(app.buttons["roomplan.columns"].waitForExistence(timeout: 10))
        XCUIDevice.shared.orientation = .landscapeLeft
        let compact = app.buttons["roomplan.columns.compact"]
        XCTAssertTrue(compact.waitForExistence(timeout: 5))
        compact.tap()
        XCTAssertTrue(app.segmentedControls["columns.tool"].waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["columns.done"].waitForExistence(timeout: 5))
        app.buttons["columns.done"].tap()
        XCTAssertTrue(app.buttons["roomplan.columns"].waitForExistence(timeout: 5))
        attachScreenshot(name: "橫向柱位入口與直向結果可正常切換")
    }

    @MainActor
    private func launchColumnEditor() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--columns-preview"]
        app.launch()
        let button = app.buttons["roomplan.columns"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        XCTAssertTrue(app.segmentedControls["columns.tool"].waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func beginManualColumn(_ app: XCUIApplication) {
        scrollEditorToTop(app)
        app.segmentedControls["columns.tool"].buttons["手動新增"].tap()
        let canvas = app.descendants(matching: .any).matching(identifier: "columns.canvas").firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.55)).tap()
        XCTAssertTrue(app.navigationBars["新增 C3"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func fill(_ field: XCUIElement, with text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        let current = field.value as? String ?? ""
        let existing = current == field.placeholderValue ? "" : current
        if !existing.isEmpty { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count)) }
        field.typeText(text)
    }

    @MainActor
    private func editorScroll(_ app: XCUIApplication) -> XCUIElement {
        app.scrollViews.containing(.segmentedControl, identifier: "columns.tool").firstMatch
    }

    @MainActor
    private func formScroll(_ app: XCUIApplication) -> XCUIElement {
        app.scrollViews.containing(.textField, identifier: "column.field.width").firstMatch
    }

    private enum ScrollDirection { case up, down }

    @MainActor
    @discardableResult
    private func reveal(_ element: XCUIElement, in scroll: XCUIElement, app: XCUIApplication,
                        direction: ScrollDirection = .up, assertVisible: Bool = true) -> Bool {
        for _ in 0..<9 {
            if element.exists && element.isHittable { return true }
            // The outer scroll view has padding beside its nested chart/table.
            // Drag in that padding to avoid scrolling a different surface.
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: direction == .up ? 0.82 : 0.25))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: direction == .up ? 0.25 : 0.82))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        let visible = element.exists && element.isHittable
        if assertVisible { XCTAssertTrue(visible, "Unable to reveal \(element.identifier).\n\(app.debugDescription)") }
        return visible
    }

    @MainActor
    @discardableResult
    private func columnRow(_ label: String, app: XCUIApplication) -> XCUIElement {
        let table = app.tables["columns.measurements"]
        let row = table.cells["columns.row.\(label)"]
        reveal(row, in: editorScroll(app), app: app, assertVisible: false)
        if !row.isHittable { reveal(row, in: table, app: app) }
        XCTAssertTrue(row.exists)
        return row
    }

    @MainActor
    private func scrollEditorToTop(_ app: XCUIApplication) {
        let scroll = editorScroll(app), tools = app.segmentedControls["columns.tool"]
        for _ in 0..<6 {
            if tools.exists && tools.isHittable { return }
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.25))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.82))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(tools.isHittable)
    }

    @MainActor
    private func assertLabel(_ element: XCUIElement, contains text: String) {
        let predicate = NSPredicate(format: "exists == true AND label CONTAINS %@", text)
        let ready = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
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
