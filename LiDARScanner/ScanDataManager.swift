import Foundation
import SceneKit
import ZIPFoundation

// MARK: - 舊版 .scan JSON 資料結構
struct PointCloudData: Codable {
    let points: [[Float]]
    let colors: [[Float]]
}

// MARK: - 點雲儲存 / 讀取 / ZIP
class ScanDataManager {
    static let shared = ScanDataManager()
    private init() {}

    // MARK: - 舊版 JSON Save / Load
    func saveScan(points: [SCNVector3], colors: [SCNVector3], filename: String) -> URL? {
        let pArray = points.map { [$0.x, $0.y, $0.z] }
        let cArray = colors.map { [$0.x, $0.y, $0.z] }
        let scanData = PointCloudData(points: pArray, colors: cArray)

        do {
            let data = try JSONEncoder().encode(scanData)
            let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let fileURL = folder.appendingPathComponent("\(filename).scan")
            try data.write(to: fileURL)
            return fileURL
        } catch {
            print("❌ JSON 儲存失敗: \(error)")
            return nil
        }
    }

    func loadScan(from url: URL) -> (points: [SCNVector3], colors: [SCNVector3])? {
        do {
            let data = try Data(contentsOf: url)
            let decoded = try JSONDecoder().decode(PointCloudData.self, from: data)
            let pts = decoded.points.map { SCNVector3($0[0], $0[1], $0[2]) }
            let cls = decoded.colors.map { SCNVector3($0[0], $0[1], $0[2]) }
            return (pts, cls)
        } catch {
            print("❌ JSON 讀取失敗: \(error)")
            return nil
        }
    }

    // MARK: - PLY Save
    /// 儲存普通彩色點雲 PLY。
    /// 注意：這裡刻意移除假的 opacity / scale，避免桌面端誤判為 Gaussian Splat PLY。
    func saveAsBinaryPLY(points: [SCNVector3], colors: [SCNVector3], filename: String) -> URL? {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let fileURL = folder.appendingPathComponent("\(filename).ply")
        return saveAsBinaryPLY(points: points, colors: colors, to: fileURL)
    }

    /// 指定輸出 URL 的普通彩色點雲 PLY。
    func saveAsBinaryPLY(points: [SCNVector3], colors: [SCNVector3], to fileURL: URL) -> URL? {
        guard points.count == colors.count else {
            print("❌ PLY 儲存失敗: points/colors 數量不一致")
            return nil
        }

        var header = "ply\n"
        header += "format binary_little_endian 1.0\n"
        header += "element vertex \(points.count)\n"
        header += "property float x\n"
        header += "property float y\n"
        header += "property float z\n"
        header += "property uchar red\n"
        header += "property uchar green\n"
        header += "property uchar blue\n"
        header += "end_header\n"

        guard let headerData = header.data(using: .utf8) else { return nil }
        var bodyData = Data()
        bodyData.reserveCapacity(points.count * 15)

        for i in 0..<points.count {
            let p = points[i]
            let c = colors[i]

            var x = Float32(p.x)
            var y = Float32(p.y)
            var z = Float32(p.z)
            withUnsafeBytes(of: &x) { bodyData.append(contentsOf: $0) }
            withUnsafeBytes(of: &y) { bodyData.append(contentsOf: $0) }
            withUnsafeBytes(of: &z) { bodyData.append(contentsOf: $0) }

            var r = UInt8(max(0, min(255, c.x * 255)))
            var g = UInt8(max(0, min(255, c.y * 255)))
            var b = UInt8(max(0, min(255, c.z * 255)))
            bodyData.append(&r, count: 1)
            bodyData.append(&g, count: 1)
            bodyData.append(&b, count: 1)
        }

        do {
            try (headerData + bodyData).write(to: fileURL)
            print("✅ PLY 成功儲存: \(points.count) 點 → \(fileURL.lastPathComponent)")
            return fileURL
        } catch {
            print("❌ PLY 儲存失敗: \(error)")
            return nil
        }
    }

    // MARK: - Backward-compatible ZIP
    /// 舊版 ZIP 匯出：只壓一個 PLY。保留給舊流程，但新流程建議用 ScanBundleManager。
    func exportAsZip(points: [SCNVector3], colors: [SCNVector3], filename: String) -> URL? {
        guard let plyURL = saveAsBinaryPLY(points: points, colors: colors, filename: filename) else { return nil }

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMdd_HHmmss"
        let timeString = dateFormatter.string(from: Date())
        let zipURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(filename)_\(timeString).zip")

        do {
            let fileManager = FileManager.default
            if fileManager.fileExists(atPath: zipURL.path) {
                try fileManager.removeItem(at: zipURL)
            }
            try fileManager.zipItem(at: plyURL, to: zipURL)
            print("✅ ZIP 成功打包: \(zipURL.lastPathComponent)")
            return zipURL
        } catch {
            print("❌ ZIP 壓縮失敗: \(error)")
            return nil
        }
    }

    // MARK: - PLY Load
    private struct PLYProperty {
        let type: String
        let name: String
        let offset: Int
        let size: Int
    }

    private func propertySize(_ type: String) -> Int? {
        switch type.lowercased() {
        case "char", "uchar", "int8", "uint8": return 1
        case "short", "ushort", "int16", "uint16": return 2
        case "int", "uint", "float", "int32", "uint32", "float32": return 4
        case "double", "float64": return 8
        default: return nil
        }
    }

    /// 讀取 binary_little_endian PLY。
    /// 支援新版 15 bytes/point，也支援舊版含 opacity/scale 的 23 bytes/point。
    func loadPLY(from url: URL) -> (points: [SCNVector3], colors: [SCNVector3])? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let terminator = "end_header\n".data(using: .utf8)!
        guard let range = data.range(of: terminator) else {
            print("❌ PLY 讀取失敗: 找不到 end_header")
            return nil
        }

        let headerData = data.subdata(in: 0..<range.upperBound)
        guard let header = String(data: headerData, encoding: .utf8) else {
            print("❌ PLY 讀取失敗: header 不是 UTF-8")
            return nil
        }

        guard header.contains("format binary_little_endian") else {
            print("❌ 目前只支援 binary_little_endian PLY")
            return nil
        }

        let lines = header.components(separatedBy: .newlines)
        var vertexCount = 0
        var inVertexElement = false
        var properties: [PLYProperty] = []
        var runningOffset = 0

        for line in lines {
            let parts = line.split(separator: " ").map(String.init)
            guard !parts.isEmpty else { continue }

            if parts.count >= 3 && parts[0] == "element" {
                inVertexElement = (parts[1] == "vertex")
                if inVertexElement, let count = Int(parts[2]) {
                    vertexCount = count
                    runningOffset = 0
                    properties.removeAll()
                }
                continue
            }

            if inVertexElement && parts.count >= 3 && parts[0] == "property" {
                let type = parts[1]
                let name = parts[2]
                guard let size = propertySize(type) else {
                    print("⚠️ 不支援的 PLY property type: \(type) \(name)")
                    return nil
                }
                properties.append(PLYProperty(type: type, name: name, offset: runningOffset, size: size))
                runningOffset += size
            }
        }

        guard vertexCount > 0, runningOffset > 0 else {
            print("❌ PLY 讀取失敗: vertexCount 或 stride 錯誤")
            return nil
        }

        func offset(_ name: String) -> Int? {
            properties.first(where: { $0.name == name })?.offset
        }

        guard let xOff = offset("x"), let yOff = offset("y"), let zOff = offset("z") else {
            print("❌ PLY 缺少 x/y/z")
            return nil
        }

        let rOff = offset("red") ?? offset("r")
        let gOff = offset("green") ?? offset("g")
        let bOff = offset("blue") ?? offset("b")

        let bodyStart = range.upperBound
        let bodyBytes = data.count - bodyStart
        let availableCount = min(vertexCount, bodyBytes / runningOffset)
        guard availableCount > 0 else { return nil }

        var points = [SCNVector3](); points.reserveCapacity(availableCount)
        var colors = [SCNVector3](); colors.reserveCapacity(availableCount)

        data.withUnsafeBytes { (ptr: UnsafeRawBufferPointer) in
            guard let base = ptr.baseAddress else { return }
            let bodyBase = base.advanced(by: bodyStart)

            for i in 0..<availableCount {
                let row = i * runningOffset
                let x = bodyBase.loadUnaligned(fromByteOffset: row + xOff, as: Float32.self)
                let y = bodyBase.loadUnaligned(fromByteOffset: row + yOff, as: Float32.self)
                let z = bodyBase.loadUnaligned(fromByteOffset: row + zOff, as: Float32.self)
                points.append(SCNVector3(x, y, z))

                if let rOff, let gOff, let bOff {
                    let r = Float(bodyBase.load(fromByteOffset: row + rOff, as: UInt8.self)) / 255.0
                    let g = Float(bodyBase.load(fromByteOffset: row + gOff, as: UInt8.self)) / 255.0
                    let b = Float(bodyBase.load(fromByteOffset: row + bOff, as: UInt8.self)) / 255.0
                    colors.append(SCNVector3(r, g, b))
                } else {
                    colors.append(SCNVector3(0.75, 0.75, 0.75))
                }
            }
        }

        print("🎯 PLY 讀取成功: \(points.count) 點，stride=\(runningOffset)，properties=\(properties.map { $0.name })")
        return (points, colors)
    }
}
