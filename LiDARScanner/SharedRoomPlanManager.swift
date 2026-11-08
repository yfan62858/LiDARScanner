import Foundation
import ARKit
import RoomPlan

/// 使用既有 ARSession 的 RoomPlan 管理器。
/// 目的：讓點雲掃描與 RoomPlan 在同一段 ARSession / world coordinate 中進行。
///
/// 注意：RoomCaptureSession(arSession:) 與 stop(pauseARSession:) 是 iOS 17+ 的 RoomPlan 增強功能。
/// 若裝置或系統不支援，ViewController 會 fallback 成原本的分開 RoomPlan 掃描流程。
@available(iOS 17.0, *)
final class SharedRoomPlanManager: NSObject, RoomCaptureSessionDelegate {
    static let shared = SharedRoomPlanManager()

    private var captureSession: RoomCaptureSession?
    private var sessionConfig = RoomCaptureSession.Configuration()
    private let roomBuilder = RoomBuilder(options: [])
    private var pendingStopCompletions: [(CapturedRoom?) -> Void] = []
    private(set) var isRunning = false
    private(set) var isProcessingFinalRoom = false
    private(set) var latestRoom: CapturedRoom?
    private(set) var lastErrorMessage: String?
    private(set) var latestInstruction: RoomCaptureSession.Instruction = .normal
    private(set) var updateCount = 0

    private override init() {
        super.init()
    }

    func reset() {
        latestRoom = nil
        isRunning = false
        isProcessingFinalRoom = false
        lastErrorMessage = nil
        latestInstruction = .normal
        updateCount = 0
        pendingStopCompletions.removeAll()
        captureSession = nil
    }

    /// 開始 RoomPlan。這裡直接使用目前 ARSCNView 的 ARSession，讓 RoomPlan 與點雲共用座標。
    @discardableResult
    func start(with arSession: ARSession) -> Bool {
        guard RoomCaptureSession.isSupported else {
            print("🏠 Shared RoomPlan unavailable: RoomCaptureSession is not supported")
            return false
        }

        if captureSession == nil {
            captureSession = RoomCaptureSession(arSession: arSession)
            captureSession?.delegate = self
        }

        guard !isRunning else { return true }
        latestRoom = nil
        lastErrorMessage = nil
        latestInstruction = .normal
        updateCount = 0
        captureSession?.run(configuration: sessionConfig)
        isRunning = true
        print("🏠 Shared RoomPlan started with existing ARSession")
        return true
    }

    /// 停止 RoomPlan，但不要 pause ARSession，讓點雲掃描流程可以繼續或正常 finish。
    func stopKeepingARSessionAlive() {
        guard isRunning else { return }
        captureSession?.stop(pauseARSession: false)
        isRunning = false
        print("🏠 Shared RoomPlan stopped; ARSession kept alive")
    }

    /// 停止 shared RoomPlan，並等待 RoomPlan 將 CapturedRoomData build 成最終 CapturedRoom。
    func stopAndBuildFinalRoom(completion: @escaping (CapturedRoom?) -> Void) {
        if !isRunning && !isProcessingFinalRoom {
            completion(latestRoom)
            return
        }

        pendingStopCompletions.append(completion)
        if isRunning {
            stopKeepingARSessionAlive()
        }
    }

    private func finishPendingCompletions(with room: CapturedRoom?) {
        let completions = pendingStopCompletions
        pendingStopCompletions.removeAll()
        completions.forEach { $0(room) }
    }

    // MARK: - RoomCaptureSessionDelegate
    func captureSession(_ session: RoomCaptureSession, didStartWith configuration: RoomCaptureSession.Configuration) {
        print("🏠 Shared RoomPlan didStart")
    }

    func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        latestInstruction = instruction
        print("🏠 Shared RoomPlan instruction: \(instruction)")
    }

    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        updateCount += 1
        latestRoom = room
        RoomPlanManager.shared.setCapturedRoom(room, coordinateSource: "shared_ar_session")
        print("🏠 Shared RoomPlan didUpdate #\(updateCount): walls=\(room.walls.count), doors=\(room.doors.count), windows=\(room.windows.count), openings=\(room.openings.count), floors=\(room.floors.count)")
    }

    func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: Error?) {
        isRunning = false

        if let error {
            lastErrorMessage = error.localizedDescription
            print("🏠 Shared RoomPlan didEnd error: \(error.localizedDescription)")
        }

        isProcessingFinalRoom = true
        Task { [weak self] in
            guard let self = self else { return }
            do {
                let finalRoom = try await self.roomBuilder.capturedRoom(from: data)
                self.latestRoom = finalRoom
                self.isProcessingFinalRoom = false
                self.lastErrorMessage = nil
                RoomPlanManager.shared.setCapturedRoom(finalRoom, coordinateSource: "shared_ar_session")
                print("🏠 Shared RoomPlan final built: walls=\(finalRoom.walls.count), doors=\(finalRoom.doors.count), windows=\(finalRoom.windows.count), openings=\(finalRoom.openings.count), floors=\(finalRoom.floors.count)")
                self.finishPendingCompletions(with: finalRoom)
            } catch {
                self.isProcessingFinalRoom = false
                self.lastErrorMessage = error.localizedDescription
                print("🏠 Shared RoomPlan build failed: \(error.localizedDescription)")
                self.finishPendingCompletions(with: self.latestRoom)
            }
        }
    }
}
