import UIKit
import RoomPlan
import simd

/// A horizontal projection of RoomPlan surfaces. All geometry remains in meters.
struct FloorPlanDocument {
    enum Kind: String, CaseIterable {
        case wall, door, window, opening

        var title: String {
            switch self {
            case .wall: return "牆"
            case .door: return "門"
            case .window: return "窗"
            case .opening: return "開口"
            }
        }
        var prefix: String {
            switch self {
            case .wall: return "W"
            case .door: return "D"
            case .window: return "F"
            case .opening: return "O"
            }
        }
        var color: UIColor {
            switch self {
            case .wall: return UIColor(red: 0.16, green: 0.20, blue: 0.26, alpha: 1)
            case .door: return UIColor(red: 0.72, green: 0.32, blue: 0.06, alpha: 1)
            case .window: return UIColor(red: 0.02, green: 0.39, blue: 0.76, alpha: 1)
            case .opening: return UIColor(red: 0.02, green: 0.48, blue: 0.43, alpha: 1)
            }
        }
    }

    struct Element: Identifiable {
        let id: UUID
        let kind: Kind
        let label: String
        let length: Float
        let height: Float
        let transform: simd_float4x4
        let parentIdentifier: UUID?
        let polygonCorners: [SIMD3<Float>]
        let start: CGPoint
        let end: CGPoint

        init?(id: UUID, kind: Kind, index: Int, length: Float, height: Float, transform: simd_float4x4,
              parentIdentifier: UUID? = nil, polygonCorners: [SIMD3<Float>] = []) {
            guard length.isFinite, height.isFinite, length > 0.02, height > 0 else { return nil }
            // Transform both endpoints, rather than deriving an Euler angle. This also
            // handles rotated and non-axis-aligned walls without changing their length.
            let a = transform * SIMD4<Float>(-length / 2, 0, 0, 1)
            let b = transform * SIMD4<Float>(length / 2, 0, 0, 1)
            guard [a.x, a.y, a.z, b.x, b.y, b.z].allSatisfy({ $0.isFinite }) else { return nil }
            let start = CGPoint(x: CGFloat(a.x), y: CGFloat(a.z))
            let end = CGPoint(x: CGFloat(b.x), y: CGFloat(b.z))
            guard hypot(end.x - start.x, end.y - start.y) > 0.02 else { return nil }
            self.id = id
            self.kind = kind
            self.label = "\(kind.title) \(kind.prefix)\(index)"
            self.length = length
            self.height = height
            self.transform = transform
            self.parentIdentifier = parentIdentifier
            self.polygonCorners = polygonCorners
            self.start = start
            self.end = end
        }

        var dimensionsText: String {
            String(format: "寬／長 %.2f m · 高 %.2f m", length, height)
        }
    }

    let elements: [Element]
    let hasCurvedSurfaces: Bool
    var columns: [RoomColumn] = []
    /// Editor-only viewport expansion for observed mesh outside RoomPlan walls.
    var additionalBounds: CGRect?

    init(elements: [Element], columns: [RoomColumn] = []) {
        self.elements = elements
        self.columns = columns
        hasCurvedSurfaces = false
    }

    init(room: CapturedRoom) {
        let groups: [(Kind, [CapturedRoom.Surface])] = [
            (.wall, room.walls), (.door, room.doors),
            (.window, room.windows), (.opening, room.openings)
        ]
        hasCurvedSurfaces = groups.flatMap { $0.1 }.contains { $0.curve != nil }
        elements = groups.flatMap { kind, surfaces in
            surfaces.sorted { $0.identifier.uuidString < $1.identifier.uuidString }
                .enumerated().compactMap { index, surface in
                    Element(id: surface.identifier, kind: kind, index: index + 1,
                            length: surface.dimensions.x, height: surface.dimensions.y,
                            transform: surface.transform, parentIdentifier: surface.parentIdentifier,
                            polygonCorners: surface.polygonCorners)
                }
        }
    }

    var bounds: CGRect {
        let points = elements.flatMap { [$0.start, $0.end] } + columns.flatMap { $0.corners.map(\.cgPoint) }
        guard let first = points.first else { return CGRect(x: -1, y: -1, width: 2, height: 2) }
        var minX = first.x, maxX = first.x
        var minY = first.y, maxY = first.y
        for point in points {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        // A single straight wall still needs a usable, non-zero viewport.
        let result = CGRect(x: minX - 0.25, y: minY - 0.25,
                            width: maxX - minX + 0.5, height: maxY - minY + 0.5)
        return additionalBounds.map { result.union($0.insetBy(dx: -0.25, dy: -0.25)) } ?? result
    }

    var summary: String {
        let surfaces = Kind.allCases.map { kind in
            "\(kind.title) \(elements.filter { $0.kind == kind }.count)"
        }.joined(separator: " · ")
        return columns.isEmpty ? surfaces : surfaces + " · 柱 \(columns.count)"
    }

    /// A world-space slice one meter above the lowest observed wall point.
    /// The wall boundary, including nonuniform outlines, is not a calibrated floor.
    var suggestedColumnSectionY: Double {
        let elevations = elements.filter { $0.kind == .wall }.flatMap { wall -> [Double] in
            let corners = wall.polygonCorners.count >= 3 ? wall.polygonCorners : [
                SIMD3(-wall.length / 2, -wall.height / 2, 0), SIMD3(wall.length / 2, -wall.height / 2, 0),
                SIMD3(wall.length / 2, wall.height / 2, 0), SIMD3(-wall.length / 2, wall.height / 2, 0)
            ]
            return corners.map { Double((wall.transform * SIMD4($0.x, $0.y, $0.z, 1)).y) }.filter(\.isFinite)
        }
        return (elevations.min() ?? 0) + 1
    }

    var drawingNote: String {
        hasCurvedSurfaces
            ? "曲面在此平面圖以直線近似，請核對；原始 3D 資料保留於 USDZ／JSON。"
            : "尺寸為掃描估計值；門的開啟方向與牆厚未標示。"
    }

    #if DEBUG
    /// Deterministic geometry for UI/export tests; never used as a captured room.
    static var preview: FloorPlanDocument {
        func element(_ kind: Kind, _ index: Int, x: Float, z: Float, length: Float, angle: Float = 0) -> Element {
            var transform = simd_float4x4(simd_quatf(angle: angle, axis: SIMD3<Float>(0, 1, 0)))
            transform.columns.3 = SIMD4<Float>(x, 1.35, z, 1)
            return Element(id: UUID(), kind: kind, index: index, length: length,
                           height: kind == .window ? 1.2 : 2.7, transform: transform)!
        }
        return FloorPlanDocument(elements: [
            element(.wall, 1, x: 0, z: -2, length: 5),
            element(.wall, 2, x: 0, z: 2, length: 5),
            element(.wall, 3, x: -2.5, z: 0, length: 4, angle: .pi / 2),
            element(.wall, 4, x: 2.5, z: 0, length: 4, angle: .pi / 2),
            element(.door, 1, x: -1, z: 2, length: 0.9),
            element(.window, 1, x: 0.5, z: -2, length: 1.5),
            element(.opening, 1, x: 2.5, z: 0, length: 1.0, angle: .pi / 2)
        ])
    }
    #endif
}
