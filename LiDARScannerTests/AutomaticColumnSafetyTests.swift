import Foundation
import Testing
import simd
@testable import LiDARScanner

struct AutomaticColumnSafetyTests {
    private func roomBoundary(_ outline: [SIMD2<Double>]) -> FloorPlanDocument {
        let walls = outline.indices.compactMap { i -> FloorPlanDocument.Element? in
            let a = outline[i], b = outline[(i + 1) % outline.count], delta = b - a
            let length = simd_length(delta), direction = delta / length
            var transform = matrix_identity_float4x4
            transform.columns.0 = SIMD4(Float(direction.x), 0, Float(direction.y), 0)
            transform.columns.2 = SIMD4(Float(-direction.y), 0, Float(direction.x), 0)
            transform.columns.3 = SIMD4(Float((a.x + b.x) / 2), 1.5, Float((a.y + b.y) / 2), 1)
            return FloorPlanDocument.Element(id: UUID(), kind: .wall, index: i + 1,
                                             length: Float(length), height: 3, transform: transform)
        }
        return FloorPlanDocument(elements: walls)
    }
    @Test func smallRoomOuterBoundaryCannotBecomeItsOwnColumn() {
        let room = roomBoundary([SIMD2(0, 0), SIMD2(1.45, 0), SIMD2(1.45, 1.45), SIMD2(0, 1.45)])
        let result = AutomaticColumnDetector.detect(document: room, payload: ColumnScanPayload(sectionY: 1))
        #expect(result.columns.isEmpty)
    }
    @Test func nearbyWallAttachedColumnsRemainTwoSeparateCandidates() {
        let room = roomBoundary([SIMD2(0, 0), SIMD2(8, 0), SIMD2(8, 8), SIMD2(0, 8),
            SIMD2(0, 5.8), SIMD2(0.4, 5.8), SIMD2(0.4, 5.2), SIMD2(0, 5.2),
            SIMD2(0, 4.4), SIMD2(0.4, 4.4), SIMD2(0.4, 3.8), SIMD2(0, 3.8)])
        let result = AutomaticColumnDetector.detect(document: room, payload: ColumnScanPayload(sectionY: 1))
        #expect(result.columns.count == 2)
        #expect(abs(result.columns[0].center.z - result.columns[1].center.z) > 1.3)
    }
    private func points(_ column: RoomColumn) -> [ColumnPlanPoint] {
        let corners = column.corners
        return (0..<4).flatMap { edge in (0...40).map { i in
            ColumnPlanPoint(corners[edge].vector + (corners[(edge + 1) % 4].vector - corners[edge].vector) * Double(i) / 40)
        } }
    }
    @Test func upperShapeMustMatchOrientationNotJustCenterAndSortedDimensions() {
        let low = RoomColumn(number: 1, center: ColumnPlanPoint(x: 0, z: 0), width: 0.3, depth: 0.9, sectionY: 1)
        var high = low; high.yaw = .pi / 2
        var payload = ColumnScanPayload(sectionY: 1, sectionPoints: points(low))
        payload.upperSectionY = 2.7; payload.upperSectionPoints = points(high)
        let bad = AutomaticColumnDetector.detect(document: .preview, payload: payload)
        #expect(bad.columns.isEmpty)
        // Swapping width/depth AND rotating 90° is the same physical footprint.
        high.width = low.depth; high.depth = low.width
        payload.upperSectionPoints = points(high)
        // Use the preview room's coordinates to keep the candidate inside it.
        var movedLow = low; movedLow.center = ColumnPlanPoint(x: 0, z: 0)
        high.center = movedLow.center
        payload.sectionPoints = points(movedLow); payload.upperSectionPoints = points(high)
        let good = AutomaticColumnDetector.detect(document: .preview, payload: payload)
        #expect(good.columns.count == 1)
    }
    @Test func partialDistanceUsesOnlyObservedFacesAndNeverAnInventedClosingSide() {
        var partial = RoomColumn(number: 1, center: ColumnPlanPoint(x: 0, z: 0), width: 2, depth: 2, source: .roomPlan)
        partial.detection = RoomColumn.Detection(kind: .corner, key: "partial-test",
            visibleOutline: [ColumnPlanPoint(x: 1, z: -1), ColumnPlanPoint(x: 1, z: 1), ColumnPlanPoint(x: -1, z: 1)],
            supportingWallIDs: [], isPartial: true)
        let complete = RoomColumn(number: 2, center: ColumnPlanPoint(x: -1.2, z: -0.7), width: 0.2, depth: 0.2)
        #expect(abs(ColumnGeometry.clearance(partial, complete) - hypot(0.1, 1.6)) < 0.00001)
        #expect(abs(ColumnGeometry.wallClearance(partial, wallStart: ColumnPlanPoint(x: -0.5, z: -0.5),
                                                wallEnd: ColumnPlanPoint(x: -0.5, z: 0.5)) - 0.5) < 0.00001)
    }
    @Test func legacyVersionOneColumnsRemainReadableWithoutNewDetectionFields() throws {
        var payload = ColumnScanPayload(columns: [RoomColumn(number: 1, center: ColumnPlanPoint(x: 0, z: 0), width: 0.4, depth: 0.6)])
        payload.version = 1
        let decoded = try ColumnScanPayload.decode(payload.encoded())
        #expect(decoded.version == 1)
        #expect(decoded.columns == payload.columns)
        #expect(decoded.automaticDetectionVersion == nil)
    }
    @Test func collinearFragmentsMergeButAmbiguousTJunctionIsNotGuessed() throws {
        let source = AutomaticColumnPreview.document
        let original = source.elements[0]
        func part(length: Float, centerFraction: Float) throws -> FloorPlanDocument.Element {
            var transform = original.transform
            let offset = original.transform.columns.0 * (original.length * centerFraction)
            transform.columns.3 += SIMD4(offset.x, offset.y, offset.z, 0)
            return try #require(FloorPlanDocument.Element(id: UUID(), kind: .wall, index: 100, length: length,
                                                         height: original.height, transform: transform))
        }
        var fragmented = source.elements
        fragmented.removeFirst()
        fragmented += try [part(length: original.length / 2, centerFraction: -0.25),
                           part(length: original.length / 2, centerFraction: 0.25)]
        let result = AutomaticColumnDetector.detect(document: FloorPlanDocument(elements: fragmented), payload: ColumnScanPayload(sectionY: 1))
        #expect(result.columns.count == 3)
        // A branch at a corner makes the boundary interpretation ambiguous.
        let host = source.elements[1]
        var transform = host.transform
        transform.columns.3 = host.transform * SIMD4<Float>(-host.length / 2, 0, 0, 1)
        let branch = try #require(FloorPlanDocument.Element(id: UUID(), kind: .wall, index: 99, length: 0.6,
                                                           height: host.height, transform: transform))
        let ambiguous = AutomaticColumnDetector.detect(document: FloorPlanDocument(elements: source.elements + [branch]), payload: ColumnScanPayload(sectionY: 1))
        #expect(ambiguous.columns.isEmpty)
    }
}
