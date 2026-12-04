import Foundation
import Testing
import UIKit
@testable import LiDARScanner

struct AutomaticColumnDemoTests {
    @Test @MainActor func exportsAutomaticallyDetectedSyntheticRoomAndReopensAllCandidates() throws {
        var document = AutomaticColumnPreview.document
        let payload = AutomaticColumnDetector.detect(document: document, payload: AutomaticColumnPreview.payload)
        #expect(payload.columns.count == 4)
        document.columns = payload.columns
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AutomaticColumnDemo", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let room = try SavedScanPreviewFixtures.room(document: document)
        _ = try RoomPlanExportManager.writeRoom(room, format: .json, folder: folder)
        try RoomPlanExportManager.writeColumnFiles(payload: payload, folder: folder, document: document)
        _ = try RoomPlanCADExporter.write(document: document, drawing: .floorPlan, folder: folder)
        _ = try RoomPlanCADExporter.write(document: document, drawing: .model, folder: folder)
        _ = try RoomPlanExportManager.writePDF(document: document, folder: folder)
        let size = CGSize(width: 1400, height: 1050)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            FloorPlanRenderer.drawPage(document: document, size: size, context: renderer.cgContext)
            UIColor.white.setFill(); renderer.fill(CGRect(x: 0, y: 0, width: size.width, height: 48))
            ("自動辨識柱子｜合成範例，非實測" as NSString).draw(at: CGPoint(x: 420, y: 15),
                withAttributes: [.font: UIFont.systemFont(ofSize: 24, weight: .bold), .foregroundColor: UIColor.systemPurple])
        }
        try #require(image.pngData()).write(to: folder.appendingPathComponent("automatic-columns.png"))
        let report = """
        自動辨識柱子：合成範例，非實測，不代表精度。
        原始 payload 沒有柱、沒有人工點選；同一正式演算法辨識出：
        \(payload.automaticDetectionMessage ?? "")
        場景：10×7m、2角柱、1靠牆柱、1高低Mesh斷面一致的獨立柱。
        這是與使用者照片相似的合成幾何，未從照片重建實際掃描座標。
        靠牆柱/角柱只提供可見輪廓及外露範圍，參考框中心不是完整柱心，背面未補成實測。
        CSV 的未知完整尺寸/柱心/柱心距留空；額外提供外露/參考/可見輪廓距離欄。
        所有自動結果維持待確認，可在 App 開啟 ZIP 重新檢視並修正。
        """
        try report.write(to: folder.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)
        let zip = folder.appendingPathExtension("zip")
        if FileManager.default.fileExists(atPath: zip.path) { try FileManager.default.removeItem(at: zip) }
        _ = try RoomPlanExportManager.zip(folder: folder)
        let reopened = try ScanFileImporter.open(zip)
        let restored = try #require(reopened.columnPayload)
        #expect(restored.columns == payload.columns)
        #expect(restored.automaticDetectionVersion == AutomaticColumnDetector.currentVersion)
        #expect(restored.upperSectionPoints == payload.upperSectionPoints)
        guard case .room(let restoredRoom, _) = reopened.content else { Issue.record("Expected RoomPlan room"); return }
        let originalSurfaces = FloorPlanDocument(room: room).elements
        #expect(FloorPlanDocument(room: restoredRoom).elements.map(\.id) == originalSurfaces.map(\.id))
        print("Automatic column demo: \(folder.path)")
    }
}
