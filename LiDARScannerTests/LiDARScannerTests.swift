import Testing
import UIKit
import PDFKit
import simd
@testable import LiDARScanner

struct LiDARScannerTests {
    private func element(kind: FloorPlanDocument.Kind = .wall, length: Float = 4,
                         height: Float = 2.8, transform: simd_float4x4 = matrix_identity_float4x4) throws -> FloorPlanDocument.Element {
        try #require(FloorPlanDocument.Element(id: UUID(), kind: kind, index: 1,
                                              length: length, height: height, transform: transform))
    }

    @Test func projectsRotatedWallEndpointsInMeters() throws {
        var transform = simd_float4x4(simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 1, 0)))
        transform.columns.3 = SIMD4<Float>(3, 1.4, 5, 1)
        let wall = try element(transform: transform)
        #expect(abs(wall.start.x - 3) < 0.0001)
        #expect(abs(wall.end.x - 3) < 0.0001)
        #expect(abs(wall.start.y - 7) < 0.0001)
        #expect(abs(wall.end.y - 3) < 0.0001)
        #expect(abs(hypot(wall.end.x - wall.start.x, wall.end.y - wall.start.y) - 4) < 0.0001)
    }

    @Test func rejectsInvalidOrVerticalProjection() {
        #expect(FloorPlanDocument.Element(id: UUID(), kind: .wall, index: 1, length: .nan,
                                         height: 2.8, transform: matrix_identity_float4x4) == nil)
        var invalid = matrix_identity_float4x4
        invalid.columns.3.x = .infinity
        #expect(FloorPlanDocument.Element(id: UUID(), kind: .wall, index: 1, length: 4,
                                         height: 2.8, transform: invalid) == nil)
        let vertical = simd_float4x4(simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 0, 1)))
        #expect(FloorPlanDocument.Element(id: UUID(), kind: .wall, index: 1, length: 4,
                                         height: 2.8, transform: vertical) == nil)
    }

    @Test func singleWallAndEmptyDocumentHaveFiniteViewport() throws {
        for document in [FloorPlanDocument(elements: []), FloorPlanDocument(elements: [try element()])] {
            let layout = FloorPlanRenderer.layout(document: document, rect: CGRect(x: 0, y: 0, width: 320, height: 220))
            #expect(layout.scale.isFinite && layout.scale > 0)
            #expect(layout.origin.x.isFinite && layout.origin.y.isFinite)
            #expect(document.bounds.width > 0 && document.bounds.height > 0)
        }
    }

    @Test func pickingPrioritizesDoorOverItsWall() throws {
        let wall = try element()
        let door = try element(kind: .door, length: 0.9)
        let document = FloorPlanDocument(elements: [wall, door])
        let rect = CGRect(x: 0, y: 0, width: 700, height: 500)
        let point = FloorPlanRenderer.layout(document: document, rect: rect).project(.zero)
        #expect(FloorPlanRenderer.nearestElement(to: point, document: document, rect: rect)?.id == door.id)
        #expect(FloorPlanRenderer.nearestElement(to: CGPoint(x: 0, y: 0), document: document, rect: rect) == nil)
    }

    @Test @MainActor func exportsReadablePDFAndPNGWithoutPointCloudOrMesh() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = FloorPlanDocument.preview
        let pdfURL = try RoomPlanExportManager.writePDF(document: document, folder: folder)
        let pdf = try #require(PDFDocument(url: pdfURL))
        #expect(pdf.pageCount == 2)
        let text = try #require(pdf.string)
        #expect(text.contains("W1"))
        #expect(text.contains("D1"))
        #expect(text.contains("F1"))
        #expect(text.contains("O1"))
        #expect(text.contains("5.00"))
        let imageURL = try RoomPlanExportManager.writePNG(document: document, folder: folder)
        let image = try #require(UIImage(contentsOfFile: imageURL.path)?.cgImage)
        #expect(image.width == 2200 && image.height == 1640)
        // Keep an inspectable copy in the test container for visual verification.
        let previewURL = FileManager.default.temporaryDirectory.appendingPathComponent("roomplan-test-preview.png")
        try Data(contentsOf: imageURL).write(to: previewURL)
    }

    @Test @MainActor func PDFPaginatesAllComponents() throws {
        let template = try element()
        let elements = try (1...40).map { index in
            try #require(FloorPlanDocument.Element(id: UUID(), kind: .wall, index: index,
                                                   length: template.length, height: template.height,
                                                   transform: template.transform))
        }
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try RoomPlanExportManager.writePDF(document: FloorPlanDocument(elements: elements), folder: folder)
        let pdf = try #require(PDFDocument(url: url))
        #expect(pdf.pageCount == 4)
        #expect(pdf.page(at: 3)?.string?.contains("W40") == true)
    }
}
