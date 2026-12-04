import XCTest

final class LiDARScannerUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testLaunchShowsModeSelectionBeforeStartingCamera() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["mode.roomplan"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["mode.pointcloud"].exists)
        XCTAssertTrue(app.buttons["home.openSaved"].exists)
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
    func testRoomPlanExportMenuOnlyOffersZIPAndCAD() {
        let app = XCUIApplication()
        app.launchArguments = ["--roomplan-preview"]
        app.launch()
        let export = app.buttons["roomplan.export"]
        XCTAssertTrue(export.waitForExistence(timeout: 10))
        export.tap()
        XCTAssertTrue(app.buttons["全部打包 ZIP"].waitForExistence(timeout: 3))
        // The synthetic preview has no CapturedRoom, so complete ZIP stays disabled.
        XCTAssertFalse(app.buttons["全部打包 ZIP"].isEnabled)
        XCTAssertTrue(app.buttons["3D 結構模型.dxf"].isEnabled)
        XCTAssertTrue(app.buttons["2D 平面圖.dxf"].isEnabled)
        for removedTitle in ["3D 模型 USDZ", "RoomPlan 原始資料 JSON", "尺寸平面圖 PDF", "尺寸平面圖 PNG"] {
            XCTAssertFalse(app.buttons[removedTitle].exists)
        }
        attachScreenshot(app, name: "RoomPlan 三個匯出選項")
    }

    @MainActor
    func testRoomPlanAutoCADFormatsCanBeShared() {
        for title in ["2D 平面圖.dxf", "3D 結構模型.dxf"] {
            let app = XCUIApplication()
            app.launchArguments = ["--roomplan-preview"]
            app.launch()
            let export = app.buttons["roomplan.export"]
            XCTAssertTrue(export.waitForExistence(timeout: 10))
            export.tap()
            XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 3))
            app.buttons[title].tap()
            XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10)
                          || app.buttons["Close"].exists || app.buttons["關閉"].exists)
            XCTAssertTrue(app.staticTexts["roomplan.selection"].label.contains(title))
            attachScreenshot(app, name: title + " 分享")
            app.terminate()
        }
    }

    @MainActor
    func testHomeOpenSavedShowsFilePickerWithoutStartingCamera() {
        let app = XCUIApplication()
        app.launch()
        let open = app.buttons["home.openSaved"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "取消"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["roomplan.finish"].exists)
        attachScreenshot(app, name: "首頁開啟舊檔選擇器")
        cancel.tap()
        XCTAssertTrue(open.isEnabled)
    }

    @MainActor
    func testHomeCanSelectOurDXFFromSystemFilePicker() {
        let app = XCUIApplication()
        app.launchArguments = ["--saved-file-picker-fixture"]
        app.launch()
        let open = app.buttons["home.openSaved"]
        XCTAssertTrue(open.waitForExistence(timeout: 10)); open.tap()
        let file = app.collectionViews.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "2D 平面圖")).firstMatch
        // directoryURL is a starting-location hint. Some runtimes open the app's
        // Documents root, so enter the fixture folder through the real picker.
        if !file.waitForExistence(timeout: 3) {
            let folder = app.collectionViews.cells.matching(NSPredicate(format: "label BEGINSWITH %@", "UITestSavedScans")).firstMatch
            XCTAssertTrue(folder.waitForExistence(timeout: 10))
            // In the Files grid the cell midpoint can fall between the icon
            // and wrapped filename. Use its visible folder icon as the target.
            folder.images.firstMatch.tap()
        }
        let exists = file.waitForExistence(timeout: 15)
        if !exists { print(app.debugDescription) }
        XCTAssertTrue(exists)
        XCTAssertTrue(file.isHittable)
        file.tap()
        let status = app.staticTexts["savedscan.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 15))
        expectation(for: NSPredicate(format: "label CONTAINS %@", "DXF 毫米已轉換為公尺顯示"), evaluatedWith: status)
        waitForExpectations(timeout: 20)
        attachScreenshot(app, name: "從系統選檔器開啟儲存的 DXF")
    }

    @MainActor
    func testHomeReopensOurExportedDXFs() {
        for fixture in ["dxf2d", "dxf3d"] {
            let app = XCUIApplication()
            app.launchArguments = ["--saved-file-fixture", fixture]
            app.launch()
            let open = app.buttons["home.openSaved"]
            XCTAssertTrue(open.waitForExistence(timeout: 10)); open.tap()
            let status = app.staticTexts["savedscan.status"]
            XCTAssertTrue(status.waitForExistence(timeout: 10))
            let loaded = NSPredicate(format: "label CONTAINS %@", "DXF 毫米已轉換為公尺顯示")
            expectation(for: loaded, evaluatedWith: status)
            waitForExpectations(timeout: 20)
            XCTAssertTrue(app.otherElements["savedscan.model"].exists)
            attachScreenshot(app, name: "重新開啟 \(fixture)")
            app.buttons["首頁"].tap()
            XCTAssertTrue(open.waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    @MainActor
    func testHomeReopensRoomPlanZIPWithPlanAndComponents() {
        let app = XCUIApplication()
        app.launchArguments = ["--saved-file-fixture", "roomplan-zip"]
        app.launch()
        let open = app.buttons["home.openSaved"]
        XCTAssertTrue(open.waitForExistence(timeout: 10)); open.tap()
        let modes = app.segmentedControls["roomplan.displayMode"]
        XCTAssertTrue(modes.waitForExistence(timeout: 20))
        let modelReady = NSPredicate(format: "exists == false")
        expectation(for: modelReady, evaluatedWith: app.staticTexts["roomplan.modelStatus"])
        waitForExpectations(timeout: 20)
        modes.buttons["構件清單"].tap()
        XCTAssertEqual(app.tables["roomplan.components"].cells.count, 7)
        app.tables["roomplan.components"].cells["component.D1"].tap()
        XCTAssertTrue(app.staticTexts["roomplan.selection"].label.contains("門 D1"))
        XCTAssertTrue(modes.buttons["2D 平面圖"].isSelected)
        modes.buttons["立面圖"].tap()
        let directions = app.segmentedControls["roomplan.elevation.direction"]
        XCTAssertEqual(directions.buttons.count, 4)
        XCTAssertTrue(directions.buttons["後"].isSelected)
        XCTAssertTrue(app.staticTexts["roomplan.selection"].label.contains("門 D1"))
        XCTAssertTrue(app.staticTexts["roomplan.selection"].label.contains("底高"))
        modes.buttons["2D 平面圖"].tap()
        XCTAssertFalse(app.buttons["roomplan.rescan"].exists)
        attachScreenshot(app, name: "RoomPlan ZIP 還原平面圖與門尺寸")
        app.buttons["首頁"].tap()
        XCTAssertTrue(open.waitForExistence(timeout: 5))
    }

    @MainActor
    func testHomeReopensPointCloudZIPWithMesh() {
        let app = XCUIApplication()
        app.launchArguments = ["--saved-file-fixture", "cloud-zip"]
        app.launch()
        let open = app.buttons["home.openSaved"]
        XCTAssertTrue(open.waitForExistence(timeout: 10)); open.tap()
        let modes = app.segmentedControls["savedscan.displayMode"]
        XCTAssertTrue(modes.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["savedscan.status"].label.contains("頂點 4｜三角形 2"))
        modes.buttons["Mesh"].tap()
        modes.buttons["疊合"].tap()
        attachScreenshot(app, name: "點雲 ZIP 還原 Mesh")
    }

    @MainActor
    func testCorruptSavedFileReportsErrorAndKeepsHomeUsable() {
        let app = XCUIApplication()
        app.launchArguments = ["--saved-file-fixture", "corrupt"]
        app.launch()
        let open = app.buttons["home.openSaved"]
        XCTAssertTrue(open.waitForExistence(timeout: 10)); open.tap()
        XCTAssertTrue(app.alerts["無法開啟檔案"].waitForExistence(timeout: 10))
        app.alerts.buttons["知道了"].tap()
        XCTAssertTrue(open.isEnabled)
        XCTAssertFalse(app.buttons["roomplan.finish"].exists)
    }

    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
