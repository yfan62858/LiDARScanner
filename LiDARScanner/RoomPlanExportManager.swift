import UIKit
import RoomPlan
import ZIPFoundation

struct RoomPlanExportManager {
    enum Format: String, CaseIterable {
        case bundle, dxf3D, dxf2D
        var title: String {
            switch self {
            case .bundle: return "全部打包 ZIP"
            case .dxf3D: return "3D 結構模型.dxf"
            case .dxf2D: return "2D 平面圖.dxf"
            }
        }
        var requiresCapturedRoom: Bool {
            self == .bundle
        }
    }
    /// Internal files used for the 3D preview and complete ZIP, not menu options.
    enum RoomFileFormat { case usdz, json }
    enum ExportError: LocalizedError {
        case noRoom, noImage
        var errorDescription: String? {
            switch self {
            case .noRoom: return "尚無 RoomPlan 掃描資料，無法輸出 3D 模型。"
            case .noImage: return "無法產生平面圖圖片。"
            }
        }
    }

    static func makeFolder() throws -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("roomplan_\(formatter.string(from: Date()))_\(UUID().uuidString.prefix(6))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func writeRoom(_ room: CapturedRoom, format: RoomFileFormat, folder: URL) throws -> URL {
        if format == .json {
            let url = folder.appendingPathComponent("room.json")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(room).write(to: url, options: .atomic)
            return url
        }
        let url = folder.appendingPathComponent("room.usdz")
        try room.export(to: url, exportOptions: .mesh)
        return url
    }

    static func writePNG(document: FloorPlanDocument, folder: URL) throws -> URL {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let size = CGSize(width: 1100, height: 820)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            FloorPlanRenderer.drawPage(document: document, size: size, context: renderer.cgContext)
        }
        guard let data = image.pngData() else { throw ExportError.noImage }
        let url = folder.appendingPathComponent("floorplan.png")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func writePDF(document: FloorPlanDocument, folder: URL) throws -> URL {
        let page = CGRect(x: 0, y: 0, width: 842, height: 595)
        let url = folder.appendingPathComponent("floorplan.pdf")
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "RoomPlan 房間平面圖"]
        try UIGraphicsPDFRenderer(bounds: page, format: format).writePDF(to: url) { renderer in
            renderer.beginPage()
            FloorPlanRenderer.drawPage(document: document, size: page.size, context: renderer.cgContext)
            // Keep the dimensions for every component readable even in dense scans.
            for offset in stride(from: 0, to: document.elements.count, by: 17) {
                renderer.beginPage()
                let titleAttributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 22, weight: .bold)]
                ("房間構件與尺寸" as NSString).draw(at: CGPoint(x: 36, y: 30), withAttributes: titleAttributes)
                let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor.black]
                ("構件編號                         寬／長（m）                  高度（m）" as NSString)
                    .draw(at: CGPoint(x: 36, y: 76), withAttributes: attributes)
                for (row, element) in document.elements.dropFirst(offset).prefix(17).enumerated() {
                    let y = CGFloat(108 + row * 25)
                    (element.label as NSString).draw(at: CGPoint(x: 36, y: y), withAttributes: attributes)
                    (String(format: "%.2f", element.length) as NSString).draw(at: CGPoint(x: 250, y: y), withAttributes: attributes)
                    (String(format: "%.2f", element.height) as NSString).draw(at: CGPoint(x: 470, y: y), withAttributes: attributes)
                }
                ("單位：公尺。尺寸為 RoomPlan 掃描估計值。" as NSString)
                    .draw(at: CGPoint(x: 36, y: 560), withAttributes: attributes)
            }
            for offset in stride(from: 0, to: document.columns.count, by: 8) {
                renderer.beginPage()
                let titleAttributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 22, weight: .bold)]
                let hasPartial = document.columns.contains(where: \.isPartial)
                ((hasPartial ? "柱輪廓與外露範圍" : "方柱斷面與尺寸") as NSString).draw(at: CGPoint(x: 36, y: 30), withAttributes: titleAttributes)
                let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.black]
                let header = hasPartial ? "單位 m；X／Z 為 RoomPlan 座標。部分輪廓僅記外露範圍，背面未觀測。" : "單位 m；中心 X／Z 為 RoomPlan 座標。柱高留空表示尚未量測。"
                (header as NSString)
                    .draw(at: CGPoint(x: 36, y: 70), withAttributes: attributes)
                for (row, column) in document.columns.dropFirst(offset).prefix(8).enumerated() {
                    let y = CGFloat(106 + row * 52)
                    let dimensions = String(format: "%@ %@ %@   寬 %.3f × 深 %.3f   柱高 %@", column.label, column.kindTitle, column.geometryTitle, column.width, column.depth,
                                            column.height.map { String(format: "%.3f m", $0) } ?? "未量測")
                    (dimensions as NSString).draw(at: CGPoint(x: 36, y: y), withAttributes: attributes)
                    var location = String(format: "%@ X %.3f／Z %.3f · 角度 %.1f° · 斷面 Y %.3f", column.isPartial ? "參考中心" : "中心",
                                          column.center.x, column.center.z, column.yaw * 180 / .pi, column.sectionY)
                    let provenance = "\(column.source.title) · \(column.isConfirmed ? "已確認" : "待確認")"
                    if !column.isPartial { location += " · " + provenance }
                    (location as NSString).draw(at: CGPoint(x: 36, y: y + 21), withAttributes: attributes)
                    if column.isPartial {
                        ("背面未觀測；完整斷面及柱心未知 · \(provenance)" as NSString)
                            .draw(at: CGPoint(x: 36, y: y + 36), withAttributes: attributes)
                    }
                }
                let footer = hasPartial ? "參考中心不是柱心。3D DXF 僅保留觀測輪廓，斷面 Y 不是柱底；距離語意詳見 CSV。" : "斷面 Y 不是柱底；3D DXF 僅保留斷面，未推定完整柱體。柱距詳見 ZIP 內 CSV。"
                (footer as NSString)
                    .draw(at: CGPoint(x: 36, y: 560), withAttributes: attributes)
            }
        }
        return url
    }

    /// The RoomPlan JSON stays untouched; custom columns and the sampled mesh
    /// section are kept in a versioned companion file for faithful reopening.
    static func writeColumnFiles(payload: ColumnScanPayload, folder: URL, document: FloorPlanDocument? = nil) throws {
        try payload.encoded().write(to: folder.appendingPathComponent("columns.json"), options: .atomic)
        let columns = payload.columns.sorted { $0.number < $1.number }
        // Keep the legacy CSV layout byte-for-byte for ordinary complete
        // columns. Automatic/partial detections append explicit scope metadata.
        let hasDetectionMetadata = columns.contains { $0.isPartial || $0.detection != nil || $0.source == .roomPlan }
        var schedule = [["column", "center_x_m", "center_z_m", "width_m", "depth_m", "yaw_degrees", "section_y_m", "height_m", "source", "confirmed"]]
        if hasDetectionMetadata {
            schedule[0] += ["exposed_width_m", "exposed_depth_m", "reference_center_x_m", "reference_center_z_m", "geometry_scope", "kind",
                            "detection_key", "supporting_wall_ids", "observed_outline_xz_m"]
        }
        for column in columns {
            var row = [column.label, column.isPartial ? "" : number(column.center.x), column.isPartial ? "" : number(column.center.z),
                       column.isPartial ? "" : number(column.width), column.isPartial ? "" : number(column.depth),
                       number(column.yaw * 180 / .pi), number(column.sectionY), column.height.map(number) ?? "", column.source.rawValue,
                       column.isConfirmed ? "true" : "false"]
            if hasDetectionMetadata {
                row += [column.isPartial ? number(column.width) : "", column.isPartial ? number(column.depth) : "",
                        column.isPartial ? number(column.center.x) : "", column.isPartial ? number(column.center.z) : "",
                        geometryScope(column), column.detection?.kind.rawValue ?? "",
                        column.detection?.key ?? "", (column.detection?.supportingWallIDs ?? []).map(\.uuidString).joined(separator: "|"),
                        column.visibleOutline.map { "\(number($0.x)) \(number($0.z))" }.joined(separator: ";")]
            }
            schedule.append(row)
        }
        try writeCSV(schedule, name: "columns.csv", folder: folder)

        var distances = [["column_a", "column_b", "horizontal_center_distance_m", "shortest_footprint_clearance_m", "contact_or_overlap", "both_confirmed"]]
        if hasDetectionMetadata {
            distances[0] += ["reference_center_distance_m", "shortest_observed_outline_clearance_m", "observed_outlines_touch",
                             "geometry_scope_a", "geometry_scope_b", "kind_a", "kind_b"]
        }
        for index in columns.indices {
            for otherIndex in columns.indices where otherIndex > index {
                let a = columns[index], b = columns[otherIndex]
                let gap = ColumnGeometry.clearance(a, b)
                let hasPartial = a.isPartial || b.isPartial
                let centerDistance = number(ColumnGeometry.centerDistance(a, b))
                var row = [a.label, b.label, hasPartial ? "" : centerDistance, hasPartial ? "" : number(gap),
                           hasPartial ? "" : (gap <= 1e-9 ? "true" : "false"), a.isConfirmed && b.isConfirmed ? "true" : "false"]
                if hasDetectionMetadata {
                    row += [hasPartial ? centerDistance : "", hasPartial ? number(gap) : "", hasPartial ? (gap <= 1e-9 ? "true" : "false") : "",
                            geometryScope(a), geometryScope(b), a.detection?.kind.rawValue ?? "", b.detection?.kind.rawValue ?? ""]
                }
                distances.append(row)
            }
        }
        try writeCSV(distances, name: "column_distances.csv", folder: folder)

        if let document {
            var clearances = [["column", "wall", "shortest_horizontal_clearance_to_wall_line_m", "wall_thickness_included", "column_confirmed"]]
            if hasDetectionMetadata {
                clearances[0] += ["shortest_observed_outline_clearance_to_wall_line_m", "geometry_scope", "kind", "detection_key"]
            }
            for column in columns {
                for wall in document.elements where wall.kind == .wall {
                    let gap = ColumnGeometry.wallClearance(column, wallStart: ColumnPlanPoint(x: Double(wall.start.x), z: Double(wall.start.y)),
                                                           wallEnd: ColumnPlanPoint(x: Double(wall.end.x), z: Double(wall.end.y)))
                    let wallTag = wall.label.split(separator: " ").last.map(String.init) ?? wall.label
                    var row = [column.label, wallTag, column.isPartial ? "" : number(gap), "false", column.isConfirmed ? "true" : "false"]
                    if hasDetectionMetadata {
                        row += [column.isPartial ? number(gap) : "", geometryScope(column), column.detection?.kind.rawValue ?? "", column.detection?.key ?? ""]
                    }
                    clearances.append(row)
                }
            }
            try writeCSV(clearances, name: "column_wall_clearances.csv", folder: folder)
        }
    }

    private static func geometryScope(_ column: RoomColumn) -> String { column.isPartial ? "observed_partial_hidden_unknown" : "complete_rectangle" }

    private static func number(_ value: Double) -> String {
        String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), abs(value) < 0.0000005 ? 0 : value)
    }

    private static func writeCSV(_ rows: [[String]], name: String, folder: URL) throws {
        func escaped(_ value: String) -> String {
            if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
                return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return value
        }
        let content = rows.map { $0.map(escaped).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
        try content.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    static func zip(folder: URL) throws -> URL {
        let url = folder.appendingPathExtension("zip")
        try FileManager.default.zipItem(at: folder, to: url)
        return url
    }
}
