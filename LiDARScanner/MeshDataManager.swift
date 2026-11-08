import ARKit
import SceneKit
import Foundation

struct MeshExportSummary {
    let vertexCount: Int
    let faceCount: Int
    let anchorCount: Int
    let originalVertexCount: Int
    let originalFaceCount: Int
    let discardedVertexCount: Int
    let discardedFaceCount: Int
}

class MeshDataManager {
    static let shared = MeshDataManager()
    private let coordinateLimitMeters: Float = 50.0
    private let maxTriangleEdgeMeters: Float = 3.0
    private let minTriangleAreaSquareMeters: Float = 1.0e-8
    
    // ARSCNView renderer callback 不一定在 main thread；Dictionary 需要集中加鎖存取。
    private var capturedMeshAnchors: [UUID: ARMeshAnchor] = [:]
    private let lock = NSLock()
    
    func reset() {
        lock.lock()
        defer { lock.unlock() }
        capturedMeshAnchors.removeAll()
    }

    func update(anchor: ARMeshAnchor) {
        lock.lock()
        defer { lock.unlock() }
        capturedMeshAnchors[anchor.identifier] = anchor
    }

    func remove(anchorID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        capturedMeshAnchors.removeValue(forKey: anchorID)
    }

    var meshAnchorCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return capturedMeshAnchors.count
    }

    var isEmpty: Bool {
        lock.lock()
        defer { lock.unlock() }
        return capturedMeshAnchors.isEmpty
    }

    func allCapturedMeshAnchors() -> [ARMeshAnchor] {
        lock.lock()
        defer { lock.unlock() }
        return Array(capturedMeshAnchors.values)
    }

    func sortedCapturedMeshAnchors() -> [ARMeshAnchor] {
        lock.lock()
        defer { lock.unlock() }
        return capturedMeshAnchors
            .sorted { $0.key.uuidString < $1.key.uuidString }
            .map { $0.value }
    }
    
    // 核心功能：將所有收集到的網格轉換成一個 PLY 檔案。
    // 每個 vertex 都會先套用 ARMeshAnchor.transform，輸出為同一個 ARKit world coordinate。
    func exportCapturedMeshToPLY(to fileURL: URL) -> MeshExportSummary? {
        exportMeshToPLY(anchors: sortedCapturedMeshAnchors(), to: fileURL)
    }

    func exportMeshToPLY(anchors: [ARMeshAnchor], to fileURL: URL) -> MeshExportSummary? {
        let validAnchors = anchors.filter {
            $0.geometry.vertices.count > 0 && $0.geometry.faces.count > 0
        }

        guard !validAnchors.isEmpty else {
            print("⚠️ Mesh PLY 輸出略過：沒有可用 ARMeshAnchor")
            return nil
        }

        let originalVertexCount = validAnchors.reduce(0) { $0 + $1.geometry.vertices.count }
        let originalFaceCount = validAnchors.reduce(0) { $0 + $1.geometry.faces.count }

        guard originalVertexCount <= Int(Int32.max) else {
            print("❌ Mesh PLY 輸出失敗：vertex count 超過 PLY int index 可表示範圍")
            return nil
        }

        var sanitizedVertices: [SIMD3<Float>] = []
        var sanitizedFaces: [(Int, Int, Int)] = []
        var discardedVertexCount = 0
        var discardedFaceCount = 0

        sanitizedVertices.reserveCapacity(originalVertexCount)
        sanitizedFaces.reserveCapacity(originalFaceCount)

        for anchor in validAnchors {
            let geometry = anchor.geometry
            let vertices = geometry.vertices
            let faces = geometry.faces
            var vertexIndexMap = Array(repeating: -1, count: vertices.count)

            for vertexIndex in 0..<vertices.count {
                let local = localVertex(from: vertices, at: vertexIndex)
                let world4 = anchor.transform * simd_float4(local.x, local.y, local.z, 1.0)
                let world = SIMD3<Float>(world4.x, world4.y, world4.z)

                guard isValidWorldVertex(world) else {
                    discardedVertexCount += 1
                    continue
                }

                vertexIndexMap[vertexIndex] = sanitizedVertices.count
                sanitizedVertices.append(world)
            }

            for faceIndex in 0..<faces.count {
                guard
                    let rawI0 = faceIndexValue(from: faces, faceIndex: faceIndex, corner: 0),
                    let rawI1 = faceIndexValue(from: faces, faceIndex: faceIndex, corner: 1),
                    let rawI2 = faceIndexValue(from: faces, faceIndex: faceIndex, corner: 2)
                else {
                    print("❌ Mesh PLY 輸出失敗：不支援的 face index buffer")
                    return nil
                }

                guard
                    rawI0 >= 0, rawI0 < vertexIndexMap.count,
                    rawI1 >= 0, rawI1 < vertexIndexMap.count,
                    rawI2 >= 0, rawI2 < vertexIndexMap.count
                else {
                    discardedFaceCount += 1
                    continue
                }

                let i0 = vertexIndexMap[rawI0]
                let i1 = vertexIndexMap[rawI1]
                let i2 = vertexIndexMap[rawI2]

                guard i0 >= 0, i1 >= 0, i2 >= 0 else {
                    discardedFaceCount += 1
                    continue
                }

                guard isValidTriangle(
                    sanitizedVertices[i0],
                    sanitizedVertices[i1],
                    sanitizedVertices[i2]
                ) else {
                    discardedFaceCount += 1
                    continue
                }

                sanitizedFaces.append((i0, i1, i2))
            }
        }

        guard !sanitizedVertices.isEmpty, !sanitizedFaces.isEmpty else {
            print("❌ Mesh PLY 輸出失敗：清理後沒有可用 mesh vertex/face")
            return nil
        }

        var header = "ply\n"
        header += "format binary_little_endian 1.0\n"
        header += "comment vertices transformed to ARKit world coordinate\n"
        header += "comment invalid vertices/faces filtered before export\n"
        header += "element vertex \(sanitizedVertices.count)\n"
        header += "property float x\n"
        header += "property float y\n"
        header += "property float z\n"
        header += "property uchar red\n"
        header += "property uchar green\n"
        header += "property uchar blue\n"
        header += "element face \(sanitizedFaces.count)\n"
        header += "property list uchar int vertex_indices\n"
        header += "end_header\n"

        guard let headerData = header.data(using: .utf8) else { return nil }

        var plyData = Data()
        plyData.reserveCapacity(headerData.count + sanitizedVertices.count * 15 + sanitizedFaces.count * 13)
        plyData.append(headerData)

        func appendFloat32(_ value: Float) {
            var bits = Float32(value).bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { plyData.append(contentsOf: $0) }
        }

        func appendUInt8(_ value: UInt8) {
            var value = value
            plyData.append(&value, count: 1)
        }

        func appendInt32(_ value: Int) {
            var value = Int32(value).littleEndian
            withUnsafeBytes(of: &value) { plyData.append(contentsOf: $0) }
        }

        for vertex in sanitizedVertices {
            appendFloat32(vertex.x)
            appendFloat32(vertex.y)
            appendFloat32(vertex.z)
            appendUInt8(120)
            appendUInt8(220)
            appendUInt8(160)
        }

        for face in sanitizedFaces {
            appendUInt8(3)
            appendInt32(face.0)
            appendInt32(face.1)
            appendInt32(face.2)
        }

        do {
            try plyData.write(to: fileURL)
            print("✅ Mesh PLY 成功儲存: vertices=\(sanitizedVertices.count)/\(originalVertexCount), faces=\(sanitizedFaces.count)/\(originalFaceCount), discarded vertices=\(discardedVertexCount), discarded faces=\(discardedFaceCount) → \(fileURL.lastPathComponent)")
            return MeshExportSummary(
                vertexCount: sanitizedVertices.count,
                faceCount: sanitizedFaces.count,
                anchorCount: validAnchors.count,
                originalVertexCount: originalVertexCount,
                originalFaceCount: originalFaceCount,
                discardedVertexCount: discardedVertexCount,
                discardedFaceCount: discardedFaceCount
            )
        } catch {
            print("❌ Mesh PLY 儲存失敗: \(error)")
            return nil
        }
    }

    private func localVertex(from source: ARGeometrySource, at index: Int) -> SIMD3<Float> {
        let pointer = source.buffer.contents().advanced(by: source.offset + index * source.stride)
        let x = pointer.load(as: Float.self)
        let y = pointer.advanced(by: MemoryLayout<Float>.size).load(as: Float.self)
        let z = pointer.advanced(by: MemoryLayout<Float>.size * 2).load(as: Float.self)
        return SIMD3<Float>(x, y, z)
    }

    private func faceIndexValue(from element: ARGeometryElement, faceIndex: Int, corner: Int) -> Int? {
        let byteOffset = (faceIndex * 3 + corner) * element.bytesPerIndex

        switch element.bytesPerIndex {
        case MemoryLayout<UInt16>.size:
            return Int(element.buffer.contents().load(fromByteOffset: byteOffset, as: UInt16.self))
        case MemoryLayout<UInt32>.size:
            return Int(element.buffer.contents().load(fromByteOffset: byteOffset, as: UInt32.self))
        default:
            return nil
        }
    }

    private func isValidWorldVertex(_ vertex: SIMD3<Float>) -> Bool {
        guard vertex.x.isFinite, vertex.y.isFinite, vertex.z.isFinite else {
            return false
        }

        return abs(vertex.x) <= coordinateLimitMeters
            && abs(vertex.y) <= coordinateLimitMeters
            && abs(vertex.z) <= coordinateLimitMeters
    }

    private func isValidTriangle(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Bool {
        let ab = b - a
        let ac = c - a
        let bc = c - b
        let abLength = simd_length(ab)
        let acLength = simd_length(ac)
        let bcLength = simd_length(bc)

        guard abLength.isFinite, acLength.isFinite, bcLength.isFinite else {
            return false
        }

        guard abLength > 0, acLength > 0, bcLength > 0 else {
            return false
        }

        guard abLength <= maxTriangleEdgeMeters,
              acLength <= maxTriangleEdgeMeters,
              bcLength <= maxTriangleEdgeMeters else {
            return false
        }

        let area = simd_length(simd_cross(ab, ac)) * 0.5
        return area.isFinite && area >= minTriangleAreaSquareMeters
    }

    // Backward-compatible helper for the older standalone mesh export button/debug flow.
    func exportFullMeshToPLY() -> URL? {
        let filename = "FullMesh_\(Int(Date().timeIntervalSince1970)).ply"
        let tempDir = FileManager.default.temporaryDirectory
        let fileURL = tempDir.appendingPathComponent(filename)

        return exportCapturedMeshToPLY(to: fileURL) == nil ? nil : fileURL
    }
}
