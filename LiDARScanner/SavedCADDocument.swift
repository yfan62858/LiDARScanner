import Foundation
import SceneKit
import simd

/// Reads the ASCII LINE/TEXT/3DFACE subset written by RoomPlanCADExporter.
/// This is a viewer for our exports, not a general DWG or CAD editing engine.
struct SavedCADDocument {
    struct Line { let start: SCNVector3; let end: SCNVector3; let layer: String }
    struct Face { let vertices: [SCNVector3]; let layer: String }
    struct Text {
        let value: String, layer: String
        let position: SCNVector3
        let height: Float, angle: Float
        let centered: Bool, verticallyCentered: Bool
    }
    let lines: [Line], faces: [Face], texts: [Text]
    var is2D: Bool { faces.isEmpty && lines.allSatisfy { abs($0.start.y) < 0.00001 && abs($0.end.y) < 0.00001 } }
    var bounds: (min: SCNVector3, max: SCNVector3) {
        // SCNText's lazily generated bounds can be stale during the first frame.
        // Fit using file coordinates so the initial view includes the dimension table.
        var minimum = SIMD3<Float>(repeating: .infinity), maximum = SIMD3<Float>(repeating: -.infinity)
        func include(_ point: SIMD3<Float>) {
            minimum = simd_min(minimum, point); maximum = simd_max(maximum, point)
        }
        for point in lines.flatMap({ [$0.start, $0.end] }) + faces.flatMap(\.vertices) {
            include(SIMD3<Float>(point.x, point.y, point.z))
        }
        for text in texts {
            let xAxis = SIMD3<Float>(cos(text.angle), 0, -sin(text.angle))
            let yAxis = SIMD3<Float>(-sin(text.angle), 0, -cos(text.angle))
            let width = Float(text.value.count) * text.height * 0.8
            let origin = SIMD3<Float>(text.position.x, text.position.y, text.position.z)
                - (text.centered ? xAxis * width / 2 : .zero) - (text.verticallyCentered ? yAxis * text.height / 2 : .zero)
            for point in [origin, origin + xAxis * width, origin + yAxis * text.height, origin + xAxis * width + yAxis * text.height] { include(point) }
        }
        return (SCNVector3(minimum), SCNVector3(maximum))
    }

    init(data: Data) throws {
        guard let string = String(data: data, encoding: .utf8) else { throw ScanFileImporter.ImportError.invalidFile }
        var rows = string.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        while rows.last == "" { rows.removeLast() }
        guard rows.count.isMultiple(of: 2) else { throw ScanFileImporter.ImportError.invalidFile }
        var tags: [(Int, String)] = []
        tags.reserveCapacity(rows.count / 2)
        for index in stride(from: 0, to: rows.count, by: 2) {
            guard let code = Int(rows[index]) else { throw ScanFileImporter.ImportError.invalidFile }
            tags.append((code, rows[index + 1]))
        }
        guard tags.last?.0 == 0, tags.last?.1 == "EOF",
              let units = tags.firstIndex(where: { $0.0 == 9 && $0.1 == "$INSUNITS" }),
              units + 1 < tags.count, tags[units + 1].1 == "4" else { throw ScanFileImporter.ImportError.unsupported }
        var lines: [Line] = [], faces: [Face] = [], texts: [Text] = [], inEntities = false
        var current: [(Int, String)] = []
        func readEntity() throws {
            guard let type = current.first?.1 else { return }
            func value(_ code: Int) -> String? { current.first { $0.0 == code }?.1 }
            func number(_ code: Int, fallback: Float? = nil) throws -> Float {
                if value(code) == nil, let fallback { return fallback }
                guard let string = value(code), let n = Float(string), n.isFinite, abs(n) <= 1e9 else { throw ScanFileImporter.ImportError.invalidFile }
                return n
            }
            func point(_ offset: Int = 0) throws -> SCNVector3 {
                let x = try number(10 + offset), y = try number(20 + offset), z = try number(30 + offset, fallback: 0)
                return SCNVector3(x / 1000, z / 1000, -y / 1000)
            }
            let layer = value(8) ?? "0"
            switch type {
            case "LINE": lines.append(Line(start: try point(), end: try point(1), layer: layer))
            case "3DFACE":
                let a = try point(), b = try point(1), c = try point(2), d = try point(3)
                faces.append(Face(vertices: [a, b, c], layer: layer))
                if c.x != d.x || c.y != d.y || c.z != d.z { faces.append(Face(vertices: [a, c, d], layer: layer)) }
            case "TEXT":
                guard let text = value(1), text.count <= 1024 else { throw ScanFileImporter.ImportError.invalidFile }
                let height = try number(40)
                guard height > 0 else { throw ScanFileImporter.ImportError.invalidFile }
                let centered = value(72) == "1", vertical = value(73) == "2"
                texts.append(Text(value: text, layer: layer, position: try point(centered ? 1 : 0), height: height / 1000,
                                  angle: try number(50, fallback: 0) * .pi / 180, centered: centered, verticallyCentered: vertical))
            default: throw ScanFileImporter.ImportError.unsupported
            }
            guard lines.count + faces.count + texts.count <= 250_000 else { throw ScanFileImporter.ImportError.oversized }
        }
        for tag in tags {
            if tag.0 == 2 && tag.1 == "ENTITIES" { inEntities = true; continue }
            guard inEntities else { continue }
            if tag.0 == 0 {
                try readEntity(); current = []
                if tag.1 == "ENDSEC" { inEntities = false; break }
            }
            current.append(tag)
        }
        guard !inEntities, !lines.isEmpty || !faces.isEmpty else { throw ScanFileImporter.ImportError.invalidFile }
        self.lines = lines; self.faces = faces; self.texts = texts
    }
}
