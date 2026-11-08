import Foundation
import RoomPlan

@available(iOS 16.0, *)
class RoomPlanManager {
    static let shared = RoomPlanManager()
    private init() {}

    private(set) var capturedRoom: CapturedRoom?
    private(set) var coordinateSource = "none"

    var hasCapturedRoom: Bool {
        capturedRoom != nil
    }

    func setCapturedRoom(_ room: CapturedRoom, coordinateSource: String = "separate_roomplan_session") {
        capturedRoom = room
        self.coordinateSource = coordinateSource
    }

    func summary(for room: CapturedRoom? = nil) -> String {
        guard let room = room ?? capturedRoom else {
            return "RoomPlan 尚無結果"
        }

        return """
        RoomPlan 結果
        wall count: \(room.walls.count)
        door count: \(room.doors.count)
        window count: \(room.windows.count)
        opening count: \(room.openings.count)
        floor count: \(room.floors.count)
        """
    }

    func reset() {
        capturedRoom = nil
        coordinateSource = "none"
    }

    func exportRoomPlanJSON(to url: URL) throws {
        guard let capturedRoom else {
            throw NSError(domain: "RoomPlanManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "No CapturedRoom available"])
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(capturedRoom)
        try data.write(to: url)
    }

    func exportRoomPlanUSDZ(to url: URL) throws {
        guard let capturedRoom else {
            throw NSError(domain: "RoomPlanManager", code: 2, userInfo: [NSLocalizedDescriptionKey: "No CapturedRoom available"])
        }
        try capturedRoom.export(to: url)
    }
}
