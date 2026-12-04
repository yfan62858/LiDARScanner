import Foundation
import Testing
import UIKit
import PDFKit
import RoomPlan
import ZIPFoundation
@testable import LiDARScanner

struct ColumnPersistenceTests {
    private func archive(_ entries: [(String, Data)], in folder: URL, name: String) throws -> URL {
        let url = folder.appendingPathComponent(name).appendingPathExtension("zip")
        let archive = try Archive(url: url, accessMode: .create)
        for (path, data) in entries {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position)..<min(Int(position) + size, data.count))
            }
        }
        return url
    }

    private func expectSameComponents(_ before: CapturedRoom, _ after: CapturedRoom) {
        let original = FloorPlanDocument(room: before).elements
        let reopened = FloorPlanDocument(room: after).elements
        #expect(original.map(\.id) == reopened.map(\.id))
        #expect(original.map { $0.kind.rawValue } == reopened.map { $0.kind.rawValue })
        #expect(original.map(\.length) == reopened.map(\.length))
        #expect(original.map(\.height) == reopened.map(\.height))
        #expect(original.map(\.start) == reopened.map(\.start))
        #expect(original.map(\.end) == reopened.map(\.end))
        #expect(original.map(\.parentIdentifier) == reopened.map(\.parentIdentifier))
        #expect(original.map(\.polygonCorners) == reopened.map(\.polygonCorners))
    }

    @Test func roomPlanZIPRoundTripKeepsColumnGeometryProvenanceAndOriginalRoomComponents() throws {
        let room = try SavedScanPreviewFixtures.room()
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let roomURL = try RoomPlanExportManager.writeRoom(room, format: .json, folder: folder)
        let originalJSON = try Data(contentsOf: roomURL)
        let payload = ColumnPreviewFixtures.payload
        var document = FloorPlanDocument(room: room)
        document.columns = payload.columns
        try RoomPlanExportManager.writeColumnFiles(payload: payload, folder: folder, document: document)
        #expect(try Data(contentsOf: roomURL) == originalJSON)
        let zip = try RoomPlanExportManager.zip(folder: folder)
        defer { try? FileManager.default.removeItem(at: zip) }
        let reopened = try ScanFileImporter.open(zip)
        guard case .room(let restoredRoom, let modelURL) = reopened.content else {
            Issue.record("Expected a RoomPlan archive with a column companion"); return
        }
        #expect(modelURL == nil)
        let restored = try #require(reopened.columnPayload)
        #expect(restored.version == payload.version)
        #expect(restored.sectionY == payload.sectionY)
        #expect(restored.sectionPoints == payload.sectionPoints)
        #expect(restored.columns == payload.columns)
        #expect(restored.columns[0].source == .mesh && restored.columns[0].isConfirmed)
        #expect(restored.columns[1].source == .manual && !restored.columns[1].isConfirmed)
        #expect(restored.columns.allSatisfy { $0.height == nil })
        expectSameComponents(room, restoredRoom)
    }

    @Test func legacyRoomPlanZIPWithoutColumnCompanionStillOpens() throws {
        let room = try SavedScanPreviewFixtures.room()
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try RoomPlanExportManager.writeRoom(room, format: .json, folder: folder)
        let zip = try RoomPlanExportManager.zip(folder: folder)
        defer { try? FileManager.default.removeItem(at: zip) }
        let file = try ScanFileImporter.open(zip)
        guard case .room(let reopened, _) = file.content else { Issue.record("Expected a legacy RoomPlan ZIP"); return }
        #expect(file.columnPayload == nil)
        expectSameComponents(room, reopened)
    }

    @Test func rejectsUnknownColumnVersionInsteadOfSilentlyLosingColumns() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let room = try SavedScanPreviewFixtures.room()
        let roomData = try Data(contentsOf: RoomPlanExportManager.writeRoom(room, format: .json, folder: folder))
        var json = try #require(JSONSerialization.jsonObject(with: ColumnPreviewFixtures.payload.encoded()) as? [String: Any])
        json["version"] = 999
        let invalidPayload = try JSONSerialization.data(withJSONObject: json)
        let zip = try archive([("scan/room.json", roomData), ("scan/columns.json", invalidPayload)], in: folder, name: "future-columns")
        #expect(throws: ColumnScanPayload.PayloadError.self) { try ScanFileImporter.open(zip) }
    }

    @Test func rejectsCompanionFromADifferentScanFolderAndDuplicateCompanions() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let roomData = try Data(contentsOf: RoomPlanExportManager.writeRoom(SavedScanPreviewFixtures.room(), format: .json, folder: folder))
        let columnsData = try ColumnPreviewFixtures.payload.encoded()
        let misplaced = try archive([("scan-a/room.json", roomData), ("scan-b/columns.json", columnsData)], in: folder, name: "misplaced-columns")
        let duplicate = try archive([("scan-a/room.json", roomData), ("scan-a/columns.json", columnsData), ("scan-b/columns.json", columnsData)],
                                    in: folder, name: "duplicate-columns")
        for url in [misplaced, duplicate] {
            do {
                _ = try ScanFileImporter.open(url)
                Issue.record("An ambiguous column companion was accepted: \(url.lastPathComponent)")
            } catch let error as ScanFileImporter.ImportError {
                if case .ambiguousArchive = error {} else { Issue.record("Expected ambiguousArchive; got \(error)") }
            }
        }
    }

    /// Deliberately retained in the Simulator app's Documents/ColumnDemo for
    /// visual review and user delivery. Every artifact belongs to synthetic data.
    @Test @MainActor func writesClearlyLabeledColumnDemoArtifacts() throws {
        let documents = try #require(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        let folder = documents.appendingPathComponent("ColumnDemo", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let payload = ColumnPreviewFixtures.payload
        var document = FloorPlanDocument.preview
        document.columns = payload.columns
        let room = try SavedScanPreviewFixtures.room()
        _ = try RoomPlanExportManager.writeRoom(room, format: .json, folder: folder)
        try RoomPlanExportManager.writeColumnFiles(payload: payload, folder: folder, document: document)
        let pdfURL = try RoomPlanExportManager.writePDF(document: document, folder: folder)
        let pngURL = try RoomPlanExportManager.writePNG(document: document, folder: folder)
        _ = try RoomPlanCADExporter.write(document: document, drawing: .floorPlan, folder: folder)
        _ = try RoomPlanCADExporter.write(document: document, drawing: .model, folder: folder)

        let centerDistance = ColumnGeometry.centerDistance(payload.columns[0], payload.columns[1])
        let clearance = ColumnGeometry.clearance(payload.columns[0], payload.columns[1])
        let disclaimer = "合成範例，非實測，不代表精度"
        let explanation = """
        方柱定位與柱距功能示範
        \(disclaimer)

        本資料夾與 ZIP 的房間、柱位、Mesh 斷面點、來源及確認狀態均為固定合成資料，供畫面與匯出流程驗證。
        C1 的 mesh／已確認標記為範例狀態，不代表曾用裝置掃描或完成現場精度驗收。
        C2 為人工輸入、待確認的範例。

        C1–C2 水平柱心距：\(String(format: "%.6f", centerDistance)) m
        C1–C2 旋轉矩形最短淨距：\(String(format: "%.6f", clearance)) m

        columns.json：自訂方柱及斷面點；room.json：獨立的 RoomPlan 合成構件。
        columns.csv：中心 X/Z、寬深、斷面世界高度、來源、確認狀態；柱高空白表示未量測。
        column_distances.csv：水平柱心距與方柱輪廓最短淨距。
        column_wall_clearances.csv：方柱輪廓至有限牆線的水平最短距；沒有量測牆厚。
        2D/3D DXF 使用毫米，CAD 座標轉換為 (X,Y,Z)=(RoomPlan.x,-RoomPlan.z,RoomPlan.y)。
        3D DXF 只顯示斷面；斷面 Y 不是柱底，未推定或擠出完整柱體。
        此資料未包含 USDZ，可用 App 開啟 ZIP 還原房間構件與柱位。
        """
        try explanation.write(to: folder.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)

        // Put the disclaimer in the image itself so a shared PNG remains clear
        // even after it is separated from the README and archive.
        let image = try #require(UIImage(contentsOfFile: pngURL.path))
        let imageFormat = UIGraphicsImageRendererFormat()
        imageFormat.scale = 1
        imageFormat.opaque = true
        let labeled = UIGraphicsImageRenderer(size: image.size, format: imageFormat).image { context in
            image.draw(at: .zero)
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: image.size.width, height: 92))
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 34, weight: .bold), .foregroundColor: UIColor.systemPurple]
            let text = "方柱定位與柱距｜\(disclaimer)" as NSString
            let size = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: (image.size.width - size.width) / 2, y: 24), withAttributes: attributes)
        }
        try #require(labeled.pngData()).write(to: pngURL, options: .atomic)

        // A cover page identifies the PDF's synthetic room before the original
        // plan and component/column schedules, without altering production PDFs.
        let cover = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 842, height: 595)).pdfData { context in
            context.beginPage()
            let titleAttributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 24, weight: .bold), .foregroundColor: UIColor.systemPurple]
            (disclaimer as NSString).draw(at: CGPoint(x: 36, y: 40), withAttributes: titleAttributes)
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor.black]
            (explanation as NSString).draw(in: CGRect(x: 36, y: 100, width: 770, height: 455), withAttributes: attributes)
        }
        let pdf = try #require(PDFDocument(url: pdfURL))
        let coverPage = try #require(PDFDocument(data: cover)?.page(at: 0))
        pdf.insert(coverPage, at: 0)
        #expect(pdf.write(to: pdfURL))
        let zipURL = folder.appendingPathExtension("zip")
        if FileManager.default.fileExists(atPath: zipURL.path) { try FileManager.default.removeItem(at: zipURL) }
        let zip = try RoomPlanExportManager.zip(folder: folder)
        let reopened = try ScanFileImporter.open(zip)
        #expect(reopened.columnPayload?.columns == payload.columns)
        #expect(try String(contentsOf: folder.appendingPathComponent("README.txt"), encoding: .utf8).contains(disclaimer))
        print("Column demo artifacts: \(folder.path)")
        print("Column demo ZIP: \(zip.path)")
    }
}
