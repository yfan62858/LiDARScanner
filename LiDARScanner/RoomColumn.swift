import Foundation
import CoreGraphics
import simd

/// A point in the original AR session's horizontal XZ plane, in meters.
struct ColumnPlanPoint: Codable, Equatable {
    var x: Double
    var z: Double

    var cgPoint: CGPoint { CGPoint(x: x, y: z) }
    var vector: SIMD2<Double> { SIMD2(x, z) }
    var isFinite: Bool { x.isFinite && z.isFinite }

    init(x: Double, z: Double) { self.x = x; self.z = z }
    init(_ vector: SIMD2<Double>) { self.init(x: vector.x, z: vector.y) }
}

/// A measured or manually entered rectangular column section. `sectionY` is the
/// section's AR-world elevation, never an inferred column base or floor level.
struct RoomColumn: Codable, Equatable, Identifiable {
    enum Source: String, Codable {
        case manual, mesh, roomPlan
        var title: String {
            switch self {
            case .manual: return "手動輸入"
            case .mesh: return "Mesh 斷面擬合"
            case .roomPlan: return "RoomPlan 自動辨識"
            }
        }
    }
    struct Detection: Codable, Equatable {
        enum Kind: String, Codable {
            case wallAttached, corner, isolated
            var title: String {
                switch self {
                case .wallAttached: return "靠牆柱"
                case .corner: return "角柱"
                case .isolated: return "獨立柱"
                }
            }
        }
        var kind: Kind
        var key: String
        /// Ordered, observed surface chain. No closing edge is implied.
        var visibleOutline: [ColumnPlanPoint]
        var supportingWallIDs: [UUID]
        var isPartial: Bool
        var hasUpperSectionSupport: Bool?
    }

    var id: UUID
    var number: Int
    var center: ColumnPlanPoint
    var width: Double
    var depth: Double
    /// XZ angle in radians: width axis = (cos(yaw), sin(yaw)).
    var yaw: Double
    var sectionY: Double
    /// Optional user-supplied height; a horizontal section cannot establish it.
    var height: Double?
    var source: Source
    var isConfirmed: Bool
    var detection: Detection?

    init(id: UUID = UUID(), number: Int, center: ColumnPlanPoint, width: Double, depth: Double,
         yaw: Double = 0, sectionY: Double = 0, height: Double? = nil,
         source: Source = .manual, isConfirmed: Bool = false) {
        self.id = id; self.number = number; self.center = center
        self.width = width; self.depth = depth; self.yaw = yaw
        self.sectionY = sectionY; self.height = height
        self.source = source; self.isConfirmed = isConfirmed
    }

    var label: String { "C\(number)" }
    var isPartial: Bool { detection?.isPartial == true }
    var geometryTitle: String { isPartial ? "外露範圍" : "斷面" }
    var centerTitle: String { isPartial ? "外露框參考中心" : "柱心" }
    var kindTitle: String { detection?.kind.title ?? "方柱" }
    var visibleOutline: [ColumnPlanPoint] {
        if let detection, detection.isPartial { return detection.visibleOutline }
        return corners + [corners[0]]
    }
    var isValid: Bool {
        number > 0 && number <= 999_999 && center.isFinite
            && abs(center.x) <= 1_000_000 && abs(center.z) <= 1_000_000
            && width.isFinite && depth.isFinite
            && width > 0 && depth > 0 && width <= 100 && depth <= 100
            && yaw.isFinite && sectionY.isFinite && abs(sectionY) <= 1_000_000
            && (height.map { $0.isFinite && $0 > 0 && $0 <= 1_000 } ?? true)
            && validDetection
    }
    private var validDetection: Bool {
        guard let detection else { return true }
        return !detection.key.isEmpty && detection.key.count <= 2_048
            && detection.visibleOutline.count >= 2 && detection.visibleOutline.count <= 16
            && detection.visibleOutline.allSatisfy { $0.isFinite && abs($0.x) <= 1_000_000 && abs($0.z) <= 1_000_000 }
            && detection.supportingWallIDs.count <= 32
            && Set(detection.supportingWallIDs).count == detection.supportingWallIDs.count
    }
    var corners: [ColumnPlanPoint] {
        let u = SIMD2<Double>(cos(yaw), sin(yaw)), v = SIMD2<Double>(-sin(yaw), cos(yaw))
        return [SIMD2(-width / 2, -depth / 2), SIMD2(width / 2, -depth / 2),
                SIMD2(width / 2, depth / 2), SIMD2(-width / 2, depth / 2)].map {
            ColumnPlanPoint(center.vector + u * $0.x + v * $0.y)
        }
    }
}

/// Versioned companion data to `room.json`. Geometry remains in the same AR
/// coordinates as CapturedRoom, independent of drawing scale and CAD units.
struct ColumnScanPayload: Codable {
    static let filename = "columns.json"
    static let maximumColumns = 256
    static let maximumSectionPoints = 50_000
    private static let maximumEncodedSize = 16 * 1024 * 1024

    var version: Int = 2
    var sectionY: Double
    var sectionPoints: [ColumnPlanPoint]
    var columns: [RoomColumn]
    var samplingNote: String?
    var automaticDetectionVersion: Int?
    var automaticDetectionMessage: String?
    var suppressedDetectionKeys: [String]?
    var upperSectionY: Double?
    var upperSectionPoints: [ColumnPlanPoint]?

    init(sectionY: Double = 0, sectionPoints: [ColumnPlanPoint] = [], columns: [RoomColumn] = []) {
        self.sectionY = sectionY; self.sectionPoints = sectionPoints; self.columns = columns
    }

    enum PayloadError: LocalizedError {
        case invalidData
        var errorDescription: String? { "柱位資料格式、版本或數值無效，無法讀取或儲存。" }
    }

    private func validate() throws {
        guard (version == 1 || version == 2), sectionY.isFinite, abs(sectionY) <= 1_000_000,
              (samplingNote?.count ?? 0) <= 1_000,
              (automaticDetectionMessage?.count ?? 0) <= 2_000,
              (suppressedDetectionKeys?.count ?? 0) <= Self.maximumColumns,
              (suppressedDetectionKeys ?? []).allSatisfy({ !$0.isEmpty && $0.count <= 2_048 }),
              (upperSectionPoints?.count ?? 0) <= Self.maximumSectionPoints,
              (upperSectionPoints ?? []).allSatisfy({ $0.isFinite && abs($0.x) <= 1_000_000 && abs($0.z) <= 1_000_000 }),
              (upperSectionY.map { $0.isFinite && abs($0) <= 1_000_000 } ?? (upperSectionPoints == nil)),
              version >= 2 || columns.allSatisfy({ $0.detection == nil && $0.source != .roomPlan }),
              sectionPoints.count <= Self.maximumSectionPoints,
              columns.count <= Self.maximumColumns,
              sectionPoints.allSatisfy({ $0.isFinite && abs($0.x) <= 1_000_000 && abs($0.z) <= 1_000_000 }),
              columns.allSatisfy(\.isValid),
              Set(columns.map(\.id)).count == columns.count,
              Set(columns.map(\.number)).count == columns.count
        else { throw PayloadError.invalidData }
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumEncodedSize else { throw PayloadError.invalidData }
        let payload = try JSONDecoder().decode(Self.self, from: data)
        try payload.validate()
        return payload
    }

    func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumEncodedSize else { throw PayloadError.invalidData }
        return data
    }
}

enum ColumnGeometry {
    enum FitError: LocalizedError {
        case invalidInput, insufficientPoints, incompleteRectangle
        var errorDescription: String? {
            switch self {
            case .invalidInput: return "選取範圍或斷面高度無效，請重新選取。"
            case .insufficientPoints: return "此處的柱面資料不足，請繞柱補掃，或改用手動輸入。"
            case .incompleteRectangle:
                return "尚未找到四面都有足夠資料的方柱。請調整範圍、繞柱補掃，或手動輸入；不會推測未掃到的背面。"
            }
        }
    }

    private struct GridKey: Hashable { let x: Int64; let z: Int64 }
    private struct RectangleFit {
        let center: SIMD2<Double>
        let width: Double, depth: Double, angle: Double, score: Double
    }

    /// Fits only a closed, four-sided rectangular section near the user's pick.
    /// Deduplication prevents repeated mesh triangles from inflating evidence.
    /// Trimmed bounds tolerate isolated outliers; all four sides then need
    /// distributed support away from corners. Missing faces are never completed.
    static func fitRectangle(points: [ColumnPlanPoint], near: ColumnPlanPoint, radius: Double,
                             sectionY: Double, number: Int) throws -> RoomColumn {
        guard near.isFinite, radius.isFinite, radius >= 0.08, radius <= 10,
              sectionY.isFinite, number > 0,
              points.count <= ColumnScanPayload.maximumSectionPoints
        else { throw FitError.invalidInput }
        var cells: [GridKey: SIMD2<Double>] = [:]
        for point in points where point.isFinite {
            let p = point.vector - near.vector
            guard simd_length_squared(p) <= radius * radius else { continue }
            // Local coordinates keep the quantization safe even for large
            // imported world origins. A 5 mm grid is evidence deduplication,
            // not a claim that scan accuracy is 5 mm.
            let key = GridKey(x: Int64((p.x / 0.005).rounded()), z: Int64((p.y / 0.005).rounded()))
            if cells[key] == nil { cells[key] = p }
        }
        var local = cells.values.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        guard local.count >= 24 else { throw FitError.insufficientPoints }
        // Bound work on large selections while retaining spatially distributed
        // samples. Validation still demands four separately supported sides.
        if local.count > 2_400 {
            let original = local
            local = (0..<2_400).map { original[$0 * original.count / 2_400] }
        }
        var best: RectangleFit?
        func consider(_ angle: Double) {
            guard let fit = rectangleCandidate(local, angle: angle, radius: radius) else { return }
            if best == nil || fit.score > best!.score { best = fit }
        }
        for degree in 0..<90 { consider(Double(degree) * .pi / 180) }
        if let coarse = best {
            for step in -10...10 { consider(coarse.angle + Double(step) * .pi / 1_800) }
        }
        guard let best else { throw FitError.incompleteRectangle }
        let column = RoomColumn(number: number, center: ColumnPlanPoint(near.vector + best.center),
                                width: best.width, depth: best.depth, yaw: best.angle,
                                sectionY: sectionY, source: .mesh)
        guard column.isValid else { throw FitError.invalidInput }
        return column
    }

    private static func rectangleCandidate(_ points: [SIMD2<Double>], angle: Double, radius: Double) -> RectangleFit? {
        let u = SIMD2<Double>(cos(angle), sin(angle)), v = SIMD2<Double>(-sin(angle), cos(angle))
        let projected = points.map { SIMD2(simd_dot($0, u), simd_dot($0, v)) }
        let xs = projected.map(\.x).sorted(), ys = projected.map(\.y).sorted()
        let trim = max(1, points.count / 20)
        var lowX = xs[trim], highX = xs[xs.count - 1 - trim]
        var lowY = ys[trim], highY = ys[ys.count - 1 - trim]
        var width = highX - lowX, depth = highY - lowY
        guard min(width, depth) >= 0.08, max(width, depth) / min(width, depth) <= 8 else { return nil }
        let tolerance = max(0.006, min(0.025, min(width, depth) * 0.04))

        func median(_ values: [Double], fallback: Double) -> Double {
            guard !values.isEmpty else { return fallback }
            let sorted = values.sorted()
            return sorted[sorted.count / 2]
        }
        // Recenter bounds on the observed faces, rather than leaving trimmed
        // quantile offsets in the measured dimensions.
        lowX = median(projected.filter { abs($0.x - lowX) <= tolerance }.map(\.x), fallback: lowX)
        highX = median(projected.filter { abs($0.x - highX) <= tolerance }.map(\.x), fallback: highX)
        lowY = median(projected.filter { abs($0.y - lowY) <= tolerance }.map(\.y), fallback: lowY)
        highY = median(projected.filter { abs($0.y - highY) <= tolerance }.map(\.y), fallback: highY)
        width = highX - lowX; depth = highY - lowY
        guard min(width, depth) >= 0.08, max(width, depth) <= radius * 2,
              max(width, depth) / min(width, depth) <= 8,
              lowX <= tolerance, highX >= -tolerance, lowY <= tolerance, highY >= -tolerance
        else { return nil }

        var inliers = 0, residual = 0.0
        var sideSamples = [[Double]](repeating: [], count: 4)
        for p in projected {
            guard p.x >= lowX - tolerance, p.x <= highX + tolerance,
                  p.y >= lowY - tolerance, p.y <= highY + tolerance else { continue }
            let distances = [abs(p.x - lowX), abs(p.x - highX), abs(p.y - lowY), abs(p.y - highY)]
            let nearest = distances.min()!
            if nearest <= tolerance { inliers += 1; residual += nearest }
            let tx = (p.x - lowX) / width, ty = (p.y - lowY) / depth
            // Exclude corners so endpoints of observed faces cannot pretend to
            // be evidence for an absent adjacent face.
            if ty >= 0.12 && ty <= 0.88 {
                if distances[0] <= tolerance { sideSamples[0].append(ty) }
                if distances[1] <= tolerance { sideSamples[1].append(ty) }
            }
            if tx >= 0.12 && tx <= 0.88 {
                if distances[2] <= tolerance { sideSamples[2].append(tx) }
                if distances[3] <= tolerance { sideSamples[3].append(tx) }
            }
        }
        let support = Double(inliers) / Double(points.count)
        guard support >= 0.82 else { return nil }
        let minimumSideCount = max(4, points.count / 35)
        for samples in sideSamples {
            guard samples.count >= minimumSideCount,
                  (samples.max()! - samples.min()!) >= 0.45,
                  Set(samples.map { min(4, max(0, Int($0 * 5))) }).count >= 3 else { return nil }
        }
        let score = support - residual / Double(max(1, inliers)) / tolerance * 0.15
        return RectangleFit(center: u * ((lowX + highX) / 2) + v * ((lowY + highY) / 2),
                            width: width, depth: depth, angle: angle, score: score)
    }

    static func centerDistance(_ a: RoomColumn, _ b: RoomColumn) -> Double {
        simd_distance(a.center.vector, b.center.vector)
    }

    /// Minimum horizontal distance between two finite, rotated rectangles.
    /// Intersecting, touching, and nested sections all have zero clearance.
    static func clearance(_ a: RoomColumn, _ b: RoomColumn) -> Double {
        let ac = a.visibleOutline.map(\.vector), bc = b.visibleOutline.map(\.vector)
        if (!b.isPartial && ac.contains(where: { contains($0, in: b) }))
            || (!a.isPartial && bc.contains(where: { contains($0, in: a) })) { return 0 }
        var result = Double.infinity
        for i in 0..<(ac.count - 1) {
            for j in 0..<(bc.count - 1) {
                result = min(result, segmentDistance(ac[i], ac[i + 1], bc[j], bc[j + 1]))
            }
        }
        return result
    }

    /// Clearance to a finite RoomPlan wall segment, not its infinite line.
    static func wallClearance(_ column: RoomColumn, wallStart: ColumnPlanPoint, wallEnd: ColumnPlanPoint) -> Double {
        let a = wallStart.vector, b = wallEnd.vector, outline = column.visibleOutline.map(\.vector)
        if !column.isPartial && (contains(a, in: column) || contains(b, in: column)) { return 0 }
        return (0..<(outline.count - 1)).map { segmentDistance(a, b, outline[$0], outline[$0 + 1]) }.min()!
    }

    private static func contains(_ point: SIMD2<Double>, in column: RoomColumn) -> Bool {
        let p = point - column.center.vector
        return abs(simd_dot(p, SIMD2(cos(column.yaw), sin(column.yaw)))) <= column.width / 2 + 1e-10
            && abs(simd_dot(p, SIMD2(-sin(column.yaw), cos(column.yaw)))) <= column.depth / 2 + 1e-10
    }

    private static func pointSegmentDistance(_ p: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let ab = b - a, squaredLength = simd_length_squared(ab)
        guard squaredLength > 1e-20 else { return simd_distance(p, a) }
        let t = min(1, max(0, simd_dot(p - a, ab) / squaredLength))
        return simd_distance(p, a + ab * t)
    }

    private static func segmentDistance(_ a: SIMD2<Double>, _ b: SIMD2<Double>,
                                        _ c: SIMD2<Double>, _ d: SIMD2<Double>) -> Double {
        func cross(_ p: SIMD2<Double>, _ q: SIMD2<Double>) -> Double { p.x * q.y - p.y * q.x }
        let ab = b - a, cd = d - c, denominator = cross(ab, cd)
        if abs(denominator) > 1e-14 {
            let t = cross(c - a, cd) / denominator, s = cross(c - a, ab) / denominator
            if t >= -1e-10 && t <= 1 + 1e-10 && s >= -1e-10 && s <= 1 + 1e-10 { return 0 }
        }
        return min(pointSegmentDistance(a, c, d), pointSegmentDistance(b, c, d),
                   pointSegmentDistance(c, a, b), pointSegmentDistance(d, a, b))
    }
}
