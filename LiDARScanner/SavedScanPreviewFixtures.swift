#if DEBUG
import Foundation
import RoomPlan
import SceneKit

/// Synthetic geometry for export -> reopen tests. Never presented as a real scan.
enum SavedScanPreviewFixtures {
    static func pickerFolder() throws -> URL {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("UITestSavedScans", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try RoomPlanCADExporter.write(document: .preview, drawing: .floorPlan, folder: folder)
        return folder
    }

    static func room(document: FloorPlanDocument = .preview) throws -> CapturedRoom {
        func surface(_ element: FloorPlanDocument.Element) -> [String: Any] {
            let matrix = (0..<4).flatMap { column in (0..<4).map { element.transform[column][$0] } }
            let category: [String: Any] = element.kind == .door ? ["door": ["isOpen": false]] : [element.kind.rawValue: [:]]
            return ["identifier": element.id.uuidString, "category": category, "confidence": ["high": [:]],
                    "dimensions": [element.length, element.height, Float(0)], "transform": matrix,
                    "completedEdges": [], "polygonCorners": [], "story": 0,
                    "curve": NSNull(), "parentIdentifier": NSNull()]
        }
        var json: [String: Any] = ["identifier": UUID().uuidString, "objects": [], "floors": [], "sections": [], "story": 0, "version": 2]
        for (kind, key) in [(FloorPlanDocument.Kind.wall, "walls"), (.door, "doors"), (.window, "windows"), (.opening, "openings")] {
            json[key] = document.elements.filter { $0.kind == kind }.map(surface)
        }
        return try JSONDecoder().decode(CapturedRoom.self, from: JSONSerialization.data(withJSONObject: json))
    }

    static func make(_ kind: String) throws -> URL {
        let folder = try RoomPlanExportManager.makeFolder()
        switch kind {
        case "dxf2d", "dxf3d":
            return try RoomPlanCADExporter.write(document: .preview, drawing: kind == "dxf2d" ? .floorPlan : .model, folder: folder)
        case "roomplan-zip":
            let room = try room(), document = FloorPlanDocument(room: room)
            _ = try RoomPlanExportManager.writeRoom(room, format: .json, folder: folder)
            // RoomPlan's USD exporter is unavailable on some Simulator runtimes.
            _ = try? RoomPlanExportManager.writeRoom(room, format: .usdz, folder: folder)
            _ = try RoomPlanCADExporter.write(document: document, drawing: .model, folder: folder)
            _ = try RoomPlanCADExporter.write(document: document, drawing: .floorPlan, folder: folder)
            return try RoomPlanExportManager.zip(folder: folder)
        case "cloud-zip":
            let points = [SCNVector3(0, 0, 0), SCNVector3(2, 0, 0), SCNVector3(2, 2, 0), SCNVector3(0, 2, 0)]
            let colors = [SCNVector3(1, 0, 0), SCNVector3(0, 1, 0), SCNVector3(0, 0, 1), SCNVector3(1, 1, 0)]
            let url = folder.appendingPathComponent("pointcloud.ply")
            guard ScanDataManager.shared.saveAsBinaryPLY(points: points, colors: colors, to: url) != nil else { throw ScanFileImporter.ImportError.invalidFile }
            let data = try Data(contentsOf: url), end = data.range(of: Data("end_header\n".utf8))!
            var mesh = data[..<end.lowerBound] + Data("element face 2\nproperty list uchar int vertex_indices\nend_header\n".utf8)
            mesh.append(data[end.upperBound...])
            for face in [[UInt32(0), 1, 2], [UInt32(0), 2, 3]] {
                mesh.append(3)
                for index in face { var value = index.littleEndian; withUnsafeBytes(of: &value) { mesh.append(contentsOf: $0) } }
            }
            try mesh.write(to: folder.appendingPathComponent("mesh.ply"))
            return try RoomPlanExportManager.zip(folder: folder)
        case "corrupt":
            let url = folder.appendingPathComponent("損壞的掃描.zip")
            try Data("not a ZIP".utf8).write(to: url)
            return url
        default: throw ScanFileImporter.ImportError.unsupported
        }
    }
}
#endif
