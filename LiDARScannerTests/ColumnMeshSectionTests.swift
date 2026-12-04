import Testing
import simd
@testable import LiDARScanner

struct ColumnMeshSectionTests {
    private let face: [[SIMD3<Float>]] = [
        [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 2, 0)],
        [SIMD3(0, 0, 0), SIMD3(1, 2, 0), SIMD3(0, 2, 0)]
    ]

    @Test func cutsAVerticalFaceAtItsActualHeightWithoutProjectingAllVertices() throws {
        let triangle = [SIMD3<Float>(0, 0, 0), SIMD3(2, 0, 0), SIMD3(0, 2, 0)]
        let points = ColumnMeshSection.sample(triangles: [triangle], sectionY: 1.5)
        #expect(points.count >= 25)
        #expect(abs(try #require(points.map(\.x).min())) < 0.00001)
        #expect(abs(try #require(points.map(\.x).max()) - 0.5) < 0.00001)
        #expect(points.allSatisfy { abs($0.z) < 0.00001 })
        let sorted = points.map(\.x).sorted()
        #expect(zip(sorted, sorted.dropFirst()).allSatisfy { $1 - $0 <= 0.020_001 })
        #expect(ColumnMeshSection.sample(triangles: [triangle], sectionY: 2.5).isEmpty)
    }

    @Test func doesNotTurnFloorsOrIsolatedVertexTouchesIntoColumnSupport() {
        let floor = [SIMD3<Float>(0, 1, 0), SIMD3(1, 1, 0), SIMD3(1, 1, 1)]
        #expect(ColumnMeshSection.sample(triangles: [floor], sectionY: 1).isEmpty)
        #expect(ColumnMeshSection.sample(triangles: [floor], sectionY: 1.01).isEmpty)
        let tip = [SIMD3<Float>(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 2, 0)]
        #expect(ColumnMeshSection.sample(triangles: [tip], sectionY: 2).isEmpty)
    }

    @Test func retainsObservedCoplanarEdgesButDoesNotFillTheSectionInterior() throws {
        let edge = [SIMD3<Float>(0, 1, 0), SIMD3(1, 1, 0), SIMD3(0, 2, 0)]
        let points = ColumnMeshSection.sample(triangles: [edge], sectionY: 1)
        #expect(points.count == 51)
        #expect(abs(try #require(points.map(\.x).min())) < 0.00001)
        #expect(abs(try #require(points.map(\.x).max()) - 1) < 0.00001)
        #expect(points.allSatisfy { $0.z == 0 })
    }

    @Test func appliesAnchorRotationAndTranslationBeforeIntersectingWorldHeight() throws {
        var transform = simd_float4x4(simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 1, 0)))
        transform.columns.3 = SIMD4(4, 7, -3, 1)
        let points = ColumnMeshSection.sample(triangles: face, sectionY: 8, transform: transform)
        #expect(points.count >= 50)
        #expect(points.allSatisfy { abs($0.x - 4) < 0.00001 })
        #expect(abs(try #require(points.map(\.z).min()) + 4) < 0.00001)
        #expect(abs(try #require(points.map(\.z).max()) + 3) < 0.00001)
        #expect(ColumnMeshSection.sample(triangles: face, sectionY: 1, transform: transform).isEmpty)
    }

    @Test func deduplicatesRepeatedMeshFacesInCentimeterCells() {
        let once = ColumnMeshSection.sample(triangles: face, sectionY: 1)
        let repeated = ColumnMeshSection.sample(triangles: Array(repeating: face, count: 30).flatMap { $0 }, sectionY: 1)
        #expect(once.count == repeated.count)
        let keys = repeated.map { "\(Int(($0.x * 100).rounded())),\(Int(($0.z * 100).rounded()))" }
        #expect(Set(keys).count == repeated.count)
    }

    @Test func rejectsInvalidDegenerateAndOversizedTrianglesAndSectionHeights() {
        let invalid: [[SIMD3<Float>]] = [
            [SIMD3(.nan, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 2, 0)],
            [SIMD3(0, 0, 0), SIMD3(1, .infinity, 0), SIMD3(0, 2, 0)],
            [SIMD3(0, 0, 0), SIMD3(20, 0, 0), SIMD3(0, 2, 0)],
            [SIMD3(0, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 2, 0)],
            [SIMD3(101, 0, 0), SIMD3(102, 0, 0), SIMD3(101, 2, 0)],
            [SIMD3(0, 0, 0), SIMD3(1, 0, 0)]
        ]
        #expect(ColumnMeshSection.sample(triangles: invalid, sectionY: 1).isEmpty)
        #expect(ColumnMeshSection.sample(triangles: face, sectionY: .nan).isEmpty)
        #expect(ColumnMeshSection.sample(triangles: face, sectionY: .infinity).isEmpty)
        #expect(ColumnMeshSection.sample(triangles: face, sectionY: 101).isEmpty)
        #expect(ColumnMeshSection.sample(anchors: [], sectionY: 1).isEmpty)
    }

    @Test func stopsAtThePointLimitWithoutEmittingNonfiniteCoordinates() {
        let triangles = (0..<18_000).map { index -> [SIMD3<Float>] in
            let x = Float(index % 150) * 0.1
            let z = Float(index / 150) * 0.1
            return [SIMD3(x, 0, z), SIMD3(x + 0.08, 0, z), SIMD3(x, 2, z)]
        }
        let points = ColumnMeshSection.sample(triangles: triangles, sectionY: 1)
        #expect(points.count == 50_000)
        #expect(points.allSatisfy { $0.x.isFinite && $0.z.isFinite })
    }

    @Test func snapshotBudgetIsBoundedAndSharedAcrossAnchorsInsteadOfDroppingTheLastOnes() {
        let quotas = ColumnMeshSection.snapshotQuotas(faceCounts: [1, 900_000, 900_000])
        #expect(quotas.reduce(0, +) == 300_000)
        #expect(quotas[0] == 1)
        #expect(quotas[1] > 0 && quotas[2] > 0 && abs(quotas[1] - quotas[2]) <= 1)
        #expect(ColumnMeshSection.snapshotQuotas(faceCounts: [2, 3, 4]) == [2, 3, 4])
        #expect(ColumnMeshSection.snapshotQuotas(faceCounts: [Int.max, Int.max], maximumTriangles: Int.max) == [150_000, 150_000])
        #expect(ColumnMeshSection.snapshotQuotas(faceCounts: [2, 3], maximumTriangles: 0) == [0, 0])
        #expect(ColumnMeshSection.snapshotQuotas(faceCounts: [0, -1, 2], maximumTriangles: 4) == [0, 0, 2])
        let scarce = ColumnMeshSection.snapshotQuotas(faceCounts: Array(repeating: 10, count: 20), maximumTriangles: 4)
        #expect(scarce.reduce(0, +) == 4)
        #expect(scarce.firstIndex(of: 1)! < 5 && scarce.lastIndex(of: 1)! >= 15)
    }

    @Test func slicedMeshFeedsTheFitAndRejectsAnEntireMissingFace() throws {
        for angle in [0.0, 0.37, 1.21] {
            let source = RoomColumn(number: 1, center: ColumnPlanPoint(x: 3.4, z: -2.7),
                                    width: 0.7, depth: 0.45, yaw: angle, sectionY: 4)
            let corners = source.corners
            let sides = (0..<4).map { side -> [[SIMD3<Float>]] in
                let a = corners[side], b = corners[(side + 1) % 4]
                let lowA = SIMD3<Float>(Float(a.x), 3, Float(a.z))
                let lowB = SIMD3<Float>(Float(b.x), 3, Float(b.z))
                let highA = SIMD3<Float>(Float(a.x), 5, Float(a.z))
                let highB = SIMD3<Float>(Float(b.x), 5, Float(b.z))
                return [[lowA, lowB, highB], [lowA, highB, highA]]
            }
            let points = ColumnMeshSection.sample(triangles: sides.flatMap { $0 }, sectionY: 4)
            let fitted = try ColumnGeometry.fitRectangle(points: points, near: source.center,
                                                         radius: 0.9, sectionY: 4, number: 2)
            #expect(hypot(fitted.center.x - source.center.x, fitted.center.z - source.center.z) < 0.008)
            let actual = [fitted.width, fitted.depth].sorted(), expected = [source.width, source.depth].sorted()
            #expect(abs(actual[0] - expected[0]) < 0.012 && abs(actual[1] - expected[1]) < 0.012)
            #expect(fitted.height == nil && !fitted.isConfirmed && fitted.source == .mesh)
            for missingSide in 0..<4 {
                let incomplete = sides.enumerated().filter { $0.offset != missingSide }.flatMap { $0.element }
                let incompletePoints = ColumnMeshSection.sample(triangles: incomplete, sectionY: 4)
                #expect(throws: ColumnGeometry.FitError.self) {
                    try ColumnGeometry.fitRectangle(points: incompletePoints, near: source.center,
                                                     radius: 0.9, sectionY: 4, number: 2)
                }
            }
        }
    }
}
