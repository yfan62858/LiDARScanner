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
        guard let data = try? Data(contentsOf: url),
              let geometry = try? ScanGeometryReader.legacyJSON(data) else { return nil }
        return (geometry.points, geometry.colors)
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
    func loadPLY(from url: URL) -> (points: [SCNVector3], colors: [SCNVector3])? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let geometry = try? ScanGeometryReader.ply(data) else { return nil }
        return (geometry.points, geometry.colors)
    }
}
