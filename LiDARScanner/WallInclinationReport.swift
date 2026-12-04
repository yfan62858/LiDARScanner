import Foundation
import simd

struct InclinationVector: Codable, Equatable {
    var x: Double, y: Double, z: Double
    init(_ v: SIMD3<Double>) { x = v.x; y = v.y; z = v.z }
    var value: SIMD3<Double> { SIMD3(x, y, z) }
    var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite && max(abs(x), abs(y), abs(z)) <= 1_000 }
}

struct InclinationPlane: Codable, Equatable {
    var normal: InclinationVector
    var center: InclinationVector
    var sampleCount: Int
    var inlierCount: Int
    var rmseMeters: Double
    var isValid: Bool {
        normal.isFinite && center.isFinite && abs(simd_length(normal.value) - 1) < 0.001
            && sampleCount >= 24 && sampleCount <= 3_600 && inlierCount >= 24 && inlierCount <= sampleCount
            && rmseMeters.isFinite && rmseMeters >= 0 && rmseMeters <= 0.025
    }
}

struct WallInclinationMeasurement: Codable, Equatable, Identifiable {
    enum Status: String, Codable { case estimated, insufficient }
    var id: UUID
    var label: String
    var status: Status
    var reason: String
    var plane: InclinationPlane?
    var heightSpanMeters: Double?
    var widthSpanMeters: Double?
    var tiltDegrees: Double? {
        guard status == .estimated, let plane else { return nil }
        return asin(min(1, abs(plane.normal.y))) * 180 / .pi
    }
    /// Horizontal displacement across the OBSERVED vertical span, not full wall height.
    var horizontalOffset: SIMD3<Double>? {
        guard let plane, let span = heightSpanMeters, status == .estimated else { return nil }
        let n = plane.normal.value, horizontalSquared = n.x * n.x + n.z * n.z
        guard horizontalSquared > 1e-8 else { return nil }
        return SIMD3(n.x, 0, n.z) * (-n.y * span / horizontalSquared)
    }
    var directionText: String {
        guard let tiltDegrees, tiltDegrees >= 0.05, let offset = horizontalOffset else { return "偏移方向未顯示" }
        let directions = ["右", "右下", "下", "左下", "左", "左上", "上", "右上"]
        let angle = atan2(offset.z, offset.x)
        let index = (Int((angle / (.pi / 4)).rounded()) + 8) % 8
        return "上緣朝平面圖\(directions[index])"
    }
    var isValid: Bool {
        guard label.count <= 100, reason.count <= 1_000 else { return false }
        if status == .insufficient { return plane == nil && heightSpanMeters == nil && widthSpanMeters == nil }
        guard let plane, plane.isValid, let h = heightSpanMeters, let w = widthSpanMeters else { return false }
        return abs(plane.normal.y) < 0.6 && h.isFinite && w.isFinite && h >= 1.0 && h <= 100 && w >= 0.3 && w <= 100
    }
}

/// Independent sidecar; no angle is inferred from RoomPlan's parametric wall transform.
struct WallInclinationReport: Codable, Equatable {
    static let filename = "wall_inclination.json"
    var version = 1
    var gravityAligned: Bool
    var trackingWasNormal: Bool
    var planeDetectionWasEnabled: Bool
    var samplingWasLimited: Bool
    var isSynthetic: Bool
    var floor: InclinationPlane?
    var walls: [WallInclinationMeasurement]
    var excludedObjectCount: Int?
    var floorSlopeDegrees: Double? {
        floor.map { acos(min(1, abs($0.normal.y))) * 180 / .pi }
    }
    func floorAngle(for wall: WallInclinationMeasurement) -> Double? {
        guard let a = wall.plane, let b = floor, wall.status == .estimated else { return nil }
        return acos(min(1, abs(simd_dot(a.normal.value, b.normal.value)))) * 180 / .pi
    }
    var sourceNote: String {
        var lines = ["來源：同次 ARKit 重建 Mesh；相對重力，尚未做實機精度校正。"]
        if isSynthetic { lines.insert("合成範例，非實測。", at: 0) }
        if planeDetectionWasEnabled { lines.append("掃描啟用平面偵測，Mesh 可能經平滑，細微傾斜可能受影響。") }
        if samplingWasLimited { lines.append("網格資料已限制取樣；請核對有效範圍。") }
        if let count = excludedObjectCount, count > 0 { lines.append("已避開 \(count) 個 RoomPlan 物件範圍。") }
        if !gravityAligned { lines.append("缺少重力對齊基準，無法提供垂直度。") }
        if !trackingWasNormal { lines.append("結束掃描時追蹤不穩定，請重新掃描。") }
        return lines.joined(separator: "\n")
    }
    private func validate() throws {
        guard version == 1, walls.count <= 512, Set(walls.map(\.id)).count == walls.count,
              walls.allSatisfy(\.isValid), floor?.isValid != false,
              (floor.map { abs($0.normal.y) > 0.8 } ?? true),
              (excludedObjectCount ?? 0) >= 0 && (excludedObjectCount ?? 0) <= 512,
              (gravityAligned && trackingWasNormal) || (floor == nil && walls.allSatisfy({ $0.status == .insufficient }))
        else { throw ReportError.invalidData }
    }
    enum ReportError: LocalizedError {
        case invalidData
        var errorDescription: String? { "牆面傾角資料格式、版本或數值無效。" }
    }
    func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 4 * 1024 * 1024 else { throw ReportError.invalidData }
        let report = try JSONDecoder().decode(Self.self, from: data)
        try report.validate(); return report
    }
}
