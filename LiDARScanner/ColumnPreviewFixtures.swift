#if DEBUG
import Foundation

/// Synthetic geometry for deterministic UI/fit checks; never a measured room.
enum ColumnPreviewFixtures {
    static var payload: ColumnScanPayload {
        let columns = [
            RoomColumn(number: 1, center: ColumnPlanPoint(x: -0.9, z: -0.5), width: 0.5, depth: 0.6,
                       yaw: 0.18, sectionY: 1, source: .mesh, isConfirmed: true),
            RoomColumn(number: 2, center: ColumnPlanPoint(x: 1.0, z: 0.65), width: 0.6, depth: 0.5,
                       yaw: -0.25, sectionY: 1, source: .manual, isConfirmed: false)
        ]
        let unselected = RoomColumn(number: 3, center: ColumnPlanPoint(x: 0.85, z: -1.05), width: 0.4, depth: 0.5,
                                   yaw: 0.35, sectionY: 1)
        let points = (columns + [unselected]).flatMap { column -> [ColumnPlanPoint] in
            let corners = column.corners
            return (0..<4).flatMap { edge -> [ColumnPlanPoint] in
                let a = corners[edge], b = corners[(edge + 1) % 4]
                return (0...40).map { index in
                    let t = Double(index) / 40
                    return ColumnPlanPoint(x: a.x + (b.x - a.x) * t, z: a.z + (b.z - a.z) * t)
                }
            }
        }
        var payload = ColumnScanPayload(sectionY: 1, sectionPoints: points, columns: columns)
        // Preserve this manual-edit fixture. The separate automatic preview starts empty.
        payload.automaticDetectionVersion = AutomaticColumnDetector.currentVersion
        return payload
    }
}
#endif
