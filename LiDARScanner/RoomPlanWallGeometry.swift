import Foundation
import simd

/// Shared wall matching for the CAD export and on-screen wall elevations.
enum RoomPlanWallGeometry {
    struct Opening {
        let element: FloorPlanDocument.Element
        let corners: [SIMD2<Double>]
        let clippedBounds: CGRect
    }

    static func matrix(_ element: FloorPlanDocument.Element) -> simd_double4x4 {
        simd_double4x4((0..<4).map { SIMD4<Double>(element.transform[$0]) })
    }

    static func rectangle(_ element: FloorPlanDocument.Element) -> [SIMD2<Double>] {
        let x = Double(element.length) / 2, y = Double(element.height) / 2
        return [SIMD2(-x, -y), SIMD2(x, -y), SIMD2(x, y), SIMD2(-x, y)]
    }

    static func hostedOpenings(in document: FloorPlanDocument) -> [UUID: [Opening]] {
        let walls = document.elements.filter { $0.kind == .wall && isValid($0) }
        var result: [UUID: [Opening]] = [:]
        for child in document.elements where child.kind != .wall && isValid(child) {
            let candidates = walls.compactMap { wall -> (UUID, Opening, Double)? in
                if let parent = child.parentIdentifier, parent != wall.id { return nil }
                let relative = simd_inverse(matrix(wall)) * matrix(child)
                guard abs(relative.columns.2.z) > 0.98 else { return nil }
                let corners = rectangle(child).map { relative * SIMD4<Double>($0.x, $0.y, 0, 1) }
                let distance = corners.map { abs($0.z) }.max() ?? .infinity
                guard distance < 0.15 else { return nil }
                let minX = max(-Double(wall.length) / 2, corners.map(\.x).min()!)
                let maxX = min(Double(wall.length) / 2, corners.map(\.x).max()!)
                let minY = max(-Double(wall.height) / 2, corners.map(\.y).min()!)
                let maxY = min(Double(wall.height) / 2, corners.map(\.y).max()!)
                guard maxX - minX > 1e-5, maxY - minY > 1e-5 else { return nil }
                let opening = Opening(element: child, corners: corners.map { SIMD2<Double>($0.x, $0.y) },
                                      clippedBounds: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
                return (wall.id, opening, distance)
            }
            if let host = candidates.min(by: { $0.2 < $1.2 }) { result[host.0, default: []].append(host.1) }
        }
        return result
    }

    static func isValid(_ element: FloorPlanDocument.Element) -> Bool {
        let transform = matrix(element)
        return (0..<4).allSatisfy { column in (0..<4).allSatisfy { transform[column][$0].isFinite } }
            && abs(simd_determinant(transform)) > 1e-8
    }
}
