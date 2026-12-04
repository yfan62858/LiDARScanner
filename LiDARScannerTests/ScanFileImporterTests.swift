import Foundation
import Testing
import RoomPlan
import SceneKit
import ZIPFoundation
@testable import LiDARScanner

struct ScanFileImporterTests {
    @Test func reopensBothExportedDXFsWithCorrectUnitsAndLabels() throws {
        for kind in ["dxf2d", "dxf3d"] {
            let url = try SavedScanPreviewFixtures.make(kind)
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            let file = try ScanFileImporter.open(url)
            guard case .cad(let drawing) = file.content else { Issue.record("Expected CAD"); return }
            #expect(drawing.is2D == (kind == "dxf2d"))
            #expect(!drawing.lines.isEmpty)
            #expect(drawing.texts.contains { $0.value == "W1" })
            #expect(drawing.lines.allSatisfy { abs($0.start.x) < 20 && abs($0.end.z) < 20 })
            if kind == "dxf3d" {
                #expect(!drawing.faces.isEmpty)
                #expect(drawing.faces.flatMap(\.vertices).contains { abs($0.y - 2.7) < 0.001 })
            } else {
                #expect(drawing.texts.contains { $0.value.contains("L=5000") })
                #expect(drawing.bounds.max.x > 4 && drawing.bounds.max.x < 10)
                #expect((drawing.bounds.min.x + drawing.bounds.max.x) / 2 > 0.5)
            }
        }
    }

    @Test @MainActor func reopensRoomPlanZIPAndJSONWithIdenticalComponentsAndDimensions() throws {
        let room = try SavedScanPreviewFixtures.room()
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let jsonURL = try RoomPlanExportManager.writeRoom(room, format: .json, folder: folder)
        let modelURL = try RoomPlanExportManager.writeRoom(room, format: .usdz, folder: folder)
        _ = try RoomPlanExportManager.writePDF(document: FloorPlanDocument(room: room), folder: folder)
        _ = try RoomPlanExportManager.writePNG(document: FloorPlanDocument(room: room), folder: folder)
        _ = try RoomPlanCADExporter.write(document: FloorPlanDocument(room: room), drawing: .model, folder: folder)
        _ = try RoomPlanCADExporter.write(document: FloorPlanDocument(room: room), drawing: .floorPlan, folder: folder)
        let zipURL = try RoomPlanExportManager.zip(folder: folder)
        defer { try? FileManager.default.removeItem(at: zipURL) }
        let archive = try Archive(url: zipURL, accessMode: .read)
        let names = Set(archive.filter { $0.type == .file }.map { ($0.path as NSString).lastPathComponent })
        #expect(Set(["room.json", "room.usdz", "floorplan.pdf", "floorplan.png", "3D 結構模型.dxf", "2D 平面圖.dxf"]).isSubset(of: names))
        for url in [jsonURL, zipURL] {
            let file = try ScanFileImporter.open(url)
            guard case .room(let reopened, let cachedModel) = file.content else { Issue.record("Expected RoomPlan"); return }
            if url.pathExtension == "zip" {
                let scene = try SCNScene(url: #require(cachedModel), options: nil)
                #expect(!scene.rootNode.childNodes.isEmpty)
            }
            // RoomPlan may regenerate the room-level UUID on decode. Surface
            // identities and their geometry are the persisted data we rely on.
            let before = FloorPlanDocument(room: room).elements, after = FloorPlanDocument(room: reopened).elements
            #expect(before.map(\.id) == after.map(\.id))
            #expect(before.map(\.length) == after.map(\.length))
            #expect(before.map(\.height) == after.map(\.height))
            #expect(before.map(\.start) == after.map(\.start))
            #expect(before.map(\.end) == after.map(\.end))
            #expect(after.count == 7)
        }
        let modelFile = try ScanFileImporter.open(modelURL)
        guard case .model(let copiedModel) = modelFile.content else { Issue.record("Expected USDZ"); return }
        #expect(try SCNScene(url: copiedModel, options: nil).rootNode.childNodes.count > 0)
    }

    @Test func reopensExportedPointCloudZIPIncludingMeshAndRGB() throws {
        let url = try SavedScanPreviewFixtures.make("cloud-zip")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.deletingPathExtension())
        }
        let file = try ScanFileImporter.open(url)
        guard case .pointCloud(let cloud, let mesh) = file.content else { Issue.record("Expected point cloud"); return }
        #expect(cloud.points.count == 4)
        #expect(cloud.points[1].x == 2)
        #expect(cloud.colors[0].x == 1 && cloud.colors[0].y == 0)
        #expect(mesh?.triangles == [0, 1, 2, 0, 2, 3])
        #expect(mesh?.points.count == 4)
    }

    @Test func standalonePLYAndLegacyJSONRoundTripAndRetainPrivateCopy() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let points = [SCNVector3(1, 2, -3), SCNVector3(0.5, 0, 1)], colors = [SCNVector3(1, 0, 0), SCNVector3(0, 0, 1)]
        let plyURL = folder.appendingPathComponent("舊的點雲.ply")
        _ = try #require(ScanDataManager.shared.saveAsBinaryPLY(points: points, colors: colors, to: plyURL))
        let bytes = try Data(contentsOf: plyURL), end = try #require(bytes.range(of: Data("end_header\n".utf8)))
        let header = try #require(String(data: bytes[..<end.upperBound], encoding: .utf8))
            .replacingOccurrences(of: "uchar red", with: "uchar r")
            .replacingOccurrences(of: "uchar green", with: "uchar g")
            .replacingOccurrences(of: "uchar blue", with: "uchar b")
            .replacingOccurrences(of: "end_header", with: "property float opacity\nproperty float scale\nend_header")
        var legacyPLY = Data(header.utf8)
        for index in points.indices {
            let offset = end.upperBound + index * 15
            legacyPLY.append(bytes[offset..<(offset + 15)])
            for value: Float in [1, 0.015] {
                var bits = value.bitPattern.littleEndian
                withUnsafeBytes(of: &bits) { legacyPLY.append(contentsOf: $0) }
            }
        }
        let legacyPLYURL = folder.appendingPathComponent("舊版23位元組點雲.ply")
        try legacyPLY.write(to: legacyPLYURL)
        let jsonURL = folder.appendingPathComponent("舊的掃描.scan")
        try JSONEncoder().encode(PointCloudData(points: [[1, 2, -3], [0.5, 0, 1]], colors: [[1, 0, 0], [0, 0, 1]])).write(to: jsonURL)
        for url in [plyURL, legacyPLYURL, jsonURL] {
            var file: ImportedScanFile? = try ScanFileImporter.open(url)
            let copy = try #require(file?.sourceURL)
            try FileManager.default.removeItem(at: url)
            #expect(FileManager.default.fileExists(atPath: copy.path))
            guard case .pointCloud(let cloud, _) = try #require(file?.content) else { Issue.record("Expected point cloud"); return }
            #expect(cloud.points.count == 2)
            #expect(cloud.points[0].z == -3 && cloud.colors[1].z == 1)
            file = nil
            #expect(!FileManager.default.fileExists(atPath: copy.path))
        }
    }

    @Test func corruptOrTruncatedFilesFailInsteadOfPartiallyLoadingOrCrashing() throws {
        let invalidLegacy = Data(#"{"points":[[1,2]],"colors":[[1,0,0]]}"#.utf8)
        #expect(throws: (any Error).self) { try ScanGeometryReader.legacyJSON(invalidLegacy) }
        let header = "ply\nformat binary_little_endian 1.0\nelement vertex 10\nproperty float x\nproperty float y\nproperty float z\nend_header\n"
        #expect(throws: (any Error).self) { try ScanGeometryReader.ply(Data(header.utf8)) }
        let badZIP = try SavedScanPreviewFixtures.make("corrupt")
        defer { try? FileManager.default.removeItem(at: badZIP.deletingLastPathComponent()) }
        #expect(throws: (any Error).self) { try ScanFileImporter.open(badZIP) }
    }

    @Test func unsafeZIPPathsAreRejectedAndDoNotEscapeImportFolder() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("unsafe.zip")
        let archive = try Archive(url: url, accessMode: .create)
        let data = Data("bad".utf8)
        try archive.addEntry(with: "../escaped.scan", type: .file, uncompressedSize: Int64(data.count)) { position, size in
            data.subdata(in: Int(position)..<min(Int(position) + size, data.count))
        }
        #expect(throws: (any Error).self) { try ScanFileImporter.open(url) }
        #expect(!FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().appendingPathComponent("escaped.scan").path))
    }
}
