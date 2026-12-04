import Foundation
import simd

struct InclinationOcclusion {
    let inverse: simd_double4x4
    let halfSize: SIMD3<Double>
    init?(transform: simd_float4x4, dimensions: SIMD3<Float>) {
        let matrix = simd_double4x4((0..<4).map { SIMD4<Double>(transform[$0]) })
        let size = SIMD3<Double>(dimensions)
        guard size.x > 0 && size.y > 0 && size.z > 0,
              size.x.isFinite && size.y.isFinite && size.z.isFinite,
              (0..<4).allSatisfy({ i in (0..<4).allSatisfy { matrix[i][$0].isFinite } }),
              abs(simd_determinant(matrix)) > 1e-8 else { return nil }
        inverse = simd_inverse(matrix); halfSize = size / 2 + SIMD3(repeating: 0.03)
    }
    func contains(_ point: SIMD3<Double>) -> Bool {
        let local = inverse * SIMD4(point.x, point.y, point.z, 1)
        return abs(local.x) <= halfSize.x && abs(local.y) <= halfSize.y && abs(local.z) <= halfSize.z
    }
}

enum WallInclinationAnalyzer {
    private typealias V = SIMD3<Double>
    private struct Face { let a: V, b: V, c: V, center: V, normal: V }
    private struct Cell: Hashable { let x: Int, y: Int, z: Int }
    private struct Fit { let plane: InclinationPlane; let points: [V] }

    static func analyze(document: FloorPlanDocument, triangles: [[SIMD3<Float>]],
                        gravityAligned: Bool = true, trackingWasNormal: Bool = true,
                        planeDetectionWasEnabled: Bool = false, samplingWasLimited: Bool = false,
                        isSynthetic: Bool = false, occlusions: [InclinationOcclusion] = []) -> WallInclinationReport {
        let walls = Array(document.elements.filter { $0.kind == .wall }.prefix(512))
        var report = WallInclinationReport(gravityAligned: gravityAligned, trackingWasNormal: trackingWasNormal,
            planeDetectionWasEnabled: planeDetectionWasEnabled, samplingWasLimited: samplingWasLimited || triangles.count > 80_000,
            isSynthetic: isSynthetic, floor: nil, walls: [])
        let masks = Array(occlusions.prefix(512))
        report.excludedObjectCount = masks.count
        func unavailable(_ wall: FloorPlanDocument.Element, _ reason: String) -> WallInclinationMeasurement {
            WallInclinationMeasurement(id: wall.id, label: wall.label, status: .insufficient, reason: reason)
        }
        guard gravityAligned && trackingWasNormal else {
            let reason = gravityAligned ? "追蹤不穩定，請重新掃描。" : "未取得重力對齊基準。"
            report.walls = walls.map { unavailable($0, reason) }; return report
        }
        let count = min(80_000, triangles.count)
        var faces: [Face] = []; faces.reserveCapacity(count)
        if count > 0 {
            for i in 0..<count {
                let triangle = triangles[i * triangles.count / count]
                guard triangle.count == 3 else { continue }
                let a = V(triangle[0]), b = V(triangle[1]), c = V(triangle[2])
                guard [a, b, c].allSatisfy({ p in p.x.isFinite && p.y.isFinite && p.z.isFinite
                    && max(abs(p.x), abs(p.y), abs(p.z)) < 100 }),
                      max(simd_distance(a, b), simd_distance(a, c), simd_distance(b, c)) <= 3.0 else { continue }
                let cross = simd_cross(b - a, c - a), length = simd_length(cross)
                guard length > 1e-8 else { continue }
                guard !masks.contains(where: { $0.contains(a) || $0.contains(b) || $0.contains(c) }) else { continue }
                faces.append(Face(a: a, b: b, c: c, center: (a + b + c) / 3, normal: cross / length))
            }
        }
        guard !faces.isEmpty else {
            report.walls = walls.map { unavailable($0, "沒有可用的 3D Mesh；舊切片或 RoomPlan 模型無法還原實際傾角。") }
            return report
        }
        let base = document.suggestedColumnSectionY - 1
        let bounds = document.bounds.insetBy(dx: -0.2, dy: -0.2)
        let floorFaces = faces.filter { face in
            abs(face.normal.y) > 0.9 && face.center.y >= base - 0.35 && face.center.y <= base + 0.45
                && bounds.contains(CGPoint(x: face.center.x, y: face.center.z))
                && insideRoom(face.center, walls: walls)
        }
        if let floor = fit(points(from: floorFaces), expected: V(0, 1, 0)) {
            let x = floor.points.map(\.x), z = floor.points.map(\.z)
            if x.max()! - x.min()! >= 0.6 && z.max()! - z.min()! >= 0.6 { report.floor = floor.plane }
        }
        let openings = RoomPlanWallGeometry.hostedOpenings(in: document)
        for wall in walls {
            let matrix = RoomPlanWallGeometry.matrix(wall)
            let inverse = simd_inverse(matrix)
            let horizontal = V(Double(wall.end.x - wall.start.x), 0, Double(wall.end.y - wall.start.y))
            guard simd_length(horizontal) > 0.05 else {
                report.walls.append(unavailable(wall, "牆面方向無效。")); continue
            }
            let tangent = simd_normalize(horizontal), expected = V(-tangent.z, 0, tangent.x)
            let center = V(Double(wall.transform.columns.3.x), Double(wall.transform.columns.3.y), Double(wall.transform.columns.3.z))
            let bottom = center.y - Double(wall.height) / 2, top = center.y + Double(wall.height) / 2
            let holes = openings[wall.id] ?? []
            let relevant = faces.filter { face in
                let relative = face.center - center
                guard abs(face.normal.y) < 0.55, abs(simd_dot(face.normal, expected)) > 0.8,
                      abs(simd_dot(relative, tangent)) <= Double(wall.length) / 2 + 0.03,
                      abs(simd_dot(relative, expected)) <= 0.3,
                      face.center.y >= bottom + 0.12, face.center.y <= top - 0.12 else { return false }
                let local = inverse * SIMD4(face.center.x, face.center.y, face.center.z, 1)
                return !holes.contains { $0.clippedBounds.insetBy(dx: -0.05, dy: -0.05).contains(CGPoint(x: local.x, y: local.y)) }
            }
            guard let fitted = fit(points(from: relevant), expected: expected) else {
                report.walls.append(unavailable(wall, "可用牆面不足、離群面太多或平面誤差過大；請避開遮擋並補掃。")); continue
            }
            let ys = fitted.points.map(\.y), along = fitted.points.map { simd_dot($0 - center, tangent) }
            let height = ys.max()! - ys.min()!, width = along.max()! - along.min()!
            guard height >= max(1.0, Double(wall.height) * 0.55), width >= 0.3 else {
                report.walls.append(unavailable(wall, "取樣跨度不足；需要至少 1 m 高及 0.3 m 寬，並涵蓋牆面主要高度。")); continue
            }
            report.walls.append(WallInclinationMeasurement(id: wall.id, label: wall.label, status: .estimated,
                reason: "重建表面估計；工程公差需另以校準工具核對。", plane: fitted.plane,
                heightSpanMeters: height, widthSpanMeters: width))
        }
        return report
    }

    /// Unique observed vertices, not interpolated synthetic samples. Uniform
    /// face selection prevents a large dense region consuming all the budget.
    private static func points(from faces: [Face]) -> [V] {
        let count = min(1_200, faces.count)
        guard count > 0 else { return [] }
        var seen = Set<Cell>(), result: [V] = []
        for i in 0..<count {
            let face = faces[i * faces.count / count]
            for p in [face.a, face.b, face.c] {
                let key = Cell(x: Int((p.x * 100).rounded()), y: Int((p.y * 100).rounded()), z: Int((p.z * 100).rounded()))
                if seen.insert(key).inserted { result.append(p) }
            }
        }
        return result
    }

    /// Deterministic RANSAC, followed by total least squares (smallest
    /// covariance eigenvector). No vertical constraint is applied to the fit.
    private static func fit(_ points: [V], expected: V) -> Fit? {
        guard points.count >= 24 else { return nil }
        var state: UInt64 = 0x75289516
        func random() -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int(state % UInt64(points.count))
        }
        var best: [Int] = []
        for _ in 0..<96 {
            let a = points[random()], b = points[random()], c = points[random()]
            let raw = simd_cross(b - a, c - a), length = simd_length(raw)
            guard length > 0.005 else { continue }
            let normal = raw / length
            guard abs(simd_dot(normal, expected)) > 0.8 else { continue }
            let inliers = points.indices.filter { abs(simd_dot(points[$0] - a, normal)) < 0.025 }
            if inliers.count > best.count { best = inliers }
        }
        guard best.count >= 24 && Double(best.count) / Double(points.count) >= 0.65 else { return nil }
        var selected = best.map { points[$0] }
        guard var estimate = leastSquares(selected) else { return nil }
        for _ in 0..<2 {
            selected = points.filter { abs(simd_dot($0 - estimate.center, estimate.normal)) < 0.025 }
            guard selected.count >= 24 && Double(selected.count) / Double(points.count) >= 0.65,
                  let refined = leastSquares(selected) else { return nil }
            estimate = refined
        }
        var normal = estimate.normal
        if simd_dot(normal, expected) < 0 { normal = -normal }
        guard abs(simd_dot(normal, expected)) > 0.8 else { return nil }
        let rmse = sqrt(selected.reduce(0) { $0 + pow(simd_dot($1 - estimate.center, normal), 2) } / Double(selected.count))
        guard rmse <= 0.015 else { return nil }
        let plane = InclinationPlane(normal: InclinationVector(normal), center: InclinationVector(estimate.center),
            sampleCount: points.count, inlierCount: selected.count, rmseMeters: rmse)
        return Fit(plane: plane, points: selected)
    }

    private static func leastSquares(_ points: [V]) -> (normal: V, center: V)? {
        let center = points.reduce(V.zero, +) / Double(points.count)
        var matrix = [[Double]](repeating: [Double](repeating: 0, count: 3), count: 3)
        for point in points {
            let d = point - center
            for i in 0..<3 { for j in 0..<3 { matrix[i][j] += d[i] * d[j] / Double(points.count) } }
        }
        var axes = [[1.0, 0, 0], [0, 1.0, 0], [0, 0, 1.0]]
        for _ in 0..<24 {
            var p = 0, q = 1
            for i in 0..<3 { for j in (i + 1)..<3 where abs(matrix[i][j]) > abs(matrix[p][q]) { p = i; q = j } }
            if abs(matrix[p][q]) < 1e-12 { break }
            let angle = 0.5 * atan2(2 * matrix[p][q], matrix[q][q] - matrix[p][p])
            let c = cos(angle), s = sin(angle)
            let app = matrix[p][p], aqq = matrix[q][q], apq = matrix[p][q]
            for k in 0..<3 where k != p && k != q {
                let akp = matrix[k][p], akq = matrix[k][q]
                matrix[k][p] = c * akp - s * akq; matrix[p][k] = matrix[k][p]
                matrix[k][q] = s * akp + c * akq; matrix[q][k] = matrix[k][q]
            }
            matrix[p][p] = c * c * app - 2 * s * c * apq + s * s * aqq
            matrix[q][q] = s * s * app + 2 * s * c * apq + c * c * aqq
            matrix[p][q] = 0; matrix[q][p] = 0
            for k in 0..<3 {
                let a = axes[k][p], b = axes[k][q]
                axes[k][p] = c * a - s * b; axes[k][q] = s * a + c * b
            }
        }
        let order = (0..<3).sorted { matrix[$0][$0] < matrix[$1][$1] }
        // Reject line-like point sets whose fitted normal is underdetermined.
        guard matrix[order[1]][order[1]] > max(0.000_1, matrix[order[2]][order[2]] * 0.000_1) else { return nil }
        let i = order[0]
        return (simd_normalize(V(axes[0][i], axes[1][i], axes[2][i])), center)
    }
    private static func insideRoom(_ point: V, walls: [FloorPlanDocument.Element]) -> Bool {
        var inside = false
        for wall in walls {
            let a = wall.start, b = wall.end
            if (a.y > point.z) != (b.y > point.z) {
                let x = (b.x - a.x) * (point.z - a.y) / (b.y - a.y) + a.x
                if point.x < x { inside.toggle() }
            }
        }
        return inside
    }
}
