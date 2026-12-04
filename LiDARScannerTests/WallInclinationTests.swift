import Foundation
import Testing
import PDFKit
import ZIPFoundation
import simd
@testable import LiDARScanner

struct WallInclinationTests {
    private func wall(_ report: WallInclinationReport, _ label: String) throws -> WallInclinationMeasurement {
        try #require(report.walls.first { $0.label == "牆 " + label })
    }
    @Test func measuresMeshTiltRatherThanParametricWallTransformAndRetainsActualSpan() throws {
        let report = WallInclinationPreview.report
        let vertical = try wall(report, "W1"), tilted = try wall(report, "W2"), absent = try wall(report, "W3")
        #expect(abs(try #require(vertical.tiltDegrees)) < 0.02)
        #expect(abs(try #require(tilted.tiltDegrees) - 1.5) < 0.02)
        #expect(abs(try #require(report.floorAngle(for: tilted)) - 88.5) < 0.02)
        #expect(tilted.heightSpanMeters! > 2.2 && tilted.heightSpanMeters! < 2.7)
        let shift = try #require(tilted.horizontalOffset)
        #expect(abs(hypot(shift.x, shift.z) - tilted.heightSpanMeters! * tan(1.5 * .pi / 180)) < 0.0001)
        #expect(absent.status == .insufficient && absent.tiltDegrees == nil)
        #expect(report.isSynthetic)
    }
    @Test func slopedFloorDoesNotTurnAVerticalWallIntoAGravityTilt() throws {
        let report = WallInclinationAnalyzer.analyze(document: WallInclinationPreview.document,
            triangles: WallInclinationPreview.triangles(tilt: 0, floorSlope: 3))
        let value = try wall(report, "W1")
        #expect(abs(try #require(value.tiltDegrees)) < 0.02)
        #expect(abs(try #require(report.floorSlopeDegrees) - 3) < 0.02)
        #expect(abs(try #require(report.floorAngle(for: value)) - 87) < 0.02)
    }
    @Test func missingFloorAndInsufficientVerticalSpanNeverBecomeNinetyOrZeroDefaults() throws {
        let noFloor = WallInclinationAnalyzer.analyze(document: WallInclinationPreview.document,
            triangles: WallInclinationPreview.triangles(includeFloor: false))
        #expect(noFloor.floor == nil)
        #expect(try wall(noFloor, "W2").tiltDegrees != nil)
        #expect(noFloor.floorAngle(for: try wall(noFloor, "W2")) == nil)
        let short = WallInclinationAnalyzer.analyze(document: WallInclinationPreview.document,
            triangles: WallInclinationPreview.triangles(shortHeight: true))
        #expect(short.walls.allSatisfy { $0.tiltDegrees == nil })
        #expect(short.walls.contains { $0.reason.contains("跨度") })
    }
    @Test func rejectsInvalidGeometryAndUnreliableGravityOrTracking() {
        let invalid: [[SIMD3<Float>]] = [[SIMD3(.nan, 0, 0), .zero, SIMD3(1, 1, 1)],
                                       [.zero, SIMD3(0, 1, 0), SIMD3(0, 2, 0)]]
        let noData = WallInclinationAnalyzer.analyze(document: WallInclinationPreview.document, triangles: invalid)
        #expect(noData.walls.allSatisfy { $0.plane == nil && $0.tiltDegrees == nil })
        for (gravity, tracking) in [(false, true), (true, false)] {
            let report = WallInclinationAnalyzer.analyze(document: WallInclinationPreview.document,
                triangles: WallInclinationPreview.triangles(), gravityAligned: gravity, trackingWasNormal: tracking)
            #expect(report.floor == nil)
            #expect(report.walls.allSatisfy { $0.status == .insufficient })
        }
    }
    @Test func planeFitToleratesNoiseAndNormalWindingWithoutSnappingToVertical() throws {
        let triangles = WallInclinationPreview.triangles(tilt: -2, noise: 0.002)
        let reversed = triangles.map { Array($0.reversed()) }
        let a = WallInclinationAnalyzer.analyze(document: WallInclinationPreview.document, triangles: triangles)
        let b = WallInclinationAnalyzer.analyze(document: WallInclinationPreview.document, triangles: reversed)
        let wa = try wall(a, "W2"), wb = try wall(b, "W2")
        #expect(abs(try #require(wa.tiltDegrees) - 2) < 0.05)
        #expect(abs(try #require(wa.tiltDegrees) - #require(wb.tiltDegrees)) < 0.02)
        #expect(wa.plane!.rmseMeters > 0.0005 && wa.plane!.rmseMeters < 0.004)
        #expect(wa.horizontalOffset!.z < 0)
    }
    @Test func schemaValidationRejectsInvalidPlaneAndPreservesSourceWarnings() throws {
        let report = WallInclinationAnalyzer.analyze(document: WallInclinationPreview.document,
            triangles: WallInclinationPreview.triangles(), planeDetectionWasEnabled: true, samplingWasLimited: true)
        let decoded = try WallInclinationReport.decode(report.encoded())
        #expect(decoded == report)
        #expect(decoded.sourceNote.contains("平滑") && decoded.sourceNote.contains("限制取樣"))
        var bad = report; bad.version = 999
        #expect(throws: WallInclinationReport.ReportError.self) { try bad.encoded() }
        bad = report; bad.walls[0].plane?.normal.x = .nan
        #expect(throws: WallInclinationReport.ReportError.self) { try bad.encoded() }
    }
    @Test func excludesFurnitureBoxesInsteadOfMeasuringAParallelCabinetFront() throws {
        var triangles = WallInclinationPreview.triangles()
        for x in 0..<60 { for y in 0..<48 {
            func point(_ i: Int, _ j: Int) -> SIMD3<Float> {
                SIMD3(-2.2 + Float(i) / 60 * 4.4, 0.1 + Float(j) / 48 * 2.5, 2.2)
            }
            let a = point(x, y), b = point(x + 1, y), c = point(x + 1, y + 1), d = point(x, y + 1)
            triangles += [[a, b, c], [a, c, d]]
        } }
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(0, 1.35, 2.2, 1)
        let mask = try #require(InclinationOcclusion(transform: transform, dimensions: SIMD3(4.5, 3, 0.12)))
        let report = WallInclinationAnalyzer.analyze(document: WallInclinationPreview.document, triangles: triangles, occlusions: [mask])
        #expect(abs(try #require(wall(report, "W2").tiltDegrees) - 1.5) < 0.03)
        #expect(report.excludedObjectCount == 1)
    }
    @Test @MainActor func fullRoomZIPReopensInclinationAndExportsReadableBlankUnavailableValues() throws {
        let report = WallInclinationPreview.report, document = WallInclinationPreview.document
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try RoomPlanExportManager.writeRoom(SavedScanPreviewFixtures.room(document: document), format: .json, folder: folder)
        _ = try WallInclinationExporter.write(report, folder: folder)
        let zip = try RoomPlanExportManager.zip(folder: folder)
        defer { try? FileManager.default.removeItem(at: zip) }
        let reopened = try ScanFileImporter.open(zip)
        #expect(reopened.inclinationReport == report)
        let csv = try String(contentsOf: folder.appendingPathComponent("wall_inclination.csv"), encoding: .utf8)
        #expect(csv.contains("\"牆 W3\",\"insufficient\",\"\",\"\""))
        let pdf = try #require(PDFDocument(url: folder.appendingPathComponent("wall_inclination.pdf")))
        #expect(pdf.pageCount == 1)
        #expect(pdf.string?.contains("合成範例") == true)
        #expect(pdf.string?.contains("RMSE") == true)
    }
    @Test @MainActor func retainsClearlyLabeledSyntheticArtifactsForReview() throws {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WallInclinationDemo", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try RoomPlanExportManager.writeRoom(SavedScanPreviewFixtures.room(document: WallInclinationPreview.document), format: .json, folder: folder)
        _ = try WallInclinationExporter.write(WallInclinationPreview.report, folder: folder)
        try "合成範例，非實測、不代表裝置精度。W1垂直、W2傾斜1.5°、W3缺資料；結果由Mesh平面擬合算出。"
            .write(to: folder.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)
        let zip = folder.appendingPathExtension("zip")
        if FileManager.default.fileExists(atPath: zip.path) { try FileManager.default.removeItem(at: zip) }
        _ = try RoomPlanExportManager.zip(folder: folder)
        print("Inclination demo: \(folder.path)")
    }
}
