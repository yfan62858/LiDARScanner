import Foundation
import Testing
import PDFKit
import simd
@testable import LiDARScanner

struct ColumnExportTests {
    private struct Entity {
        var type: String
        var tags: [(Int, String)]
        func value(_ code: Int) -> String? { tags.first { $0.0 == code }?.1 }
        var layer: String { value(8) ?? "0" }
        func point(_ offset: Int = 0) -> SIMD3<Double> {
            SIMD3(Double(value(10 + offset) ?? "0") ?? 0, Double(value(20 + offset) ?? "0") ?? 0,
                  Double(value(30 + offset) ?? "0") ?? 0)
        }
    }

    private func entities(_ url: URL) throws -> [Entity] {
        let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
        var result: [Entity] = [], current: [(Int, String)] = []
        var reading = false
        for index in stride(from: 0, to: lines.count - 1, by: 2) {
            let code = try #require(Int(lines[index])), value = lines[index + 1]
            if code == 2 && value == "ENTITIES" { reading = true; continue }
            guard reading else { continue }
            if code == 0 {
                if let first = current.first { result.append(Entity(type: first.1, tags: Array(current.dropFirst()))) }
                current = []
                if value == "ENDSEC" { break }
            }
            current.append((code, value))
        }
        return result
    }

    private func column(number: Int = 1, x: Double = 2, z: Double = 3, yaw: Double = 0,
                        height: Double? = nil, confirmed: Bool = false) -> RoomColumn {
        RoomColumn(number: number, center: ColumnPlanPoint(x: x, z: z), width: 0.6, depth: 0.4,
                   yaw: yaw, sectionY: 1.25, height: height, source: .manual, isConfirmed: confirmed)
    }

    private func partialColumn(kind: RoomColumn.Detection.Kind = .wallAttached) -> RoomColumn {
        var value = RoomColumn(number: 1, center: ColumnPlanPoint(x: 2, z: 3), width: 0.6, depth: 0.4,
                               sectionY: 1.25, source: .roomPlan)
        var points = [ColumnPlanPoint(x: 1.7, z: 2.8), ColumnPlanPoint(x: 1.7, z: 3.2),
                      ColumnPlanPoint(x: 2.3, z: 3.2), ColumnPlanPoint(x: 2.3, z: 2.8)]
        if kind == .corner { points.removeFirst() }
        value.detection = RoomColumn.Detection(kind: kind, key: "observed-\(kind.rawValue)-fixture", visibleOutline: points,
                                               supportingWallIDs: [UUID(uuidString: "872A6DC8-46BE-442A-A166-AF1C5122B101")!], isPartial: true)
        return value
    }

    private func csvRows(_ url: URL) throws -> [[String: String]] {
        // Test fixtures contain no quoted delimiters; inspect columns by their
        // exported names rather than coupling assertions to field positions.
        let rows = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\r\n")
            .filter { !$0.isEmpty }.map { $0.components(separatedBy: ",") }
        let header = try #require(rows.first)
        return rows.dropFirst().map { values in
            #expect(values.count == header.count)
            return Dictionary(uniqueKeysWithValues: zip(header, values))
        }
    }

    @Test func rotatedColumnExportsAClosedMillimeterSectionWithIndependentCenterLayer() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var document = FloorPlanDocument(elements: [])
        document.columns = [column(yaw: .pi / 2)]
        let url = try RoomPlanCADExporter.write(document: document, drawing: .floorPlan, folder: folder)
        let content = try String(contentsOf: url, encoding: .utf8)
        #expect(content.contains("$INSUNITS\n70\n4\n"))
        let drawing = try entities(url)
        let outline = drawing.filter { $0.type == "LINE" && $0.layer == "COLUMNS" }
        #expect(outline.count == 4)
        let vertices = outline.map { $0.point() }
        #expect(abs(try #require(vertices.map(\.x).min()) - 1800) < 0.001)
        #expect(abs(try #require(vertices.map(\.x).max()) - 2200) < 0.001)
        #expect(abs(try #require(vertices.map(\.y).min()) + 3300) < 0.001)
        #expect(abs(try #require(vertices.map(\.y).max()) + 2700) < 0.001)
        #expect(vertices.allSatisfy { $0.z == 0 })
        #expect(abs(outline.reduce(0) { $0 + simd_distance($1.point(), $1.point(1)) } - 2000) < 0.001)
        for index in outline.indices {
            #expect(simd_distance(outline[index].point(1), outline[(index + 1) % outline.count].point()) < 0.001)
        }
        #expect(drawing.filter { $0.type == "LINE" && $0.layer == "COLUMN_CENTERS" }.count == 2)
        #expect(!drawing.contains { $0.layer == "COLUMN_REFERENCES" })
        #expect(drawing.contains { $0.type == "TEXT" && $0.value(1) == "C1  W=600  D=400  H=UNKNOWN" })
        #expect(drawing.contains { $0.value(1) == "SOURCE=MANUAL  STATUS=UNCONFIRMED" })
    }

    @Test func modelKeepsColumnAtItsMeasuredSectionWithoutInventingColumnBaseOrHeight() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for height in [nil, 3.0] as [Double?] {
            var document = FloorPlanDocument(elements: [])
            document.columns = [column(height: height)]
            let drawing = try entities(RoomPlanCADExporter.write(document: document, drawing: .model, folder: folder))
            let outline = drawing.filter { $0.layer == "COLUMNS" }
            #expect(outline.count == 4)
            #expect(outline.allSatisfy { $0.type == "LINE" && $0.point().z == 1250 && $0.point(1).z == 1250 })
            #expect(!drawing.contains { $0.type == "3DFACE" })
            #expect(drawing.contains { $0.value(1)?.contains("No height extrusion") == true })
        }
    }

    @Test func sidecarAndCSVRetainProvenanceUnknownHeightAndHorizontalClearances() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = column(confirmed: true), b = column(number: 2, x: 4)
        let payload = ColumnScanPayload(sectionY: 1.25, sectionPoints: [ColumnPlanPoint(x: 1.7, z: 3)], columns: [b, a])
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(3, 1.5, 0, 1)
        let wall = try #require(FloorPlanDocument.Element(id: UUID(), kind: .wall, index: 1, length: 6, height: 3, transform: transform))
        var document = FloorPlanDocument(elements: [wall])
        document.columns = [a, b]
        try RoomPlanExportManager.writeColumnFiles(payload: payload, folder: folder, document: document)
        let restored = try ColumnScanPayload.decode(Data(contentsOf: folder.appendingPathComponent("columns.json")))
        #expect(restored.columns == payload.columns)
        #expect(restored.sectionPoints == payload.sectionPoints)
        let csv = try String(contentsOf: folder.appendingPathComponent("columns.csv"), encoding: .utf8)
        #expect(csv.contains("C1,2.000000,3.000000,0.600000,0.400000,0.000000,1.250000,,manual,true\r\n"))
        #expect(csv.contains("C2,4.000000,3.000000,0.600000,0.400000,0.000000,1.250000,,manual,false\r\n"))
        let distances = try String(contentsOf: folder.appendingPathComponent("column_distances.csv"), encoding: .utf8)
        #expect(distances.contains("C1,C2,2.000000,1.400000,false,false\r\n"))
        let wallCSV = try String(contentsOf: folder.appendingPathComponent("column_wall_clearances.csv"), encoding: .utf8)
        #expect(wallCSV.contains("C1,W1,2.800000,false,true\r\n"))
    }

    @Test @MainActor func PDFIncludesAllColumnDimensionsWithUnknownHeightAndConfirmationStatus() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var document = FloorPlanDocument(elements: [])
        document.columns = (1...9).map { column(number: $0, x: Double($0), confirmed: $0 == 1) }
        let pdf = try #require(PDFDocument(url: RoomPlanExportManager.writePDF(document: document, folder: folder)))
        #expect(pdf.pageCount == 3)
        let text = try #require(pdf.string)
        #expect(text.contains("C1"))
        #expect(text.contains("0.600"))
        #expect(text.contains("0.400"))
        #expect(text.contains("未量測"))
        #expect(text.contains("待確認"))
        #expect(pdf.page(at: 2)?.string?.contains("C9") == true)
    }

    @Test func rejectsInvalidAndDuplicateColumnsBeforeWritingCAD() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var document = FloorPlanDocument(elements: [])
        var invalid = column()
        invalid.width = .nan
        document.columns = [invalid]
        #expect(throws: RoomPlanCADExporter.ExportError.self) {
            try RoomPlanCADExporter.write(document: document, drawing: .floorPlan, folder: folder)
        }
        document.columns = [column(), column()]
        #expect(throws: RoomPlanCADExporter.ExportError.self) {
            try RoomPlanCADExporter.write(document: document, drawing: .floorPlan, folder: folder)
        }
    }

    @Test func partialCADContainsOnlyObservedOpenEdgesAndAReferenceMarker() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for kind in [RoomColumn.Detection.Kind.wallAttached, .corner] {
            let column = partialColumn(kind: kind)
            var document = FloorPlanDocument(elements: [])
            document.columns = [column]
            for projection in [RoomPlanCADExporter.Drawing.floorPlan, .model] {
                let drawing = try entities(RoomPlanCADExporter.write(document: document, drawing: projection, folder: folder))
                let outline = drawing.filter { $0.type == "LINE" && $0.layer == "COLUMNS" }
                #expect(outline.count == column.visibleOutline.count - 1)
                let elevation = projection == .model ? 1250.0 : 0
                for (index, edge) in outline.enumerated() {
                    let a = column.visibleOutline[index], b = column.visibleOutline[index + 1]
                    #expect(simd_distance(edge.point(), SIMD3(a.x * 1000, -a.z * 1000, elevation)) < 0.001)
                    #expect(simd_distance(edge.point(1), SIMD3(b.x * 1000, -b.z * 1000, elevation)) < 0.001)
                }
                #expect(!drawing.contains { $0.layer == "COLUMN_CENTERS" })
                #expect(!drawing.contains { $0.layer == "COLUMN_INFERRED" })
                #expect(drawing.filter { $0.type == "LINE" && $0.layer == "COLUMN_REFERENCES" }.count == 2)
                #expect(!drawing.contains { $0.type == "3DFACE" })
                #expect(drawing.contains { $0.value(1)?.contains("Hidden sides UNKNOWN") == true })
                if projection == .floorPlan {
                    #expect(drawing.contains { $0.value(1) == "C1  EXPOSED W=600  D=400  H=UNKNOWN" })
                    #expect(drawing.contains { $0.value(1) == "REFERENCE CENTER X=2000 Z=3000" })
                    #expect(drawing.contains { $0.value(1)?.contains("PARTIAL / HIDDEN UNKNOWN  KIND=") == true })
                    #expect(drawing.contains { $0.value(1) == "SOURCE=ROOMPLAN  STATUS=UNCONFIRMED" })
                }
            }
        }
    }

    @Test func partialSidecarPreservesDetectionMetadataAndRejectsLegacyVersionDowngrade() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let column = partialColumn()
        var payload = ColumnScanPayload(sectionY: 1.25, sectionPoints: column.visibleOutline, columns: [column])
        payload.automaticDetectionVersion = 1
        payload.automaticDetectionMessage = "找到靠牆柱的外露輪廓；背面未觀測"
        payload.suppressedDetectionKeys = ["dismissed-detection-fixture"]
        payload.samplingNote = "合成範例，非實測"
        try RoomPlanExportManager.writeColumnFiles(payload: payload, folder: folder)
        let restored = try ColumnScanPayload.decode(Data(contentsOf: folder.appendingPathComponent(ColumnScanPayload.filename)))
        #expect(restored.version == 2)
        #expect(restored.columns == payload.columns)
        #expect(restored.columns[0].source == .roomPlan)
        #expect(restored.columns[0].isPartial)
        #expect(restored.columns[0].detection == column.detection)
        #expect(restored.automaticDetectionVersion == payload.automaticDetectionVersion)
        #expect(restored.automaticDetectionMessage == payload.automaticDetectionMessage)
        #expect(restored.suppressedDetectionKeys == payload.suppressedDetectionKeys)
        #expect(restored.samplingNote == payload.samplingNote)
        payload.version = 1
        #expect(throws: ColumnScanPayload.PayloadError.self) { try payload.encoded() }
    }

    @Test func partialCSVLeavesUnknownColumnCentersAndFullSectionDimensionsBlank() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = partialColumn(), b = column(number: 2, x: 4)
        let payload = ColumnScanPayload(sectionY: 1.25, columns: [a, b])
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(3, 1.5, 0, 1)
        let wall = try #require(FloorPlanDocument.Element(id: UUID(), kind: .wall, index: 1, length: 6, height: 3, transform: transform))
        var document = FloorPlanDocument(elements: [wall])
        document.columns = payload.columns
        try RoomPlanExportManager.writeColumnFiles(payload: payload, folder: folder, document: document)
        let schedule = try csvRows(folder.appendingPathComponent("columns.csv"))
        let partial = try #require(schedule.first { $0["column"] == "C1" })
        for field in ["center_x_m", "center_z_m", "width_m", "depth_m", "height_m"] { #expect(partial[field] == "") }
        #expect(partial["reference_center_x_m"] == "2.000000")
        #expect(partial["reference_center_z_m"] == "3.000000")
        #expect(partial["exposed_width_m"] == "0.600000")
        #expect(partial["exposed_depth_m"] == "0.400000")
        #expect(partial["geometry_scope"] == "observed_partial_hidden_unknown")
        #expect(partial["kind"] == "wallAttached")
        #expect(partial["source"] == "roomPlan")
        #expect(partial["detection_key"] == a.detection?.key)
        #expect(partial["supporting_wall_ids"] == a.detection?.supportingWallIDs[0].uuidString)
        let complete = try #require(schedule.first { $0["column"] == "C2" })
        #expect(complete["center_x_m"] == "4.000000")
        #expect(complete["width_m"] == "0.600000")
        #expect(complete["reference_center_x_m"] == "")
        let pair = try #require(csvRows(folder.appendingPathComponent("column_distances.csv")).first)
        for field in ["horizontal_center_distance_m", "shortest_footprint_clearance_m", "contact_or_overlap"] { #expect(pair[field] == "") }
        #expect(pair["reference_center_distance_m"] == "2.000000")
        #expect(pair["shortest_observed_outline_clearance_m"] == "1.400000")
        #expect(pair["geometry_scope_a"] == "observed_partial_hidden_unknown")
        #expect(pair["geometry_scope_b"] == "complete_rectangle")
        let wallRow = try #require(csvRows(folder.appendingPathComponent("column_wall_clearances.csv")).first)
        #expect(wallRow["shortest_horizontal_clearance_to_wall_line_m"] == "")
        #expect(wallRow["shortest_observed_outline_clearance_to_wall_line_m"] == "2.800000")
    }

    @Test @MainActor func partialPDFLabelsExposedRangeReferenceCenterAndUnobservedBack() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var document = FloorPlanDocument(elements: [])
        document.columns = [partialColumn()]
        let pdf = try #require(PDFDocument(url: RoomPlanExportManager.writePDF(document: document, folder: folder)))
        let text = try #require(pdf.page(at: 1)?.string)
        #expect(text.contains("外露範圍"))
        #expect(text.contains("參考中心"))
        #expect(text.contains("背面未觀測"))
        #expect(text.contains("完整斷面及柱心未知"))
        #expect(text.contains("RoomPlan 自動辨識"))
        #expect(text.contains("待確認"))
    }
}
