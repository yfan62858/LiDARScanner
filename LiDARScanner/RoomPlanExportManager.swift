import UIKit
import RoomPlan
import ZIPFoundation

struct RoomPlanExportManager {
    enum Format: String, CaseIterable {
        case bundle, usdz, json, pdf, png
        var title: String {
            switch self {
            case .bundle: return "全部打包 ZIP"
            case .usdz: return "3D 模型 USDZ"
            case .json: return "RoomPlan 原始資料 JSON"
            case .pdf: return "尺寸平面圖 PDF"
            case .png: return "尺寸平面圖 PNG"
            }
        }
    }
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

    static func writeRoom(_ room: CapturedRoom, format: Format, folder: URL) throws -> URL {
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
        }
        return url
    }

    static func zip(folder: URL) throws -> URL {
        let url = folder.appendingPathExtension("zip")
        try FileManager.default.zipItem(at: folder, to: url)
        return url
    }
}
