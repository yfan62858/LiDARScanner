import Foundation
import simd

struct WallElevationDocument {
    struct Opening: Identifiable {
        let element: FloorPlanDocument.Element
        let outline: [CGPoint]
        let bounds: CGRect
        var heightReference = "相對牆底"
        var id: UUID { element.id }
        var bottomHeight: CGFloat { bounds.minY }
        var topHeight: CGFloat { bounds.maxY }
        var details: String {
            "\(element.label)\n\(element.dimensionsText)\n"
                + String(format: "底高 %.2f m · 頂高 %.2f m（%@）", bottomHeight, topHeight, heightReference)
        }
    }
    struct Wall: Identifiable {
        let element: FloorPlanDocument.Element
        let outline: [CGPoint]
        let localOrigin: SIMD2<Double>
        let width: CGFloat, height: CGFloat
        let openings: [Opening]
        var id: UUID { element.id }
        var details: String {
            "\(element.label) 立面\n" + String(format: "牆長 %.2f m · 最大牆高 %.2f m · 門窗／開口 %d", width, height, openings.count)
        }
    }
    /// Fixed to the plan axes, independent of capture order or surface identifiers.
    enum Direction: Int, CaseIterable {
        case front, back, left, right
        var title: String { ["前", "後", "左", "右"][rawValue] }
        var planSide: String { ["上方", "下方", "左側", "右側"][rawValue] }
        var vector: SIMD2<Double> {
            switch self {
            case .front: return SIMD2(0, -1)
            case .back: return SIMD2(0, 1)
            case .left: return SIMD2(-1, 0)
            case .right: return SIMD2(1, 0)
            }
        }
        // Looking toward each side from inside: the back and left views reverse
        // the corresponding plan axis, rather than mirroring every wall locally.
        var horizontal: SIMD2<Double> { SIMD2(-vector.y, vector.x) }
    }
    struct ProjectedWall: Identifiable {
        let element: FloorPlanDocument.Element
        let outline: [CGPoint]
        let openings: [Opening]
        var id: UUID { element.id }
    }
    struct Elevation {
        let direction: Direction
        let walls: [ProjectedWall] // Farther walls first, nearer walls last.
        let width: CGFloat, height: CGFloat
        var openings: [Opening] { walls.flatMap(\.openings) }
        var details: String {
            guard !walls.isEmpty else { return "\(direction.title)立面（平面圖\(direction.planSide)）\n此方向尚無可繪製的牆面。" }
            return "\(direction.title)立面（平面圖\(direction.planSide)）\n"
                + String(format: "投影寬 %.2f m · 高度範圍 %.2f m · 牆 %d · 門窗／開口 %d", width, height, walls.count, openings.count)
        }
        func contains(_ id: UUID) -> Bool { walls.contains { $0.id == id || $0.openings.contains { $0.id == id } } }
    }
    let walls: [Wall]
    let elevations: [Elevation]
    let unmatchedOpenings: Int
    let hasCurvedSurfaces: Bool

    init(document: FloorPlanDocument) {
        let hosted = RoomPlanWallGeometry.hostedOpenings(in: document)
        walls = document.elements.filter { $0.kind == .wall && RoomPlanWallGeometry.isValid($0) }.compactMap { wall in
            let outline = wall.polygonCorners.count >= 3
                ? wall.polygonCorners.map { SIMD2<Double>(Double($0.x), Double($0.y)) } : RoomPlanWallGeometry.rectangle(wall)
            guard outline.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
                  let minX = outline.map(\.x).min(), let maxX = outline.map(\.x).max(),
                  let minY = outline.map(\.y).min(), let maxY = outline.map(\.y).max(),
                  maxX - minX > 0.02, maxY - minY > 0.02 else { return nil }
            func project(_ point: SIMD2<Double>) -> CGPoint { CGPoint(x: point.x - minX, y: point.y - minY) }
            let openings = (hosted[wall.id] ?? []).map { source in
                let points = source.corners.map(project)
                let x = points.map(\.x).min()!, y = points.map(\.y).min()!
                return Opening(element: source.element, outline: points,
                               bounds: CGRect(x: x, y: y, width: points.map(\.x).max()! - x, height: points.map(\.y).max()! - y))
            }
            return Wall(element: wall, outline: outline.map(project), localOrigin: SIMD2(minX, minY),
                        width: maxX - minX, height: maxY - minY, openings: openings)
        }
        elevations = Self.project(walls: walls)
        unmatchedOpenings = document.elements.filter { $0.kind != .wall }.count - walls.reduce(0) { $0 + $1.openings.count }
        hasCurvedSurfaces = document.hasCurvedSurfaces
    }

    func wall(containing elementID: UUID) -> Wall? {
        walls.first { $0.id == elementID || $0.openings.contains { $0.id == elementID } }
    }

    private static func project(walls: [Wall]) -> [Elevation] {
        func world(_ point: CGPoint, wall: Wall) -> SIMD3<Double> {
            let p = RoomPlanWallGeometry.matrix(wall.element)
                * SIMD4<Double>(Double(point.x) + wall.localOrigin.x, Double(point.y) + wall.localOrigin.y, 0, 1)
            return SIMD3(p.x, p.y, p.z)
        }
        let points = walls.flatMap { wall in wall.outline.map { world($0, wall: wall) } }
        let baseline = points.map(\.y).min() ?? 0
        let height = max(0.02, (points.map(\.y).max() ?? 0) - baseline)
        let center = SIMD2<Double>(((points.map(\.x).min() ?? 0) + (points.map(\.x).max() ?? 0)) / 2,
                                   ((points.map(\.z).min() ?? 0) + (points.map(\.z).max() ?? 0)) / 2)

        // Test either side of the wall against the captured contour. This handles
        // concave rooms without depending on RoomPlan's arbitrary normal sign.
        func inside(_ point: SIMD2<Double>) -> Bool {
            var result = false
            for wall in walls {
                let a = SIMD2<Double>(Double(wall.element.start.x), Double(wall.element.start.y))
                let b = SIMD2<Double>(Double(wall.element.end.x), Double(wall.element.end.y))
                if (a.y > point.y) != (b.y > point.y),
                   point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x { result.toggle() }
            }
            return result
        }
        func normals(_ wall: Wall) -> [SIMD2<Double>] {
            let a = SIMD2<Double>(Double(wall.element.start.x), Double(wall.element.start.y))
            let b = SIMD2<Double>(Double(wall.element.end.x), Double(wall.element.end.y))
            let tangent = simd_normalize(b - a), n = SIMD2(-tangent.y, tangent.x), midpoint = (a + b) / 2
            let plusInside = inside(midpoint + n * 0.03), minusInside = inside(midpoint - n * 0.03)
            if plusInside != minusInside { return [plusInside ? -n : n] }
            // Open contours use the room center as fallback. A partition or a wall
            // through the center can legitimately appear in both opposite views.
            if plusInside && minusInside { return [n, -n] }
            let distance = simd_dot(n, midpoint - center)
            return abs(distance) < 0.03 ? [n, -n] : [distance > 0 ? n : -n]
        }
        let facing = walls.map(normals)
        return Direction.allCases.map { direction in
            let horizontal = direction.horizontal
            let offsets = points.map { simd_dot(SIMD2($0.x, $0.z), horizontal) }
            let minimum = offsets.min() ?? 0
            let width = max(0.02, (offsets.max() ?? 0) - minimum)
            func project(_ point: CGPoint, wall: Wall) -> CGPoint {
                let p = world(point, wall: wall)
                return CGPoint(x: simd_dot(SIMD2(p.x, p.z), horizontal) - minimum, y: p.y - baseline)
            }
            let candidates = walls.enumerated().compactMap { index, wall -> (ProjectedWall, Double)? in
                // Oblique walls contribute to both adjacent elevations; edge-on
                // walls have no area and are omitted from that projection.
                guard facing[index].contains(where: { simd_dot($0, direction.vector) > 1e-4 }) else { return nil }
                let outline = wall.outline.map { project($0, wall: wall) }
                guard (outline.map(\.x).max()! - outline.map(\.x).min()!) > 0.001 else { return nil }
                let children = wall.openings.map { opening in
                    let outline = opening.outline.map { project($0, wall: wall) }
                    let x = outline.map(\.x).min()!, y = outline.map(\.y).min()!
                    return Opening(element: opening.element, outline: outline,
                                   bounds: CGRect(x: x, y: y, width: outline.map(\.x).max()! - x, height: outline.map(\.y).max()! - y),
                                   heightReference: "相對全室最低牆底")
                }
                let midpoint = SIMD2<Double>(Double(wall.element.start.x + wall.element.end.x) / 2,
                                              Double(wall.element.start.y + wall.element.end.y) / 2)
                let depth = simd_dot(midpoint, direction.vector)
                return (ProjectedWall(element: wall.element, outline: outline, openings: children), depth)
            }
            // Looking outward from the room: near surfaces cover farther ones.
            // Tie-break with the stable element ID.
            let ordered = candidates.sorted { a, b in
                abs(a.1 - b.1) > 1e-6 ? a.1 > b.1 : a.0.id.uuidString < b.0.id.uuidString
            }.map { $0.0 }
            return Elevation(direction: direction, walls: ordered, width: width, height: height)
        }
    }
}
