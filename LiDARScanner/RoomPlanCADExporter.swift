import Foundation
import simd

/// Structural CAD geometry, independent of the screen/PDF scale. RoomPlan meters
/// and Y-up coordinates become millimeters and Z-up: (x, y, z) -> (x, -z, y).
enum RoomPlanCADExporter {
    enum Drawing { case floorPlan, model }
    enum ExportError: LocalizedError {
        case empty, invalidGeometry
        var errorDescription: String? {
            switch self {
            case .empty: return "沒有可匯出的房間構件。"
            case .invalidGeometry: return "部分構件的幾何資料無效，無法產生 CAD 檔案。請重新掃描。"
            }
        }
    }

    private typealias Point = SIMD2<Double>
    private struct Cutout {
        let minX: Double, maxX: Double, minY: Double, maxY: Double
    }

    static func write(document: FloorPlanDocument, drawing: Drawing, folder: URL) throws -> URL {
        guard !document.elements.isEmpty || !document.columns.isEmpty else { throw ExportError.empty }
        guard document.columns.allSatisfy(\.isValid),
              Set(document.columns.map(\.id)).count == document.columns.count,
              Set(document.columns.map(\.number)).count == document.columns.count
        else { throw ExportError.invalidGeometry }
        for element in document.elements {
            let matrix = doubleMatrix(element.transform)
            let values = (0..<4).flatMap { column in (0..<4).map { matrix[column][$0] } }
            guard values.allSatisfy(\.isFinite), abs(simd_determinant(matrix)) > 1e-8,
                  element.polygonCorners.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
            else { throw ExportError.invalidGeometry }
        }
        var writer = CADDXFWriter()
        let cutouts = wallCutouts(document: document)
        for element in document.elements {
            let holes = cutouts[element.id] ?? []
            switch drawing {
            case .floorPlan: drawPlan(element, holes: holes, writer: &writer)
            case .model: try drawModel(element, holes: holes, writer: &writer)
            }
        }
        for column in document.columns { drawColumn(column, drawing: drawing, writer: &writer) }
        if drawing == .floorPlan {
            // Keep dense door/window dimensions off the plan itself. Short IDs
            // refer to a native, editable text schedule beside the geometry.
            let origin = writer.maximum + SIMD3<Double>(600, 0, 0)
            for (index, element) in document.elements.enumerated() {
                let column = index / 24, row = index % 24
                let x = origin.x + Double(column) * 2600
                if row == 0 {
                    writer.text("COMPONENT   L(mm)   H(mm)", at: SIMD3<Double>(x, origin.y, 0), height: 100, centered: false)
                }
                writer.text(dimensions(element), at: SIMD3<Double>(x, origin.y - 200 - Double(row) * 170, 0),
                            height: 90, centered: false)
            }
            let scheduleX = origin.x + Double((document.elements.count + 23) / 24) * 2600
            for (index, column) in document.columns.enumerated() {
                // Short lines per column keep every field readable at the
                // same text height instead of a very wide single-line schedule.
                let x = scheduleX + Double(index / 6) * 5200
                let y = origin.y - Double(index % 6) * 720
                let lines = columnSchedule(column)
                for (line, text) in lines.enumerated() {
                    writer.text(text, at: SIMD3<Double>(x, y - Double(line) * 150, 0), height: 75, centered: false)
                }
            }
        }
        let notePosition = writer.minimum + SIMD3<Double>(0, -650, 0)
        writer.text("UNITS: mm | W: WALL  D: DOOR  F: WINDOW  O: OPENING  C: COLUMN SECTION",
                    at: SIMD3<Double>(notePosition.x, notePosition.y, 0), height: 90, centered: false)
        writer.text("Scan estimate | No wall thickness or door swing | Structural surfaces only",
                    at: SIMD3<Double>(notePosition.x, notePosition.y - 150, 0), height: 75, centered: false)
        if document.hasCurvedSurfaces {
            writer.text("CAUTION: Curved surfaces are approximated by straight geometry",
                        at: SIMD3<Double>(notePosition.x, notePosition.y - 300, 0), height: 75, centered: false)
        }
        if !document.columns.isEmpty {
            writer.text("COLUMNS: horizontal section only | Section Y is not a column base | No height extrusion",
                        at: SIMD3<Double>(notePosition.x, notePosition.y - 450, 0), height: 75, centered: false)
            writer.text("Column schedule X/Z uses RoomPlan axes | CAD coordinates: X=X, Y=-Z | Status is user confirmation",
                        at: SIMD3<Double>(notePosition.x, notePosition.y - 600, 0), height: 75, centered: false)
        }
        if document.columns.contains(where: \.isPartial) {
            writer.text("PARTIAL COLUMNS: observed open outline only | Hidden sides UNKNOWN | Reference center is NOT column centroid",
                        at: SIMD3<Double>(notePosition.x, notePosition.y - 750, 0), height: 75, centered: false)
        }
        let filename = drawing == .floorPlan ? "2D 平面圖.dxf" : "3D 結構模型.dxf"
        let url = folder.appendingPathComponent(filename)
        try writer.file().write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static func drawColumn(_ column: RoomColumn, drawing: Drawing, writer: inout CADDXFWriter) {
        // A section height does not identify a column's base. Even a manually
        // supplied height is therefore never used to fabricate an extrusion.
        let elevation = drawing == .model ? column.sectionY * 1000 : 0
        func point(_ point: ColumnPlanPoint) -> SIMD3<Double> { SIMD3(point.x * 1000, -point.z * 1000, elevation) }
        let outline = column.visibleOutline.map(point)
        // Partial detections are ordered observed chains. Never connect their
        // endpoints or replace them with the bounding rectangle's hidden sides.
        for index in 1..<outline.count { writer.line(outline[index - 1], outline[index], layer: "COLUMNS") }
        let center = point(column.center)
        let crossSize = min(100, min(column.width, column.depth) * 200)
        let centerLayer = column.isPartial ? "COLUMN_REFERENCES" : "COLUMN_CENTERS"
        writer.line(center - SIMD3(crossSize, 0, 0), center + SIMD3(crossSize, 0, 0), layer: centerLayer)
        writer.line(center - SIMD3(0, crossSize, 0), center + SIMD3(0, crossSize, 0), layer: centerLayer)
        writer.text(column.label + (column.isPartial ? " PARTIAL" : ""), at: center + SIMD3(0, 120 + column.depth * 500, 0), height: 90)
    }

    private static func columnSchedule(_ column: RoomColumn) -> [String] {
        let locale = Locale(identifier: "en_US_POSIX")
        let height = column.height.map { String(format: "%.0f", locale: locale, $0 * 1000) } ?? "UNKNOWN"
        if column.isPartial {
            return [
                String(format: "%@  EXPOSED W=%.0f  D=%.0f  H=%@", locale: locale, column.label, column.width * 1000, column.depth * 1000, height),
                String(format: "REFERENCE CENTER X=%.0f Z=%.0f", locale: locale, column.center.x * 1000, column.center.z * 1000),
                String(format: "YAW=%.1fdeg  SECTION Y=%.0f (not base)", locale: locale, column.yaw * 180 / .pi, column.sectionY * 1000),
                "PARTIAL / HIDDEN UNKNOWN  KIND=\(detectionKind(column))",
                "SOURCE=\(column.source.rawValue.uppercased())  STATUS=\(column.isConfirmed ? "CONFIRMED" : "UNCONFIRMED")"
            ]
        }
        return [
            String(format: "%@  W=%.0f  D=%.0f  H=%@", locale: locale, column.label, column.width * 1000, column.depth * 1000, height),
            String(format: "CENTER X=%.0f Z=%.0f  YAW=%.1fdeg", locale: locale, column.center.x * 1000, column.center.z * 1000, column.yaw * 180 / .pi),
            String(format: "SECTION Y=%.0f (not base)", locale: locale, column.sectionY * 1000),
            "SOURCE=\(column.source.rawValue.uppercased())  STATUS=\(column.isConfirmed ? "CONFIRMED" : "UNCONFIRMED")"
                + (column.detection == nil ? "" : "  KIND=\(detectionKind(column))")
        ]
    }

    private static func detectionKind(_ column: RoomColumn) -> String {
        switch column.detection?.kind {
        case .wallAttached: return "WALL_ATTACHED"
        case .corner: return "CORNER"
        case .isolated: return "ISOLATED"
        case nil: return "RECTANGULAR"
        }
    }

    private static func layer(_ kind: FloorPlanDocument.Kind) -> String {
        switch kind {
        case .wall: return "WALLS"
        case .door: return "DOORS"
        case .window: return "WINDOWS"
        case .opening: return "OPENINGS"
        }
    }

    private static func tag(_ element: FloorPlanDocument.Element) -> String {
        element.label.split(separator: " ").last.map(String.init) ?? element.kind.prefix
    }

    private static func dimensions(_ element: FloorPlanDocument.Element) -> String {
        String(format: "%@  L=%.0f  H=%.0f", locale: Locale(identifier: "en_US_POSIX"),
               tag(element), Double(element.length) * 1000, Double(element.height) * 1000)
    }

    private static func worldPoint(_ point: Point, on element: FloorPlanDocument.Element) -> SIMD3<Double> {
        let world = doubleMatrix(element.transform) * SIMD4<Double>(point.x, point.y, 0, 1)
        return SIMD3<Double>(world.x, -world.z, world.y) * 1000
    }

    private static func doubleMatrix(_ matrix: simd_float4x4) -> simd_double4x4 {
        simd_double4x4((0..<4).map { SIMD4<Double>(matrix[$0]) })
    }

    private static func rectangle(_ element: FloorPlanDocument.Element) -> [Point] {
        let x = Double(element.length) / 2, y = Double(element.height) / 2
        return [Point(-x, -y), Point(x, -y), Point(x, y), Point(-x, y)]
    }

    private static func wallCutouts(document: FloorPlanDocument) -> [UUID: [Cutout]] {
        RoomPlanWallGeometry.hostedOpenings(in: document).mapValues { openings in
            openings.map { opening in
                let bounds = opening.clippedBounds
                return Cutout(minX: bounds.minX, maxX: bounds.maxX, minY: bounds.minY, maxY: bounds.maxY)
            }
        }
    }

    private static func drawPlan(_ element: FloorPlanDocument.Element, holes: [Cutout], writer: inout CADDXFWriter) {
        func planPoint(_ x: Double) -> SIMD3<Double> {
            let point = worldPoint(Point(x, 0), on: element)
            return SIMD3<Double>(point.x, point.y, 0)
        }
        let half = Double(element.length) / 2
        if element.kind == .wall {
            var cursor = -half
            for hole in holes.sorted(by: { $0.minX < $1.minX }) {
                if hole.minX > cursor { writer.line(planPoint(cursor), planPoint(hole.minX), layer: "WALLS") }
                cursor = max(cursor, hole.maxX)
            }
            if cursor < half { writer.line(planPoint(cursor), planPoint(half), layer: "WALLS") }
        } else {
            let a = planPoint(-half), b = planPoint(half)
            if element.kind == .window {
                let direction = simd_normalize(b - a)
                let offset = SIMD3<Double>(-direction.y, direction.x, 0) * 30
                writer.line(a + offset, b + offset, layer: "WINDOWS")
                writer.line(a - offset, b - offset, layer: "WINDOWS")
                writer.line(a + offset, a - offset, layer: "WINDOWS")
                writer.line(b + offset, b - offset, layer: "WINDOWS")
            } else {
                // Width marker only: RoomPlan does not supply a measured hinge/swing.
                writer.line(a, b, layer: layer(element.kind))
            }
        }
        let a = planPoint(-half), b = planPoint(half)
        var angle = atan2(b.y - a.y, b.x - a.x)
        if angle > .pi / 2 { angle -= .pi }
        if angle < -.pi / 2 { angle += .pi }
        let offset = SIMD3<Double>(-sin(angle), cos(angle), 0) * (element.kind == .wall ? 210 : -210)
        writer.text(tag(element), at: (a + b) / 2 + offset, height: 90, angle: angle * 180 / .pi)
    }

    private static func drawModel(_ element: FloorPlanDocument.Element, holes: [Cutout], writer: inout CADDXFWriter) throws {
        let outline = element.polygonCorners.count >= 3
            ? element.polygonCorners.map { Point(Double($0.x), Double($0.y)) } : rectangle(element)
        if element.kind != .opening {
            var faces = try triangulate(outline)
            if element.kind == .wall {
                for hole in holes { faces = faces.flatMap { subtract(hole, from: $0) } }
            }
            for face in faces {
                writer.face(face.map { worldPoint($0, on: element) }, layer: layer(element.kind))
            }
        }
        // Keep openings empty; their outline remains independently selectable.
        for index in outline.indices {
            writer.line(worldPoint(outline[index], on: element),
                        worldPoint(outline[(index + 1) % outline.count], on: element), layer: layer(element.kind))
        }
        writer.text(tag(element), at: worldPoint(.zero, on: element), height: 100)
    }

    private static func cross(_ a: Point, _ b: Point, _ c: Point) -> Double {
        (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
    }

    /// Ear clipping preserves nonuniform wall heights, including concave outlines.
    private static func triangulate(_ outline: [Point]) throws -> [[Point]] {
        var points: [Point] = []
        for point in outline where points.last.map({ simd_distance($0, point) > 1e-7 }) ?? true { points.append(point) }
        if points.count > 1, simd_distance(points[0], points.last!) < 1e-7 { points.removeLast() }
        var changed = true
        while changed && points.count > 3 {
            changed = false
            for index in points.indices {
                if abs(cross(points[(index + points.count - 1) % points.count], points[index], points[(index + 1) % points.count])) < 1e-10 {
                    points.remove(at: index); changed = true; break
                }
            }
        }
        guard points.count >= 3 else { throw ExportError.invalidGeometry }
        let area = points.indices.reduce(0.0) { $0 + cross(.zero, points[$1], points[($1 + 1) % points.count]) }
        guard abs(area) > 1e-10 else { throw ExportError.invalidGeometry }
        if area < 0 { points.reverse() }
        var result: [[Point]] = []
        while points.count > 3 {
            var foundEar = false
            for index in points.indices {
                let previous = (index + points.count - 1) % points.count, next = (index + 1) % points.count
                let a = points[previous], b = points[index], c = points[next]
                guard cross(a, b, c) > 1e-10 else { continue }
                let containsVertex = points.indices.filter { $0 != previous && $0 != index && $0 != next }.contains {
                    let p = points[$0]
                    return cross(a, b, p) >= -1e-10 && cross(b, c, p) >= -1e-10 && cross(c, a, p) >= -1e-10
                }
                if !containsVertex {
                    result.append([a, b, c]); points.remove(at: index); foundEar = true; break
                }
            }
            guard foundEar else { throw ExportError.invalidGeometry }
        }
        result.append(points)
        return result
    }

    /// Partition a convex polygon against each rectangle edge. Emit the outside
    /// portions and discard the final intersection; this also handles overlapping holes.
    private static func subtract(_ hole: Cutout, from polygon: [Point]) -> [[Point]] {
        var remaining = polygon
        var result: [[Point]] = []
        let edges: [(Int, Double, Bool)] = [(0, hole.minX, true), (0, hole.maxX, false),
                                          (1, hole.minY, true), (1, hole.maxY, false)]
        for (axis, value, greater) in edges {
            let outside = clip(remaining, axis: axis, value: value, greater: !greater)
            if outside.count >= 3 {
                for index in 1..<(outside.count - 1) where abs(cross(outside[0], outside[index], outside[index + 1])) > 1e-10 {
                    result.append([outside[0], outside[index], outside[index + 1]])
                }
            }
            remaining = clip(remaining, axis: axis, value: value, greater: greater)
            if remaining.isEmpty { break }
        }
        return result
    }

    private static func clip(_ polygon: [Point], axis: Int, value: Double, greater: Bool) -> [Point] {
        guard let last = polygon.last else { return [] }
        func distance(_ point: Point) -> Double { (point[axis] - value) * (greater ? 1 : -1) }
        var result: [Point] = [], previous = last, previousDistance = distance(last)
        for current in polygon {
            let currentDistance = distance(current)
            if (currentDistance >= 0) != (previousDistance >= 0) {
                result.append(previous + (current - previous) * (previousDistance / (previousDistance - currentDistance)))
            }
            if currentDistance >= 0 { result.append(current) }
            previous = current; previousDistance = currentDistance
        }
        return result
    }
}

/// Small ASCII DXF 2007 writer. Entities have unique handles and model-space owners;
/// geometry and annotations are native LINE/TEXT/3DFACE entities, never a raster underlay.
private struct CADDXFWriter {
    private typealias Tag = (Int, String)
    private var entities: [String] = []
    private var nextHandle = 0x100
    private(set) var minimum = SIMD3<Double>(repeating: .infinity)
    private(set) var maximum = SIMD3<Double>(repeating: -.infinity)

    private static func tags(_ values: [Tag]) -> String { values.map { "\($0.0)\n\($0.1)\n" }.joined() }
    private static func number(_ value: Double) -> String {
        String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), abs(value) < 0.0000005 ? 0 : value)
    }
    private static func point(_ point: SIMD3<Double>, offset: Int = 0) -> [Tag] {
        [(10 + offset, number(point.x)), (20 + offset, number(point.y)), (30 + offset, number(point.z))]
    }

    private mutating func entity(_ type: String, layer: String, subclass: String, values: [Tag], points: [SIMD3<Double>]) {
        let handle = String(nextHandle, radix: 16, uppercase: true)
        nextHandle += 1
        // Give 3D wall faces an explicit light color in external CAD viewers too;
        // keep 2D and outline entities using their contrasting layer colors.
        let surfaceColor: [Tag] = type == "3DFACE" && layer == "WALLS" ? [(420, String(0xD6DBE6))] : []
        entities.append(Self.tags([(0, type), (5, handle), (330, "20"), (100, "AcDbEntity"), (8, layer)]
                                  + surfaceColor + [(100, subclass)] + values))
        for point in points {
            minimum = simd_min(minimum, point); maximum = simd_max(maximum, point)
        }
    }

    mutating func line(_ a: SIMD3<Double>, _ b: SIMD3<Double>, layer: String) {
        guard simd_distance(a, b) > 0.0001 else { return }
        entity("LINE", layer: layer, subclass: "AcDbLine", values: Self.point(a) + Self.point(b, offset: 1), points: [a, b])
    }

    mutating func face(_ vertices: [SIMD3<Double>], layer: String) {
        guard vertices.count == 3 else { return }
        let values = (vertices + [vertices[2]]).enumerated().flatMap { Self.point($0.element, offset: $0.offset) }
        entity("3DFACE", layer: layer, subclass: "AcDbFace", values: values, points: vertices)
    }

    mutating func text(_ text: String, at position: SIMD3<Double>, height: Double, angle: Double = 0, centered: Bool = true) {
        // Conservative text extents keep the first viewport from cropping labels.
        let width = Double(text.count) * height * 0.8, radians = angle * .pi / 180
        let xAxis = SIMD3<Double>(cos(radians), sin(radians), 0)
        let yAxis = SIMD3<Double>(-sin(radians), cos(radians), 0)
        let origin = position - (centered ? xAxis * width / 2 + yAxis * height / 2 : .zero)
        let corners = [origin, origin + xAxis * width, origin + yAxis * height, origin + xAxis * width + yAxis * height]
        entity("TEXT", layer: "LABELS", subclass: "AcDbText",
               values: Self.point(position) + [(40, Self.number(height)), (1, text), (50, Self.number(angle)),
                                               (7, "Standard"), (72, centered ? "1" : "0")]
               + Self.point(position, offset: 1) + [(100, "AcDbText"), (73, centered ? "2" : "0")], points: corners)
    }

    func file() -> String {
        let t = Self.tags
        var output = t([(0, "SECTION"), (2, "HEADER"), (9, "$ACADVER"), (1, "AC1021"),
                        (9, "$HANDSEED"), (5, String(nextHandle, radix: 16, uppercase: true)),
                        (9, "$DWGCODEPAGE"), (3, "ANSI_1252"), (9, "$INSUNITS"), (70, "4"),
                        (9, "$MEASUREMENT"), (70, "1"), (9, "$LUNITS"), (70, "2"), (9, "$LUPREC"), (70, "1"),
                        (9, "$INSBASE")] + Self.point(.zero) + [(9, "$EXTMIN")] + Self.point(minimum)
                       + [(9, "$EXTMAX")] + Self.point(maximum) + [(0, "ENDSEC"), (0, "SECTION"), (2, "CLASSES")])
        for (name, cppName) in [("ACDBDICTIONARYWDFLT", "AcDbDictionaryWithDefault"),
                                ("ACDBPLACEHOLDER", "AcDbPlaceHolder"), ("LAYOUT", "AcDbLayout")] {
            output += t([(0, "CLASS"), (1, name), (2, cppName), (3, "ObjectDBX Classes"),
                         (90, "0"), (91, name == "LAYOUT" ? "2" : "1"), (280, "0"), (281, "0")])
        }
        output += t([(0, "ENDSEC"), (0, "SECTION"), (2, "TABLES")])
        func table(_ name: String, handle: String, count: Int) -> String {
            t([(0, "TABLE"), (2, name), (5, handle), (330, "0"), (100, "AcDbSymbolTable"), (70, String(count))])
        }
        func record(_ type: String, handle: String, owner: String, subclass: String, handleCode: Int = 5, values: [Tag]) -> String {
            t([(0, type), (handleCode, handle), (330, owner), (100, "AcDbSymbolTableRecord"), (100, subclass)] + values)
        }
        output += table("VPORT", handle: "5", count: 1)
        let center = (minimum + maximum) / 2
        let height = max(1000, max(maximum.y - minimum.y, (maximum.x - minimum.x) / 1.34)) * 1.3
        output += record("VPORT", handle: "15", owner: "5", subclass: "AcDbViewportTableRecord",
                         values: [(2, "*Active"), (70, "0"), (10, "0"), (20, "0"), (11, "1"), (21, "1"),
                                  (12, Self.number(center.x)), (22, Self.number(center.y)), (16, "0"), (26, "0"), (36, "1"),
                                  (40, Self.number(height)), (41, "1.34"), (42, "50"), (71, "0"), (72, "1000")])
        output += t([(0, "ENDTAB")]) + table("LTYPE", handle: "2", count: 3)
        for (handle, name) in [("10", "ByBlock"), ("11", "ByLayer"), ("12", "Continuous")] {
            output += record("LTYPE", handle: handle, owner: "2", subclass: "AcDbLinetypeTableRecord",
                             values: [(2, name), (70, "0"), (3, ""), (72, "65"), (73, "0"), (40, "0")])
        }
        let layers = [("0", 7), ("WALLS", 7), ("DOORS", 30), ("WINDOWS", 5), ("OPENINGS", 3), ("LABELS", 7), ("COLUMNS", 6), ("COLUMN_CENTERS", 6), ("COLUMN_REFERENCES", 8)]
        output += t([(0, "ENDTAB")]) + table("LAYER", handle: "1", count: layers.count)
        for (index, layer) in layers.enumerated() {
            output += record("LAYER", handle: String(0x30 + index, radix: 16, uppercase: true), owner: "1", subclass: "AcDbLayerTableRecord",
                             values: [(2, layer.0), (70, "0"), (62, String(layer.1)), (6, "Continuous"), (370, "-3"), (390, "47")])
        }
        output += t([(0, "ENDTAB")]) + table("STYLE", handle: "3", count: 1)
        output += record("STYLE", handle: "13", owner: "3", subclass: "AcDbTextStyleTableRecord",
                         values: [(2, "Standard"), (70, "0"), (40, "0"), (41, "1"), (50, "0"), (71, "0"), (42, "90"), (3, "txt"), (4, "")])
        output += t([(0, "ENDTAB")]) + table("VIEW", handle: "7", count: 0)
        output += t([(0, "ENDTAB")]) + table("UCS", handle: "8", count: 0)
        output += t([(0, "ENDTAB")]) + table("APPID", handle: "6", count: 1)
        output += record("APPID", handle: "14", owner: "6", subclass: "AcDbRegAppTableRecord", values: [(2, "ACAD"), (70, "0")])
        output += t([(0, "ENDTAB")]) + table("DIMSTYLE", handle: "9", count: 1) + t([(100, "AcDbDimStyleTable")])
        output += record("DIMSTYLE", handle: "16", owner: "9", subclass: "AcDbDimStyleTableRecord", handleCode: 105,
                         values: [(2, "Standard"), (70, "0"), (40, "1"), (41, "75"), (140, "90"), (147, "30"),
                                  (271, "2"), (272, "0"), (340, "13")])
        output += t([(0, "ENDTAB")])
        output += table("BLOCK_RECORD", handle: "4", count: 2)
        for (handle, name, layout) in [("20", "*Model_Space", "44"), ("21", "*Paper_Space", "45")] {
            output += record("BLOCK_RECORD", handle: handle, owner: "4", subclass: "AcDbBlockTableRecord",
                             values: [(2, name), (340, layout), (70, "0"), (280, "1"), (281, "0")])
        }
        output += t([(0, "ENDTAB"), (0, "ENDSEC"), (0, "SECTION"), (2, "BLOCKS")])
        for (owner, begin, end, name) in [("20", "22", "23", "*Model_Space"), ("21", "24", "25", "*Paper_Space")] {
            output += t([(0, "BLOCK"), (5, begin), (330, owner), (100, "AcDbEntity"), (8, "0"), (100, "AcDbBlockBegin"),
                         (2, name), (70, "0")] + Self.point(.zero) + [(3, name), (1, ""), (0, "ENDBLK"), (5, end), (330, owner),
                                                                    (100, "AcDbEntity"), (8, "0"), (100, "AcDbBlockEnd")])
        }
        output += t([(0, "ENDSEC"), (0, "SECTION"), (2, "ENTITIES")]) + entities.joined()
        // AutoCAD needs named-object dictionaries and both LAYOUT objects even
        // though readers such as ezdxf may silently create them on load.
        output += t([(0, "ENDSEC"), (0, "SECTION"), (2, "OBJECTS"),
                     (0, "DICTIONARY"), (5, "40"), (330, "0"), (100, "AcDbDictionary"), (281, "1"),
                     (3, "ACAD_GROUP"), (350, "41"), (3, "ACAD_LAYOUT"), (350, "42"), (3, "ACAD_PLOTSTYLENAME"), (350, "46"),
                     (0, "DICTIONARY"), (5, "41"), (330, "40"), (100, "AcDbDictionary"), (281, "1"),
                     (0, "DICTIONARY"), (5, "42"), (330, "40"), (100, "AcDbDictionary"), (281, "1"),
                     (3, "Model"), (350, "44"), (3, "Layout1"), (350, "45"),
                     (0, "ACDBDICTIONARYWDFLT"), (5, "46"), (330, "40"), (100, "AcDbDictionary"), (281, "1"),
                     (3, "Normal"), (350, "47"), (100, "AcDbDictionaryWithDefault"), (340, "47"),
                     (0, "ACDBPLACEHOLDER"), (5, "47"), (330, "46")])
        for (handle, name, block, tab) in [("44", "Model", "20", "0"), ("45", "Layout1", "21", "1")] {
            output += t([(0, "LAYOUT"), (5, handle), (330, "42"), (100, "AcDbPlotSettings"),
                         (1, ""), (4, "A3"), (6, ""), (40, "7.5"), (41, "20"), (42, "7.5"), (43, "20"),
                         (44, "420"), (45, "297"), (142, "1"), (143, "1"), (70, tab == "0" ? "1024" : "0"),
                         (72, "1"), (73, "0"), (74, "5"), (100, "AcDbLayout"), (1, name), (70, "1"), (71, tab),
                         (10, "0"), (20, "0"), (11, "420"), (21, "297")]
                        + Self.point(.zero, offset: 2) + Self.point(minimum, offset: 4) + Self.point(maximum, offset: 5)
                        + [(146, "0")] + Self.point(.zero, offset: 3) + Self.point(SIMD3<Double>(1, 0, 0), offset: 6)
                        + Self.point(SIMD3<Double>(0, 1, 0), offset: 7) + [(76, "1"), (330, block)])
        }
        output += t([(0, "ENDSEC"), (0, "EOF")])
        return output
    }
}
