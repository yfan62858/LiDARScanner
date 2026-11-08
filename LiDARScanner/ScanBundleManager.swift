import Foundation
import UIKit
import ARKit
import SceneKit
import ZIPFoundation
import RoomPlan

struct ScanQualitySummary: Codable {
    let qa_passed: Bool
    let auto_capture_count: Int
    let manual_capture_count: Int
    let scene_depth_available_frames: Int
    let scene_depth_missing_frames: Int
    let tracking_limited_frames: Int
    let tracking_not_available_frames: Int
    let fast_motion_frames: Int
    let low_point_density_warnings: Int
    let mesh_anchor_count: Int
    let point_density_points_per_capture: Double
    let recommended_overlap_percent: String
    let qa_note: String
    let coverage_focus: [String]
    let scanner_role: String
    let target_devices: [String]
    let pointcloud_source: String
    let scan_workflow: String
}

struct ScanBundleMetadata: Codable {
    let app_version: String
    let device_model: String
    let ios_version: String
    let created_at: String
    let scan_duration_seconds: Int

    let unit: String
    let coordinate_system: String
    let export_mode: String

    let has_pointcloud: Bool
    let pointcloud_path: String
    let point_count: Int
    let pointcloud_source: String

    let has_mesh: Bool
    let mesh_path: String
    let mesh_vertex_count: Int
    let mesh_face_count: Int
    let mesh_original_vertex_count: Int
    let mesh_original_face_count: Int
    let mesh_discarded_vertex_count: Int
    let mesh_discarded_face_count: Int
    let mesh_source: String
    let mesh_anchor_count: Int

    let has_roomplan_json: Bool
    let roomplan_path: String
    let has_roomplan_usdz: Bool
    let roomplan_usdz_path: String
    let roomplan_coordinate_source: String
    let roomplan_session_source: String

    let pointcloud_mesh_alignment: String
    let pointcloud_roomplan_alignment: String

    let has_gaussian: Bool
    let scanner_role: String
    let target_devices: [String]
    let scan_workflow: String
    let scan_quality: ScanQualitySummary?
    let has_ceiling_plane: Bool
    let ceiling_source: String
    let note: String
}

class ScanBundleManager {
    static let shared = ScanBundleManager()
    private init() {}

    private func timestampString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return formatter.string(from: Date())
    }

    private func isoDateString() -> String {
        let formatter = ISO8601DateFormatter()
        return formatter.string(from: Date())
    }

    private func deviceModelDescription() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)

        let identifier = Mirror(reflecting: systemInfo.machine).children.reduce(into: "") { result, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            result.append(String(UnicodeScalar(UInt8(value))))
        }

        if identifier.isEmpty {
            return UIDevice.current.model
        }

        return "\(UIDevice.current.model) (\(identifier))"
    }

    private func roomPlanAlignment(hasRoomPlan: Bool, coordinateSource: String) -> String {
        guard hasRoomPlan else { return "none" }

        switch coordinateSource {
        case "shared_ar_session", "same_arkit_world":
            return "same_arkit_world"
        default:
            return "separate_session_requires_registration"
        }
    }

    func exportBasicScanBundle(
        points: [SCNVector3],
        colors: [SCNVector3],
        meshAnchors: [ARMeshAnchor] = [],
        capturedRoom: CapturedRoom?,
        roomPlanCoordinateSource: String = "none",
        scanQuality: ScanQualitySummary? = nil,
        scanDurationSeconds: TimeInterval = 0,
        baseName: String = "scan"
    ) -> URL? {
        let fileManager = FileManager.default
        let scanName = "\(baseName)_\(timestampString())"
        let folderURL = fileManager.temporaryDirectory.appendingPathComponent(scanName, isDirectory: true)
        let zipURL = fileManager.temporaryDirectory.appendingPathComponent("\(scanName).zip")

        do {
            if fileManager.fileExists(atPath: folderURL.path) {
                try fileManager.removeItem(at: folderURL)
            }
            if fileManager.fileExists(atPath: zipURL.path) {
                try fileManager.removeItem(at: zipURL)
            }
            try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)

            // 1. pointcloud.ply
            let plyURL = folderURL.appendingPathComponent("pointcloud.ply")
            guard ScanDataManager.shared.saveAsBinaryPLY(points: points, colors: colors, to: plyURL) != nil else {
                return nil
            }

            // 2. mesh.ply: ARKit scene reconstruction mesh in the same world coordinate as pointcloud.ply
            let meshURL = folderURL.appendingPathComponent("mesh.ply")
            guard let meshSummary = MeshDataManager.shared.exportMeshToPLY(anchors: meshAnchors, to: meshURL) else {
                print("❌ Scan bundle 輸出失敗：mesh.ply 是必要檔案")
                return nil
            }

            var hasRoomJSON = false
            var hasRoomUSDZ = false

            // 3. RoomPlan exports, optional
            if let room = capturedRoom {
                let roomJSONURL = folderURL.appendingPathComponent("roomplan.json")
                do {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                    let roomData = try encoder.encode(room)
                    try roomData.write(to: roomJSONURL)
                    hasRoomJSON = true
                } catch {
                    print("⚠️ roomplan.json 輸出失敗: \(error)")
                }

                let roomUSDZURL = folderURL.appendingPathComponent("roomplan.usdz")
                do {
                    try room.export(to: roomUSDZURL)
                    hasRoomUSDZ = true
                } catch {
                    print("⚠️ roomplan.usdz 輸出失敗: \(error)")
                }
            }

            let roomAlignment = roomPlanAlignment(
                hasRoomPlan: capturedRoom != nil && (hasRoomJSON || hasRoomUSDZ),
                coordinateSource: roomPlanCoordinateSource
            )

            // 4. metadata.json
            let metadata = ScanBundleMetadata(
                app_version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0",
                device_model: deviceModelDescription(),
                ios_version: UIDevice.current.systemVersion,
                created_at: isoDateString(),
                scan_duration_seconds: max(0, Int(scanDurationSeconds.rounded())),
                unit: "meter",
                coordinate_system: "ARKit world coordinate",
                export_mode: "pointcloud_mesh_roomplan",
                has_pointcloud: true,
                pointcloud_path: "pointcloud.ply",
                point_count: points.count,
                pointcloud_source: scanQuality?.pointcloud_source ?? "arkit_scene_depth",
                has_mesh: true,
                mesh_path: "mesh.ply",
                mesh_vertex_count: meshSummary.vertexCount,
                mesh_face_count: meshSummary.faceCount,
                mesh_original_vertex_count: meshSummary.originalVertexCount,
                mesh_original_face_count: meshSummary.originalFaceCount,
                mesh_discarded_vertex_count: meshSummary.discardedVertexCount,
                mesh_discarded_face_count: meshSummary.discardedFaceCount,
                mesh_source: "arkit_scene_reconstruction",
                mesh_anchor_count: meshSummary.anchorCount,
                has_roomplan_json: hasRoomJSON,
                roomplan_path: hasRoomJSON ? "roomplan.json" : "none",
                has_roomplan_usdz: hasRoomUSDZ,
                roomplan_usdz_path: hasRoomUSDZ ? "roomplan.usdz" : "none",
                roomplan_coordinate_source: capturedRoom == nil ? "none" : "RoomPlan",
                roomplan_session_source: capturedRoom == nil ? "none" : roomPlanCoordinateSource,
                pointcloud_mesh_alignment: "same_arkit_world",
                pointcloud_roomplan_alignment: roomAlignment,
                has_gaussian: false,
                scanner_role: "scan_app",
                target_devices: ["iPad Pro LiDAR", "iPhone Pro LiDAR"],
                scan_workflow: scanQuality?.scan_workflow ?? "pointcloud_mesh_roomplan_zip_export",
                scan_quality: scanQuality,
                has_ceiling_plane: false,
                ceiling_source: "none",
                note: "PointCloud + ARKit scene reconstruction mesh + optional RoomPlan export. Mesh vertices are transformed into ARKit world coordinates."
            )
            let metadataURL = folderURL.appendingPathComponent("metadata.json")
            let metadataEncoder = JSONEncoder()
            metadataEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let metadataData = try metadataEncoder.encode(metadata)
            try metadataData.write(to: metadataURL)

            // 5. zip whole folder
            try fileManager.zipItem(at: folderURL, to: zipURL)
            print("✅ Scan bundle exported: \(zipURL.lastPathComponent)")
            return zipURL
        } catch {
            print("❌ Scan bundle 輸出失敗: \(error)")
            return nil
        }
    }
}
