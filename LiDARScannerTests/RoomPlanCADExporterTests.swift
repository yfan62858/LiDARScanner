import Foundation
import Testing
import simd
@testable import LiDARScanner

struct RoomPlanCADExporterTests {
    private struct Entity {
        let type: String
        let tags: [(Int, String)]
        func value(_ code: Int) -> String? { tags.first { $0.0 == code }?.1 }
        var layer: String { value(8) ?? "0" }
        func point(_ offset: Int = 0) -> SIMD3<Double> {
            SIMD3<Double>(Double(value(10 + offset) ?? "0")!, Double(value(20 + offset) ?? "0")!,
                          Double(value(30 + offset) ?? "0")!)
        }
        var area: Double { simd_length(simd_cross(point(1) - point(), point(2) - point())) / 2 }
    }

    /// Independent read of entity group codes, not the exporter's internal geometry.
    private func entities(_ url: URL) throws -> [Entity] {
        let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
        var pairs: [(Int, String)] = []
        for index in stride(from: 0, to: lines.count - 1, by: 2) {
            pairs.append((try #require(Int(lines[index])), lines[index + 1]))
        }
        var reading = false, result: [Entity] = [], current: [(Int, String)] = []
        for pair in pairs {
            if pair.0 == 2 && pair.1 == "ENTITIES" { reading = true; continue }
            guard reading else { continue }
            if pair.0 == 0 {
                if let first = current.first { result.append(Entity(type: first.1, tags: Array(current.dropFirst()))) }
                current = []
                if pair.1 == "ENDSEC" { break }
            }
            current.append(pair)
        }
        return result
    }

    private func element(_ kind: FloorPlanDocument.Kind = .wall, index: Int = 1, x: Float = 0,
                         y: Float = 1.5, z: Float = 0, length: Float = 4, height: Float = 3,
                         angle: Float = 0, parent: UUID? = nil, polygon: [SIMD3<Float>] = []) throws -> FloorPlanDocument.Element {
        var transform = simd_float4x4(simd_quatf(angle: angle, axis: SIMD3<Float>(0, 1, 0)))
        transform.columns.3 = SIMD4<Float>(x, y, z, 1)
        return try #require(FloorPlanDocument.Element(id: UUID(), kind: kind, index: index, length: length,
                                                      height: height, transform: transform, parentIdentifier: parent,
                                                      polygonCorners: polygon))
    }

    @Test func floorPlanIsEditableMillimeterGeometryWithMatchingOrientation() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let wall = try element(x: 3, z: 5, angle: .pi / 2)
        let url = try RoomPlanCADExporter.write(document: FloorPlanDocument(elements: [wall]), drawing: .floorPlan, folder: folder)
        #expect(url.lastPathComponent == "2D 平面圖.dxf")
        let content = try String(contentsOf: url, encoding: .utf8)
        #expect(content.contains("$INSUNITS\n70\n4\n"))
        #expect(content.contains("AC1021"))
        let drawing = try entities(url)
        let line = try #require(drawing.first { $0.type == "LINE" && $0.layer == "WALLS" })
        #expect(abs(simd_distance(line.point(), line.point(1)) - 4000) < 0.01)
        #expect(abs(line.point().x - 3000) < 0.01)
        #expect(abs(line.point().y + 7000) < 0.01)
        #expect(abs(line.point(1).y + 3000) < 0.01)
        #expect(drawing.allSatisfy { $0.point().z == 0 && $0.point(1).z == 0 })
        #expect(drawing.contains { $0.type == "TEXT" && $0.value(1) == "W1  L=4000  H=3000" })
        #expect(!drawing.contains { $0.type == "IMAGE" || $0.type == "3DFACE" })
    }

    @Test func modelConvertsYUpToZUpWithoutMirroringOrChangingScale() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let wall = try element(x: 3, z: 5, angle: .pi / 2)
        let url = try RoomPlanCADExporter.write(document: FloorPlanDocument(elements: [wall]), drawing: .model, folder: folder)
        #expect(url.lastPathComponent == "3D 結構模型.dxf")
        let faces = try entities(url).filter { $0.type == "3DFACE" }
        #expect(faces.count == 2)
        #expect(abs(faces.reduce(0) { $0 + $1.area } - 12_000_000) < 1)
        let points = faces.flatMap { [$0.point(), $0.point(1), $0.point(2)] }
        #expect(points.allSatisfy { abs($0.x - 3000) < 0.01 })
        #expect(abs(try #require(points.map(\.y).min()) + 7000) < 0.01)
        #expect(abs(try #require(points.map(\.y).max()) + 3000) < 0.01)
        #expect(try #require(points.map(\.z).min()) == 0)
        #expect(try #require(points.map(\.z).max()) == 3000)
    }

    @Test func includesAutoCADRequiredDocumentStructuresWithoutReaderRepair() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try RoomPlanCADExporter.write(document: FloorPlanDocument(elements: [try element()]), drawing: .model, folder: folder)
        let content = try String(contentsOf: url, encoding: .utf8)
        for section in ["HEADER", "CLASSES", "TABLES", "BLOCKS", "ENTITIES", "OBJECTS"] {
            #expect(content.contains("0\nSECTION\n2\n\(section)\n"))
        }
        for dictionary in ["ACAD_GROUP", "ACAD_LAYOUT", "ACAD_PLOTSTYLENAME"] {
            #expect(content.contains("3\n\(dictionary)\n350\n"))
        }
        #expect(content.components(separatedBy: "0\nLAYOUT\n5\n").count - 1 == 2)
        #expect(content.contains("0\nDIMSTYLE\n105\n"))
        #expect(content.contains("100\nAcDbDimStyleTableRecord\n2\nStandard\n"))
        #expect(content.hasSuffix("0\nENDSEC\n0\nEOF\n"))
    }

    @Test func doorsWindowsAndOpeningsAreCutAtTheirRealHeightsAndExportOnSeparateLayers() throws {
        let wall = try element()
        let door = try element(.door, x: -1, y: 1, length: 1, height: 2, parent: wall.id)
        let window = try element(.window, x: 1, y: 2, length: 1, height: 1, parent: wall.id)
        let opening = try element(.opening, y: 1, length: 0.5, height: 2, parent: wall.id)
        let document = FloorPlanDocument(elements: [wall, door, window, opening])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("roomplan-cad-verification", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let modelURL = try RoomPlanCADExporter.write(document: document, drawing: .model, folder: folder)
        let planURL = try RoomPlanCADExporter.write(document: document, drawing: .floorPlan, folder: folder)
        let model = try entities(modelURL)
        let wallFaces = model.filter { $0.type == "3DFACE" && $0.layer == "WALLS" }
        // 4m * 3m wall, minus a 1m * 2m door, 1m * 1m window and 0.5m * 2m opening.
        #expect(abs(wallFaces.reduce(0) { $0 + $1.area } - 8_000_000) < 1)
        func wallContains(_ x: Double, _ z: Double) -> Bool {
            wallFaces.contains { face in
                let p = SIMD2<Double>(x, z)
                let vertices = [face.point(), face.point(1), face.point(2)].map { SIMD2<Double>($0.x, $0.z) }
                let signs = (0..<3).map { index -> Double in
                    let a = vertices[index], b = vertices[(index + 1) % 3]
                    return (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
                }
                return signs.allSatisfy { $0 >= -0.01 } || signs.allSatisfy { $0 <= 0.01 }
            }
        }
        #expect(!wallContains(-1000, 500))  // Door void.
        #expect(!wallContains(1000, 2000)) // Window void.
        #expect(!wallContains(0, 500))     // Opening void.
        #expect(wallContains(1000, 500))   // Wall below the elevated window is retained.
        #expect(wallContains(-1000, 2750)) // Wall above the door is retained.
        #expect(model.contains { $0.type == "3DFACE" && $0.layer == "DOORS" })
        #expect(model.contains { $0.type == "3DFACE" && $0.layer == "WINDOWS" })
        #expect(!model.contains { $0.type == "3DFACE" && $0.layer == "OPENINGS" })
        let plan = try entities(planURL)
        #expect(abs(plan.filter { $0.type == "LINE" && $0.layer == "WALLS" }
            .reduce(0) { $0 + simd_distance($1.point(), $1.point(1)) } - 1500) < 0.01)
        for layer in ["WALLS", "DOORS", "WINDOWS", "OPENINGS", "LABELS"] {
            #expect(plan.contains { $0.layer == layer })
        }
        print("CAD validation fixtures: \(folder.path)")
    }

    @Test func overlappingAndOutOfBoundsCutoutsRemoveTheirUnionOnly() throws {
        let wall = try element()
        let door = try element(.door, y: 1, length: 2, height: 2, parent: wall.id)
        let opening = try element(.opening, x: 2, y: 1, length: 4, height: 2, parent: wall.id)
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try RoomPlanCADExporter.write(document: FloorPlanDocument(elements: [wall, door, opening]), drawing: .model, folder: folder)
        let wallArea = try entities(url).filter { $0.type == "3DFACE" && $0.layer == "WALLS" }.reduce(0) { $0 + $1.area }
        // The union is x = [-1, 2], height = 2; not the sum of both opening areas.
        #expect(abs(wallArea - 6_000_000) < 1)
    }

    @Test func cutoutsUseParentOrClosestWallWithoutCuttingParallelNeighbors() throws {
        for useParent in [true, false] {
            let near = try element()
            let far = try element(z: 0.08)
            let door = try element(.door, y: 1, length: 1, height: 2, parent: useParent ? far.id : nil)
            let folder = try RoomPlanExportManager.makeFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = try RoomPlanCADExporter.write(document: FloorPlanDocument(elements: [near, far, door]), drawing: .model, folder: folder)
            let faces = try entities(url).filter { $0.type == "3DFACE" && $0.layer == "WALLS" }
            let nearArea = faces.filter { abs($0.point().y) < 0.01 }.reduce(0) { $0 + $1.area }
            let farArea = faces.filter { abs($0.point().y + 80) < 0.01 }.reduce(0) { $0 + $1.area }
            #expect(abs(nearArea - (useParent ? 12_000_000 : 10_000_000)) < 1)
            #expect(abs(farArea - (useParent ? 10_000_000 : 12_000_000)) < 1)
        }
    }

    @Test func preservesConcaveNonuniformWallOutline() throws {
        // A 4m * 3m wall with its upper-right 2m * 1m corner removed.
        let polygon: [SIMD3<Float>] = [SIMD3(-2, -1.5, 0), SIMD3(2, -1.5, 0), SIMD3(2, 0.5, 0),
                                      SIMD3(0, 0.5, 0), SIMD3(0, 1.5, 0), SIMD3(-2, 1.5, 0), SIMD3(-2, -1.5, 0)]
        let wall = try element(polygon: polygon)
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try RoomPlanCADExporter.write(document: FloorPlanDocument(elements: [wall]), drawing: .model, folder: folder)
        let faces = try entities(url).filter { $0.type == "3DFACE" }
        #expect(abs(faces.reduce(0) { $0 + $1.area } - 10_000_000) < 1)
        #expect(faces.allSatisfy { face in
            let center = (face.point() + face.point(1) + face.point(2)) / 3
            return !(center.x > 0 && center.z > 2000)
        })
    }

    @Test func refusesEmptyOrCorruptCADGeometry() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: RoomPlanCADExporter.ExportError.self) {
            try RoomPlanCADExporter.write(document: FloorPlanDocument(elements: []), drawing: .model, folder: folder)
        }
        let wall = try element(polygon: [SIMD3(.nan, 0, 0)])
        #expect(throws: RoomPlanCADExporter.ExportError.self) {
            try RoomPlanCADExporter.write(document: FloorPlanDocument(elements: [wall]), drawing: .model, folder: folder)
        }
    }
}
