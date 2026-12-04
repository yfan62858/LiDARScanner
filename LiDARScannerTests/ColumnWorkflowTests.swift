import Foundation
import Testing
import ZIPFoundation
import simd
@testable import LiDARScanner

struct ColumnWorkflowTests {
    @Test func caseVariantCompanionFilenameStillRestoresColumnData() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let roomURL = try RoomPlanExportManager.writeRoom(SavedScanPreviewFixtures.room(), format: .json, folder: folder)
        let payload = ColumnPreviewFixtures.payload
        let url = folder.appendingPathComponent("case-variant.zip")
        let archive = try Archive(url: url, accessMode: .create)
        for (path, data) in [("scan/room.json", try Data(contentsOf: roomURL)), ("scan/Columns.JSON", try payload.encoded())] {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { offset, size in
                data.subdata(in: Int(offset)..<min(data.count, Int(offset) + size))
            }
        }
        let reopened = try ScanFileImporter.open(url)
        #expect(reopened.columnPayload?.columns == payload.columns)
        #expect(reopened.columnPayload?.sectionPoints == payload.sectionPoints)
    }

    @Test func columnSectionUsesWorldPolygonBoundaryRatherThanAssumedFloorOrRoomOrigin() throws {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4<Float>(2, 5, -1, 1)
        let wall = try #require(FloorPlanDocument.Element(
            id: UUID(), kind: .wall, index: 1, length: 4, height: 4, transform: transform,
            polygonCorners: [SIMD3(-2, -0.7, 0), SIMD3(2, -1.2, 0), SIMD3(2, 1, 0), SIMD3(-2, 1, 0)]))
        let document = FloorPlanDocument(elements: [wall])
        #expect(abs(document.suggestedColumnSectionY - 4.8) < 0.00001)
    }

    @Test func planBoundsRetainColumnsOutsideRoomAndOptionalMeshViewport() {
        let column = RoomColumn(number: 1, center: ColumnPlanPoint(x: -7, z: 4), width: 0.5, depth: 0.8, yaw: 0.37)
        var document = FloorPlanDocument(elements: [], columns: [column])
        #expect(column.corners.allSatisfy { document.bounds.contains($0.cgPoint) })
        document.additionalBounds = CGRect(x: -10, y: -5, width: 20, height: 10)
        #expect(document.bounds.contains(CGPoint(x: 9.9, y: -4.9)))
    }
}
