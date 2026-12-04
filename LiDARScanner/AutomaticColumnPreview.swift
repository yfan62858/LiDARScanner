#if DEBUG
import Foundation
import simd

/// Synthetic room geometry for the automatic-column demo. This is not a scan,
/// a reconstruction of IMG_0142, or evidence of physical measurement accuracy.
enum AutomaticColumnPreview {
    static var document: FloorPlanDocument {
        // CCW interior boundary: two right-side corner projections and a
        // three-face wall-attached projection on the left side of the room.
        let outline: [SIMD2<Double>] = [
            SIMD2(0, 0), SIMD2(9.4, 0), SIMD2(9.4, 0.15), SIMD2(10, 0.15),
            SIMD2(10, 6.55), SIMD2(9.31, 6.55), SIMD2(9.31, 7), SIMD2(0, 7),
            SIMD2(0, 4.5), SIMD2(0.45, 4.5), SIMD2(0.45, 3.9), SIMD2(0, 3.9)
        ]
        let height: Float = 3.03
        let walls = outline.indices.compactMap { index -> FloorPlanDocument.Element? in
            let start = outline[index], end = outline[(index + 1) % outline.count]
            let delta = end - start, length = simd_length(delta), direction = delta / length
            var transform = matrix_identity_float4x4
            transform.columns.0 = SIMD4(Float(direction.x), 0, Float(direction.y), 0)
            transform.columns.2 = SIMD4(Float(-direction.y), 0, Float(direction.x), 0)
            transform.columns.3 = SIMD4(Float((start.x + end.x) / 2), height / 2,
                                       Float((start.y + end.y) / 2), 1)
            let id = UUID(uuidString: String(format: "A0700000-0000-0000-0000-%012d", index + 1))!
            return FloorPlanDocument.Element(id: id, kind: .wall, index: index + 1,
                                             length: Float(length), height: height, transform: transform)
        }
        return FloorPlanDocument(elements: walls)
    }

    static var payload: ColumnScanPayload {
        // An observed four-face section, separate from all room walls. It is
        // intentionally not preinserted into `columns`: the real detector must
        // discover this column and the wall projections from the same inputs.
        let isolated = RoomColumn(number: 1, center: ColumnPlanPoint(x: 4.3, z: 3.2),
                                  width: 0.55, depth: 0.65, yaw: 0.22, sectionY: 1)
        let corners = isolated.corners
        let points = (0..<4).flatMap { edge -> [ColumnPlanPoint] in
            let a = corners[edge], b = corners[(edge + 1) % 4]
            return (0...40).map { step in
                let t = Double(step) / 40
                return ColumnPlanPoint(x: a.x + (b.x - a.x) * t, z: a.z + (b.z - a.z) * t)
            }
        }
        var result = ColumnScanPayload(sectionY: 1, sectionPoints: points)
        result.upperSectionY = 2.7
        result.upperSectionPoints = points
        result.samplingNote = "合成範例，非現場掃描：10 × 7 m 房間、兩根角柱、一根靠牆柱及一根 Mesh 獨立柱；所有候選由自動辨識建立。"
        return result
    }
}
#endif
