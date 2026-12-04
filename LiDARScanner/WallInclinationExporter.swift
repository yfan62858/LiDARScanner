import UIKit

enum WallInclinationExporter {
    @discardableResult
    static func write(_ report: WallInclinationReport, folder: URL) throws -> [URL] {
        let json = folder.appendingPathComponent(WallInclinationReport.filename)
        try report.encoded().write(to: json, options: .atomic)
        var rows = [["wall", "status", "tilt_from_gravity_degrees", "wall_to_floor_acute_angle_degrees",
                     "observed_height_span_m", "observed_width_span_m", "observed_horizontal_offset_m",
                     "offset_x_m", "offset_z_m", "rmse_m", "unique_sample_count", "inlier_count",
                     "floor_slope_degrees", "source", "gravity_aligned", "plane_detection_enabled", "synthetic", "reason"]]
        func number(_ value: Double?) -> String {
            value.map { String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? ""
        }
        for wall in report.walls {
            let offset = wall.horizontalOffset
            rows.append([wall.label, wall.status.rawValue, number(wall.tiltDegrees), number(report.floorAngle(for: wall)),
                number(wall.heightSpanMeters), number(wall.widthSpanMeters), number(offset.map { hypot($0.x, $0.z) }),
                number(offset?.x), number(offset?.z), number(wall.plane?.rmseMeters),
                wall.plane.map { String($0.sampleCount) } ?? "", wall.plane.map { String($0.inlierCount) } ?? "",
                number(report.floorSlopeDegrees), "ARKit_reconstructed_mesh", String(report.gravityAligned),
                String(report.planeDetectionWasEnabled), String(report.isSynthetic), wall.reason])
        }
        func escaped(_ value: String) -> String { "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let csv = folder.appendingPathComponent("wall_inclination.csv")
        try (rows.map { $0.map(escaped).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n")
            .write(to: csv, atomically: true, encoding: .utf8)
        let pdf = folder.appendingPathComponent("wall_inclination.pdf")
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: pdf) { renderer in
            for offset in stride(from: 0, to: max(1, report.walls.count), by: 6) {
                renderer.beginPage()
                func text(_ value: String, rect: CGRect, size: CGFloat, bold: Bool = false) {
                    (value as NSString).draw(in: rect, withAttributes: [
                        .font: UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular),
                        .foregroundColor: UIColor.black])
                }
                text(report.isSynthetic ? "牆面傾角｜合成範例，非實測" : "牆面傾角量測報告",
                     rect: CGRect(x: 36, y: 28, width: 523, height: 30), size: 20, bold: true)
                text(report.sourceNote, rect: CGRect(x: 36, y: 65, width: 523, height: 96), size: 11)
                let floorText = report.floorSlopeDegrees.map { String(format: "主要觀測地坪坡度 %.2f°", $0) } ?? "未量得地坪；牆地夾角留空"
                text(floorText, rect: CGRect(x: 36, y: 164, width: 523, height: 25), size: 12, bold: true)
                for (row, wall) in report.walls.dropFirst(offset).prefix(6).enumerated() {
                    let y = CGFloat(202 + row * 94)
                    if let tilt = wall.tiltDegrees, let plane = wall.plane {
                        let floor = report.floorAngle(for: wall).map { String(format: "%.2f°", $0) } ?? "未量測"
                        text(String(format: "%@　偏離重力垂直 %.2f°　牆地夾角 %@", wall.label, tilt, floor),
                             rect: CGRect(x: 36, y: y, width: 523, height: 25), size: 13, bold: true)
                        let shift = wall.horizontalOffset.map { String(format: "%.1f mm", hypot($0.x, $0.z) * 1000) } ?? "未量測"
                        text(String(format: "有效跨度 %.2f × %.2f m；跨度內水平偏移 %@；%@",
                                    wall.widthSpanMeters ?? 0, wall.heightSpanMeters ?? 0, shift, wall.directionText),
                             rect: CGRect(x: 36, y: y + 28, width: 523, height: 30), size: 11)
                        text(String(format: "平面 RMSE %.1f mm；內點 %d／唯一取樣點 %d",
                                    plane.rmseMeters * 1000, plane.inlierCount, plane.sampleCount),
                             rect: CGRect(x: 36, y: y + 58, width: 523, height: 22), size: 11)
                    } else {
                        text("\(wall.label)　資料不足／未量測", rect: CGRect(x: 36, y: y, width: 523, height: 25), size: 13, bold: true)
                        text(wall.reason, rect: CGRect(x: 36, y: y + 28, width: 523, height: 50), size: 11)
                    }
                }
                text("估計值尚未校正，不代表工程允收判定。地坪以主要觀測區平面為參考；台階與分區坡度需分區量測。",
                     rect: CGRect(x: 36, y: 792, width: 523, height: 32), size: 9)
            }
        }
        return [json, csv, pdf]
    }
}
