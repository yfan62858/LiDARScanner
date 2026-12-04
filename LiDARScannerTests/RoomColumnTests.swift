import Foundation
import Testing
import simd
@testable import LiDARScanner

struct RoomColumnTests {
    private func column(number: Int = 1, x: Double = 0, z: Double = 0,
                        width: Double = 0.6, depth: Double = 0.4, yaw: Double = 0) -> RoomColumn {
        RoomColumn(number: number, center: ColumnPlanPoint(x: x, z: z), width: width, depth: depth, yaw: yaw,
                   sectionY: 1.2, source: .manual, isConfirmed: true)
    }

    private func outline(_ column: RoomColumn, sides: [Int] = [0, 1, 2, 3], noise: Double = 0) -> [ColumnPlanPoint] {
        let corners = column.corners.map(\.vector)
        return sides.flatMap { side in
            (0...40).map { index in
                let p = corners[side] + (corners[(side + 1) % 4] - corners[side]) * Double(index) / 40
                // Deterministic bounded noise is independent of the fit's grid.
                let offset = SIMD2<Double>(sin(Double(index * 13 + side * 7)), cos(Double(index * 11 + side * 17))) * noise
                return ColumnPlanPoint(p + offset)
            }
        }
    }

    @Test func fitsRotatedTranslatedSectionWithOutliersWithoutInventingHeight() throws {
        for angle in [0.0, 0.37, 0.91, 1.56] {
            let source = column(x: 3.4, z: -2.7, width: 0.7, depth: 0.45, yaw: angle)
            let clutter = (0..<10).map { index in
                ColumnPlanPoint(x: source.center.x + 0.7 * cos(Double(index)),
                                z: source.center.z + 0.7 * sin(Double(index)))
            }
            let fitted = try ColumnGeometry.fitRectangle(points: outline(source, noise: 0.002) + clutter,
                                                          near: source.center, radius: 0.9, sectionY: 1.2, number: 7)
            #expect(simd_distance(fitted.center.vector, source.center.vector) < 0.008)
            let dimensions = [fitted.width, fitted.depth].sorted(), expected = [source.width, source.depth].sorted()
            #expect(abs(dimensions[0] - expected[0]) < 0.012)
            #expect(abs(dimensions[1] - expected[1]) < 0.012)
            #expect(fitted.label == "C7" && fitted.source == .mesh)
            #expect(fitted.height == nil && !fitted.isConfirmed)
            #expect(fitted.sectionY == 1.2)
        }
    }

    @Test func requiresFourObservedFacesWithCoverageAwayFromCorners() throws {
        let source = column(yaw: 0.41)
        for sides in [[0], [0, 1], [0, 1, 2], [0, 2]] {
            #expect(throws: ColumnGeometry.FitError.self) {
                try ColumnGeometry.fitRectangle(points: outline(source, sides: sides), near: source.center,
                                                 radius: 1, sectionY: 0.3, number: 1)
            }
        }
        // Four clusters at corner locations are not four measured faces.
        let corners = source.corners.flatMap { corner in (0..<30).map { _ in corner } }
        #expect(throws: ColumnGeometry.FitError.self) {
            try ColumnGeometry.fitRectangle(points: corners, near: source.center, radius: 1, sectionY: 0.3, number: 1)
        }
    }

    @Test func rejectsCircularAndFilledSectionsAsNonrectangularEvidence() {
        let circle = (0..<180).map { index in
            let angle = Double(index) * .pi / 90
            return ColumnPlanPoint(x: 0.3 * cos(angle), z: 0.3 * sin(angle))
        }
        let filled = (-10...10).flatMap { x in
            (-10...10).map { z in ColumnPlanPoint(x: Double(x) * 0.025, z: Double(z) * 0.025) }
        }
        for points in [circle, filled] {
            #expect(throws: ColumnGeometry.FitError.self) {
                try ColumnGeometry.fitRectangle(points: points, near: ColumnPlanPoint(x: 0, z: 0),
                                                 radius: 1, sectionY: 0, number: 1)
            }
        }
    }

    @Test func refusesInvalidSelectionAndInsufficientEvidence() {
        for radius in [Double.nan, -Double.infinity, -1, 0, 20] {
            #expect(throws: ColumnGeometry.FitError.self) {
                try ColumnGeometry.fitRectangle(points: [], near: ColumnPlanPoint(x: 0, z: 0),
                                                 radius: radius, sectionY: 0, number: 1)
            }
        }
        #expect(throws: ColumnGeometry.FitError.self) {
            try ColumnGeometry.fitRectangle(points: [ColumnPlanPoint(x: .nan, z: 0)], near: ColumnPlanPoint(x: 0, z: 0),
                                             radius: 1, sectionY: 0, number: 1)
        }
    }

    @Test func measuresFiniteRotatedRectanglesAndDetectsOverlapWithoutCornersInside() {
        let a = column(width: 2, depth: 0.2)
        let b = column(number: 2, width: 2, depth: 0.2, yaw: .pi / 2)
        #expect(ColumnGeometry.centerDistance(a, b) == 0)
        // Cross-shaped overlap has no rectangle corner inside its counterpart.
        #expect(ColumnGeometry.clearance(a, b) == 0)
        let c = column(number: 3, x: 2, width: 0.6, depth: 0.4)
        #expect(abs(ColumnGeometry.centerDistance(column(), c) - 2) < 1e-10)
        #expect(abs(ColumnGeometry.clearance(column(), c) - 1.4) < 1e-10)
        let small = column(width: 0.1, depth: 0.1)
        #expect(ColumnGeometry.clearance(small, a) == 0)
        let touching = column(number: 4, x: 0.6)
        #expect(ColumnGeometry.clearance(column(), touching) == 0)
        let rotated = column(number: 5, x: 2, width: 0.4, depth: 0.4, yaw: .pi / 4)
        let expected = 2 - 0.3 - 0.2 * sqrt(2)
        #expect(abs(ColumnGeometry.clearance(column(), rotated) - expected) < 1e-10)
    }

    @Test func wallClearanceUsesFiniteSegmentAndDetectsCrossingsOrEmbeddedEndpoints() {
        let c = column(width: 1, depth: 1)
        #expect(abs(ColumnGeometry.wallClearance(c, wallStart: ColumnPlanPoint(x: -2, z: 2),
                                                wallEnd: ColumnPlanPoint(x: 2, z: 2)) - 1.5) < 1e-10)
        #expect(ColumnGeometry.wallClearance(c, wallStart: ColumnPlanPoint(x: -2, z: 0),
                                            wallEnd: ColumnPlanPoint(x: 2, z: 0)) == 0)
        #expect(ColumnGeometry.wallClearance(c, wallStart: ColumnPlanPoint(x: 0, z: 0),
                                            wallEnd: ColumnPlanPoint(x: 2, z: 2)) == 0)
        let cornerDistance = hypot(1.5, 1.5)
        #expect(abs(ColumnGeometry.wallClearance(c, wallStart: ColumnPlanPoint(x: 2, z: 2),
                                                wallEnd: ColumnPlanPoint(x: 3, z: 2)) - cornerDistance) < 1e-10)
        #expect(abs(ColumnGeometry.wallClearance(c, wallStart: ColumnPlanPoint(x: 2, z: 2),
                                                wallEnd: ColumnPlanPoint(x: 2, z: 2)) - cornerDistance) < 1e-10)
    }

    @Test func sidecarRoundTripPreservesConfirmationSourceAndUnknownHeight() throws {
        let columns = [column(), RoomColumn(number: 2, center: ColumnPlanPoint(x: 2, z: -3), width: 0.4, depth: 0.5,
                                            yaw: 0.72, sectionY: -0.25, source: .mesh)]
        let payload = ColumnScanPayload(sectionY: -0.25, sectionPoints: outline(columns[1]), columns: columns)
        let decoded = try ColumnScanPayload.decode(payload.encoded())
        #expect(decoded.version == 2 && decoded.sectionY == -0.25)
        #expect(decoded.sectionPoints == payload.sectionPoints)
        #expect(decoded.columns == columns)
        #expect(decoded.columns[1].height == nil && !decoded.columns[1].isConfirmed)
    }

    @Test func sidecarRejectsDuplicatesUnsupportedVersionNonfiniteAndOversizedCollections() throws {
        let c = column()
        var duplicateNumber = c; duplicateNumber.id = UUID()
        var duplicateID = c; duplicateID.number = 2
        var nonfiniteColumn = c; nonfiniteColumn.yaw = .nan
        var zeroDimension = c; zeroDimension.width = 0
        var negativeHeight = c; negativeHeight.height = -1
        var unrenderableCoordinate = c; unrenderableCoordinate.center.x = 1e300
        var unsupported = ColumnScanPayload(); unsupported.version = 999
        let invalid = [unsupported, ColumnScanPayload(sectionY: .infinity),
                       ColumnScanPayload(sectionPoints: [ColumnPlanPoint(x: .nan, z: 0)]),
                       ColumnScanPayload(columns: [c, duplicateNumber]), ColumnScanPayload(columns: [c, duplicateID]),
                       ColumnScanPayload(columns: [nonfiniteColumn]), ColumnScanPayload(columns: [zeroDimension]),
                       ColumnScanPayload(columns: [negativeHeight]),
                       ColumnScanPayload(columns: [unrenderableCoordinate]),
                       ColumnScanPayload(sectionPoints: Array(repeating: ColumnPlanPoint(x: 0, z: 0),
                                                              count: ColumnScanPayload.maximumSectionPoints + 1))]
        for payload in invalid {
            #expect(throws: (any Error).self) { try payload.encoded() }
        }
        // Decode validates the sidecar independently of its writer.
        let validJSON = try #require(String(data: ColumnScanPayload(columns: [c]).encoded(), encoding: .utf8))
        let modified = validJSON.replacingOccurrences(of: "\"version\":2", with: "\"version\":999")
        #expect(throws: ColumnScanPayload.PayloadError.self) { try ColumnScanPayload.decode(Data(modified.utf8)) }
    }
}
