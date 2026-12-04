import ARKit
import Metal
import simd

/// Samples only the observed intersection of mesh triangles with a horizontal
/// plane. Projecting entire vertices would invent support above/below the slice.
enum ColumnMeshSection {
    private static let spacing = 0.02
    private static let deduplicationSize = 0.01
    private static let maximumPointCount = 50_000
    static let maximumSnapshotTriangleCount = 300_000
    static let maximumAnchorVertexCount = 500_000
    private static let maximumCoordinate = 100.0
    private static let maximumTriangleEdge = 3.0
    private static let intersectionTolerance = 0.000_01

    /// Call while the captured anchors are still valid. For background work,
    /// call snapshot before stopping/replacing the AR session, then pass the
    /// copied triangles to sample(triangles:sectionY:).
    static func sample(anchors: [ARMeshAnchor], sectionY: Double) -> [ColumnPlanPoint] {
        guard validSectionHeight(sectionY) else { return [] }
        return sample(triangles: snapshot(anchors: anchors), sectionY: sectionY)
    }

    struct Snapshot {
        let triangles: [[SIMD3<Float>]]
        let wasTruncated: Bool
        let skippedAnchorCount: Int
    }

    /// Copies Metal-backed vertex/index data into owned Swift world geometry.
    /// A bounded, distributed subset is retained when the scene is too large;
    /// this can remove evidence but never completes an unobserved column face.
    static func snapshot(anchors: [ARMeshAnchor]) -> [[SIMD3<Float>]] {
        snapshotWithStatus(anchors: anchors).triangles
    }

    static func snapshotWithStatus(anchors: [ARMeshAnchor]) -> Snapshot {
        let eligible = anchors.filter { validLayout($0) }
            .sorted { $0.identifier.uuidString < $1.identifier.uuidString }
        let quotas = snapshotQuotas(faceCounts: eligible.map { $0.geometry.faces.count })
        var triangles: [[SIMD3<Float>]] = []
        triangles.reserveCapacity(quotas.reduce(0, +))
        var wasTruncated = eligible.count != anchors.count
        for (anchorIndex, anchor) in eligible.enumerated() {
            let source = anchor.geometry.vertices
            let faces = anchor.geometry.faces
            let quota = quotas[anchorIndex]
            if quota < faces.count { wasTruncated = true }
            guard quota > 0 else { continue }
            let vertexBuffer = source.buffer.contents()
            let indexBuffer = faces.buffer.contents()
            for sampleIndex in 0..<quota {
                let faceIndex = distributedIndex(sampleIndex, sampleCount: quota, totalCount: faces.count)
                var triangle: [SIMD3<Float>] = []
                triangle.reserveCapacity(3)
                for corner in 0..<3 {
                    let offset = (faceIndex * 3 + corner) * faces.bytesPerIndex
                    let index: Int
                    if faces.bytesPerIndex == 2 {
                        index = Int(indexBuffer.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                    } else {
                        index = Int(indexBuffer.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                    }
                    guard index < source.count else { break }
                    // Read only referenced vertices. Mapping the entire anchor's
                    // vertex buffer would defeat the global memory budget.
                    let vertexOffset = source.offset + index * source.stride
                    let local = SIMD3<Float>(
                        vertexBuffer.loadUnaligned(fromByteOffset: vertexOffset, as: Float.self),
                        vertexBuffer.loadUnaligned(fromByteOffset: vertexOffset + 4, as: Float.self),
                        vertexBuffer.loadUnaligned(fromByteOffset: vertexOffset + 8, as: Float.self))
                    guard let world = worldPoint(local, transform: anchor.transform) else { break }
                    triangle.append(world)
                }
                if validTriangle(triangle) { triangles.append(triangle) }
            }
        }
        return Snapshot(triangles: triangles, wasTruncated: wasTruncated,
                        skippedAnchorCount: anchors.count - eligible.count)
    }

    /// Fair allocation across anchors: small meshes use only their actual count,
    /// then remaining capacity is redistributed among larger meshes. This avoids
    /// exhausting the budget on the first anchor and dropping all later ones.
    static func snapshotQuotas(faceCounts: [Int], maximumTriangles: Int = maximumSnapshotTriangleCount) -> [Int] {
        var result = [Int](repeating: 0, count: faceCounts.count)
        var remaining = min(maximumSnapshotTriangleCount, max(0, maximumTriangles))
        var active = faceCounts.indices.filter { faceCounts[$0] > 0 }
        while remaining > 0 && !active.isEmpty {
            if remaining < active.count {
                for index in 0..<remaining {
                    let selected = distributedIndex(index, sampleCount: remaining, totalCount: active.count)
                    result[active[selected]] += 1
                }
                break
            }
            let share = remaining / active.count
            for index in active {
                let count = min(share, faceCounts[index] - result[index])
                result[index] += count
                remaining -= count
            }
            active = active.filter { result[$0] < faceCounts[$0] }
        }
        return result
    }

    private static func validLayout(_ anchor: ARMeshAnchor) -> Bool {
        let source = anchor.geometry.vertices, faces = anchor.geometry.faces
        let vertexByteCount = MemoryLayout<Float>.size * 3
        return source.format == .float3 && source.count > 0 && source.count <= maximumAnchorVertexCount
            && source.stride >= vertexByteCount && source.offset >= 0
            && source.offset <= source.buffer.length
            && source.buffer.length - source.offset >= vertexByteCount
            && source.count <= (source.buffer.length - source.offset - vertexByteCount) / source.stride + 1
            && faces.indexCountPerPrimitive == 3 && faces.count > 0
            && [2, 4].contains(faces.bytesPerIndex)
            && faces.count <= faces.buffer.length / (3 * faces.bytesPerIndex)
    }

    private static func distributedIndex(_ index: Int, sampleCount: Int, totalCount: Int) -> Int {
        // Integer quotient/remainder arithmetic avoids multiplying a potentially
        // large source count by the sample index. Mid-bin selection is spread
        // over the entire input, including late anchors/faces.
        let quotient = totalCount / sampleCount, remainder = totalCount % sampleCount
        return index * quotient + quotient / 2
            + ((2 * index + 1) * remainder + (quotient % 2) * sampleCount) / (2 * sampleCount)
    }

    /// Pure geometry entry point, also used after copying ARKit buffers. The
    /// optional transform is useful for imported/local triangle geometry.
    static func sample(triangles: [[SIMD3<Float>]], sectionY: Double,
                       transform: simd_float4x4 = matrix_identity_float4x4) -> [ColumnPlanPoint] {
        guard validSectionHeight(sectionY) else { return [] }
        var result: [ColumnPlanPoint] = []
        var occupied = Set<GridCell>()
        result.reserveCapacity(min(triangles.count, maximumPointCount / 3) * 3)

        let triangleCount = min(triangles.count, maximumSnapshotTriangleCount)
        guard triangleCount > 0 else { return [] }
        for sampleIndex in 0..<triangleCount {
            let index = distributedIndex(sampleIndex, sampleCount: triangleCount, totalCount: triangles.count)
            let localTriangle = triangles[index]
            guard localTriangle.count == 3 else { continue }
            let triangle = localTriangle.compactMap { worldPoint($0, transform: transform) }
            guard validTriangle(triangle), let segment = intersection(triangle, sectionY: sectionY) else { continue }
            let length = simd_distance(segment.0, segment.1)
            let intervals = max(1, Int(ceil(length / spacing)))
            for index in 0...intervals {
                let point = segment.0 + (segment.1 - segment.0) * (Double(index) / Double(intervals))
                let cell = GridCell(x: Int((point.x / deduplicationSize).rounded()),
                                    z: Int((point.y / deduplicationSize).rounded()))
                guard occupied.insert(cell).inserted else { continue }
                result.append(ColumnPlanPoint(x: point.x, z: point.y))
                if result.count == maximumPointCount { return result }
            }
        }
        return result
    }

    private struct GridCell: Hashable {
        let x: Int
        let z: Int
    }

    private static func validSectionHeight(_ value: Double) -> Bool {
        value.isFinite && abs(value) <= maximumCoordinate
    }

    private static func worldPoint(_ local: SIMD3<Float>, transform: simd_float4x4) -> SIMD3<Float>? {
        guard local.x.isFinite, local.y.isFinite, local.z.isFinite else { return nil }
        let value = transform * SIMD4<Float>(local.x, local.y, local.z, 1)
        guard value.x.isFinite, value.y.isFinite, value.z.isFinite, value.w.isFinite,
              abs(value.w - 1) < 0.0001,
              abs(Double(value.x)) <= maximumCoordinate,
              abs(Double(value.y)) <= maximumCoordinate,
              abs(Double(value.z)) <= maximumCoordinate else { return nil }
        return SIMD3(value.x, value.y, value.z)
    }

    private static func validTriangle(_ triangle: [SIMD3<Float>]) -> Bool {
        guard triangle.count == 3 else { return false }
        let a = SIMD3<Double>(triangle[0]), b = SIMD3<Double>(triangle[1]), c = SIMD3<Double>(triangle[2])
        let lengths = [simd_distance(a, b), simd_distance(b, c), simd_distance(c, a)]
        guard lengths.allSatisfy({ $0.isFinite && $0 > intersectionTolerance && $0 <= maximumTriangleEdge }) else { return false }
        let twiceArea = simd_length(simd_cross(b - a, c - a))
        return twiceArea.isFinite && twiceArea > 0.000_000_01
    }

    private static func intersection(_ triangle: [SIMD3<Float>], sectionY: Double) -> (SIMD2<Double>, SIMD2<Double>)? {
        let vertices = triangle.map { SIMD3<Double>($0) }
        let heights = vertices.map { $0.y - sectionY }
        guard let lowest = heights.min(), let highest = heights.max(),
              lowest <= intersectionTolerance, highest >= -intersectionTolerance,
              highest - lowest > intersectionTolerance else { return nil }

        var hits: [SIMD2<Double>] = []
        func add(_ vertex: SIMD3<Double>) {
            let point = SIMD2(vertex.x, vertex.z)
            if !hits.contains(where: { simd_distance($0, point) <= intersectionTolerance }) { hits.append(point) }
        }
        for index in 0..<3 {
            let next = (index + 1) % 3
            let a = vertices[index], b = vertices[next]
            let da = heights[index], db = heights[next]
            if abs(da) <= intersectionTolerance { add(a) }
            if (da < -intersectionTolerance && db > intersectionTolerance)
                || (da > intersectionTolerance && db < -intersectionTolerance) {
                add(a + (b - a) * (da / (da - db)))
            }
        }
        guard hits.count >= 2 else { return nil }
        // Coplanar edges can contribute a repeated endpoint. Keep the longest
        // observed pair; an isolated vertex touch is never a support segment.
        var pair = (hits[0], hits[1])
        for first in 0..<(hits.count - 1) {
            for second in (first + 1)..<hits.count {
                if simd_distance(hits[first], hits[second]) > simd_distance(pair.0, pair.1) {
                    pair = (hits[first], hits[second])
                }
            }
        }
        return simd_distance(pair.0, pair.1) > intersectionTolerance ? pair : nil
    }
}
