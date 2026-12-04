import Foundation
import RoomPlan
import ZIPFoundation

/// Owns a private copy, so Files/iCloud access can end before the viewer opens.
final class ImportedScanFile {
    enum Content {
        case room(CapturedRoom, modelURL: URL?)
        case pointCloud(SavedScanGeometry, mesh: SavedScanGeometry?)
        case cad(SavedCADDocument)
        case model(URL)
    }
    let content: Content
    let sourceURL: URL
    let columnPayload: ColumnScanPayload?
    let inclinationReport: WallInclinationReport?
    private let folder: URL
    init(content: Content, sourceURL: URL, folder: URL, columnPayload: ColumnScanPayload? = nil, inclinationReport: WallInclinationReport? = nil) {
        self.content = content; self.sourceURL = sourceURL; self.folder = folder; self.columnPayload = columnPayload
        self.inclinationReport = inclinationReport
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
}

enum ScanFileImporter {
    enum ImportError: LocalizedError {
        case unsupported, invalidFile, oversized, ambiguousArchive
        var errorDescription: String? {
            switch self {
            case .unsupported: return "請選擇本 App 儲存的 ZIP、DXF、PLY、SCAN、JSON 或 USDZ 檔案。"
            case .invalidFile: return "檔案內容不完整、損壞或不是本 App 支援的掃描格式。"
            case .oversized: return "檔案過大，無法在裝置上開啟。請改用較小的掃描檔。"
            case .ambiguousArchive: return "ZIP 內有多份掃描資料，請先解壓縮，再選擇其中一份。"
            }
        }
    }
    static let supportedExtensions = ["zip", "dxf", "ply", "scan", "json", "usdz"]
    private static let maximumFileSize = 512 * 1024 * 1024

    static func open(_ url: URL) throws -> ImportedScanFile {
        guard supportedExtensions.contains(url.pathExtension.lowercased()) else { throw ImportError.unsupported }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maximumFileSize else { throw ImportError.oversized }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opened_scan_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let copy = folder.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.copyItem(at: url, to: copy)
            let content = try copy.pathExtension.lowercased() == "zip" ? readZIP(copy, folder: folder) : readFile(copy)
            let columnURL = folder.appendingPathComponent("payload").appendingPathComponent(ColumnScanPayload.filename)
            let columns = FileManager.default.fileExists(atPath: columnURL.path)
                ? try ColumnScanPayload.decode(limitedData(columnURL, limit: 16 * 1024 * 1024)) : nil
            let inclinationURL = folder.appendingPathComponent("payload").appendingPathComponent(WallInclinationReport.filename)
            let inclination = FileManager.default.fileExists(atPath: inclinationURL.path)
                ? try WallInclinationReport.decode(limitedData(inclinationURL, limit: 4 * 1024 * 1024)) : nil
            return ImportedScanFile(content: content, sourceURL: copy, folder: folder, columnPayload: columns, inclinationReport: inclination)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            if error is DecodingError || error is Archive.ArchiveError { throw ImportError.invalidFile }
            throw error
        }
    }

    private static func readFile(_ url: URL) throws -> ImportedScanFile.Content {
        switch url.pathExtension.lowercased() {
        case "ply": return .pointCloud(try ScanGeometryReader.ply(Data(contentsOf: url, options: .mappedIfSafe)), mesh: nil)
        case "scan": return .pointCloud(try ScanGeometryReader.legacyJSON(limitedData(url)), mesh: nil)
        case "json":
            let data = try limitedData(url)
            if let room = try? JSONDecoder().decode(CapturedRoom.self, from: data) {
                guard !FloorPlanDocument(room: room).elements.isEmpty else { throw ImportError.invalidFile }
                return .room(room, modelURL: nil)
            }
            return .pointCloud(try ScanGeometryReader.legacyJSON(data), mesh: nil)
        case "dxf": return .cad(try SavedCADDocument(data: limitedData(url, limit: 64 * 1024 * 1024)))
        case "usdz": return .model(url)
        default: throw ImportError.unsupported
        }
    }

    private static func limitedData(_ url: URL, limit: Int = 128 * 1024 * 1024) throws -> Data {
        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= limit else { throw ImportError.oversized }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    private static func readZIP(_ url: URL, folder: URL) throws -> ImportedScanFile.Content {
        let archive = try Archive(url: url, accessMode: .read)
        var entries: [Entry] = [], expandedSize: UInt64 = 0
        for entry in archive {
            let parts = entry.path.replacingOccurrences(of: "\\", with: "/").split(separator: "/")
            guard !entry.path.hasPrefix("/"), !parts.contains(".."), entry.type != .symlink else { throw ImportError.invalidFile }
            if entry.type == .file && !parts.contains("__MACOSX") {
                guard entry.uncompressedSize <= maximumFileSize else { throw ImportError.oversized }
                expandedSize += entry.uncompressedSize
                guard expandedSize <= 1024 * 1024 * 1024 else { throw ImportError.oversized }
                entries.append(entry)
            }
            guard entries.count <= 10_000 else { throw ImportError.oversized }
        }
        func named(_ names: [String]) throws -> Entry? {
            for name in names {
                let matches = entries.filter { ($0.path as NSString).lastPathComponent.lowercased() == name.lowercased() }
                guard matches.count <= 1 else { throw ImportError.ambiguousArchive }
                if let match = matches.first { return match }
            }
            return nil
        }
        func extract(_ entry: Entry, as filename: String? = nil) throws -> URL {
            // Flatten only selected payloads into our own directory, never trust ZIP paths.
            let destination = folder.appendingPathComponent("payload", isDirectory: true).appendingPathComponent(filename ?? (entry.path as NSString).lastPathComponent)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw ImportError.invalidFile }
            let handle = try FileHandle(forWritingTo: destination)
            defer { try? handle.close() }
            var written: UInt64 = 0
            let checksum = try archive.extract(entry) { chunk in
                written += UInt64(chunk.count)
                guard written <= entry.uncompressedSize, written <= maximumFileSize else { throw ImportError.oversized }
                try handle.write(contentsOf: chunk)
            }
            guard checksum == entry.checksum, written == entry.uncompressedSize else { throw ImportError.invalidFile }
            return destination
        }
        if let cloud = try named(["pointcloud.ply"]) {
            let geometry = try ScanGeometryReader.ply(Data(contentsOf: extract(cloud), options: .mappedIfSafe))
            let meshEntry = try named(["mesh.ply"])
            if let meshEntry, (meshEntry.path as NSString).deletingLastPathComponent != (cloud.path as NSString).deletingLastPathComponent {
                throw ImportError.ambiguousArchive
            }
            let mesh = try meshEntry.map { try ScanGeometryReader.ply(Data(contentsOf: extract($0), options: .mappedIfSafe)) }
            return .pointCloud(geometry, mesh: mesh)
        }
        if let json = try named(["room.json", "roomplan.json"]) {
            let room = try JSONDecoder().decode(CapturedRoom.self, from: limitedData(extract(json)))
            guard !FloorPlanDocument(room: room).elements.isEmpty else { throw ImportError.invalidFile }
            let modelEntry = try named(["room.usdz", "roomplan.usdz"])
            if let modelEntry, (modelEntry.path as NSString).deletingLastPathComponent != (json.path as NSString).deletingLastPathComponent {
                throw ImportError.ambiguousArchive
            }
            let model = try modelEntry.map { try extract($0) }
            if let columns = try named([ColumnScanPayload.filename]) {
                guard (columns.path as NSString).deletingLastPathComponent == (json.path as NSString).deletingLastPathComponent
                else { throw ImportError.ambiguousArchive }
                let extracted = try extract(columns, as: ColumnScanPayload.filename)
                _ = try ColumnScanPayload.decode(limitedData(extracted, limit: 16 * 1024 * 1024))
            }
            if let inclination = try named([WallInclinationReport.filename]) {
                guard (inclination.path as NSString).deletingLastPathComponent == (json.path as NSString).deletingLastPathComponent
                else { throw ImportError.ambiguousArchive }
                let extracted = try extract(inclination, as: WallInclinationReport.filename)
                _ = try WallInclinationReport.decode(limitedData(extracted, limit: 4 * 1024 * 1024))
            }
            return .room(room, modelURL: model)
        }
        if let cad = try named(["3D 結構模型.dxf", "room_3d.dxf", "2D 平面圖.dxf", "floorplan.dxf"]) {
            return try readFile(extract(cad))
        }
        let candidates = entries.filter { ["ply", "usdz", "dxf", "scan"].contains(($0.path as NSString).pathExtension.lowercased()) }
        guard candidates.count <= 1 else { throw ImportError.ambiguousArchive }
        guard let entry = candidates.first else { throw ImportError.unsupported }
        return try readFile(extract(entry))
    }
}
