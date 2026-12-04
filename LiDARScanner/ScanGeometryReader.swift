import Foundation
import SceneKit

struct SavedScanGeometry {
    let points: [SCNVector3]
    let colors: [SCNVector3]
    let triangles: [UInt32]
}

enum ScanGeometryReader {
    static func legacyJSON(_ data: Data) throws -> SavedScanGeometry {
        let cloud = try JSONDecoder().decode(PointCloudData.self, from: data)
        guard !cloud.points.isEmpty, cloud.points.count <= 8_000_000,
              cloud.colors.isEmpty || cloud.colors.count == cloud.points.count,
              cloud.points.allSatisfy({ $0.count == 3 && $0.allSatisfy { $0.isFinite && abs($0) < 1_000_000 } }),
              cloud.colors.allSatisfy({ $0.count == 3 && $0.allSatisfy(\.isFinite) })
        else { throw ScanFileImporter.ImportError.invalidFile }
        let colors = cloud.colors.isEmpty
            ? Array(repeating: SCNVector3(0.75, 0.75, 0.75), count: cloud.points.count)
            : cloud.colors.map { SCNVector3(max(0, min(1, $0[0])), max(0, min(1, $0[1])), max(0, min(1, $0[2]))) }
        return SavedScanGeometry(points: cloud.points.map { SCNVector3($0[0], $0[1], $0[2]) }, colors: colors, triangles: [])
    }

    static func ply(_ data: Data) throws -> SavedScanGeometry {
        let prefix = data.prefix(65_536)
        guard let end = prefix.range(of: Data("end_header\n".utf8)) ?? prefix.range(of: Data("end_header\r\n".utf8)),
              let header = String(data: prefix[..<end.upperBound], encoding: .ascii),
              header.hasPrefix("ply"), header.contains("format binary_little_endian 1.0")
        else { throw ScanFileImporter.ImportError.invalidFile }
        var vertices = 0, faces = 0, stride = 0, section = ""
        var properties: [(name: String, type: String, offset: Int)] = []
        var faceLayoutIsValid = false
        let sizes = ["char": 1, "int8": 1, "uchar": 1, "uint8": 1, "short": 2, "int16": 2,
                     "ushort": 2, "uint16": 2, "int": 4, "int32": 4, "uint": 4, "uint32": 4,
                     "float": 4, "float32": 4, "double": 8, "float64": 8]
        for line in header.components(separatedBy: .newlines) {
            let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
            if parts.first == "element", parts.count == 3 {
                section = parts[1]
                guard let count = Int(parts[2]), count >= 0 else { throw ScanFileImporter.ImportError.invalidFile }
                switch section {
                case "vertex": vertices = count
                case "face": faces = count
                default: guard count == 0 else { throw ScanFileImporter.ImportError.invalidFile }
                }
            } else if parts.first == "property" {
                if section == "vertex" {
                    guard parts.count == 3, let size = sizes[parts[1]], stride < 1024 else { throw ScanFileImporter.ImportError.invalidFile }
                    properties.append((parts[2], parts[1], stride)); stride += size
                } else if section == "face" {
                    guard !faceLayoutIsValid, parts.count == 5, parts[1] == "list",
                          ["uchar", "uint8"].contains(parts[2]), ["int", "int32", "uint", "uint32"].contains(parts[3]),
                          ["vertex_indices", "vertex_index"].contains(parts[4]) else { throw ScanFileImporter.ImportError.invalidFile }
                    faceLayoutIsValid = true
                }
            }
        }
        guard vertices > 0, vertices <= 8_000_000, faces <= 8_000_000, stride > 0,
              faces == 0 || faceLayoutIsValid, vertices <= (data.count - end.upperBound) / stride,
              ["x", "y", "z"].allSatisfy({ name in properties.contains { $0.name == name } })
        else { throw ScanFileImporter.ImportError.invalidFile }
        return try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            func number(at offset: Int, type: String) -> Double {
                switch type {
                case "float", "float32": return Double(Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))))
                case "double", "float64": return Double(bitPattern: UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt64.self)))
                case "char", "int8": return Double(bytes.load(fromByteOffset: offset, as: Int8.self))
                case "uchar", "uint8": return Double(bytes[offset])
                case "short", "int16": return Double(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self)))
                case "ushort", "uint16": return Double(UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self)))
                case "int", "int32": return Double(Int32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: Int32.self)))
                default: return Double(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
                }
            }
            func value(_ name: String, row: Int, fallback: Double = 0.75 * 255) -> Double {
                let alias = ["red": "r", "green": "g", "blue": "b"][name]
                guard let property = properties.first(where: { $0.name == name || $0.name == alias }) else { return fallback }
                return number(at: row + property.offset, type: property.type)
            }
            var points: [SCNVector3] = [], colors: [SCNVector3] = [], triangles: [UInt32] = []
            points.reserveCapacity(vertices); colors.reserveCapacity(vertices)
            for index in 0..<vertices {
                let row = end.upperBound + index * stride
                let p = SCNVector3(Float(value("x", row: row)), Float(value("y", row: row)), Float(value("z", row: row)))
                let rgb = [value("red", row: row), value("green", row: row), value("blue", row: row)]
                guard [p.x, p.y, p.z].allSatisfy({ $0.isFinite && abs($0) < 1_000_000 }), rgb.allSatisfy(\.isFinite) else { throw ScanFileImporter.ImportError.invalidFile }
                points.append(p)
                colors.append(SCNVector3(Float(max(0, min(255, rgb[0])) / 255), Float(max(0, min(255, rgb[1])) / 255), Float(max(0, min(255, rgb[2])) / 255)))
            }
            var cursor = end.upperBound + vertices * stride
            for _ in 0..<faces {
                guard cursor < data.count else { throw ScanFileImporter.ImportError.invalidFile }
                let count = Int(bytes[cursor]); cursor += 1
                guard count >= 3, count <= 64, count <= (data.count - cursor) / 4 else { throw ScanFileImporter.ImportError.invalidFile }
                var indices: [UInt32] = []
                for _ in 0..<count {
                    let index = UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: cursor, as: UInt32.self)); cursor += 4
                    guard index < vertices else { throw ScanFileImporter.ImportError.invalidFile }
                    indices.append(index)
                }
                for index in 1..<(count - 1) { triangles += [indices[0], indices[index], indices[index + 1]] }
            }
            return SavedScanGeometry(points: points, colors: colors, triangles: triangles)
        }
    }
}
