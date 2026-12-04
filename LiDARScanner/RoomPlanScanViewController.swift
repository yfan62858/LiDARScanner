import UIKit
import RoomPlan
import ARKit

final class RoomPlanScanViewController: UIViewController, RoomCaptureViewDelegate, RoomCaptureSessionDelegate {
    private var roomCaptureView: RoomCaptureView?
    private let doneButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    private var isRunning = false
    private var isProcessing = false
    private var isCancelled = false
    private var previousIdleTimerDisabled = false
    private var meshTriangles: [[SIMD3<Float>]] = []
    private var meshStatusTimer: Timer?
    private var meshWasLimited = false
    private var gravityAligned = true
    private var trackingWasNormal = true
    private var planeDetectionWasEnabled = false

    // Retained for the older point-cloud callback; the home-screen flow uses a result page.
    var onFinished: ((CapturedRoom?) -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "RoomPlan 房間掃描"
        view.backgroundColor = .black
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "首頁", style: .plain, target: self, action: #selector(handleCancel))
        guard RoomCaptureSession.isSupported else {
            statusLabel.text = "此裝置不支援 RoomPlan，請使用具備 LiDAR 的裝置。"
            setupOverlayUI()
            doneButton.isEnabled = false
            return
        }
        // RoomCaptureView preserves the supplied session's reconstruction settings.
        // Both room surfaces and the supplemental column section share world coordinates.
        let arSession = ARSession()
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        configuration.planeDetection = []
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            configuration.sceneReconstruction = .mesh
        }
        arSession.run(configuration)
        let captureView = RoomCaptureView(frame: view.bounds, arSession: arSession)
        captureView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        captureView.delegate = self
        captureView.captureSession.delegate = self
        view.addSubview(captureView)
        roomCaptureView = captureView
        statusLabel.text = "掃過牆面、門窗與柱面，包含柱面高處。\n完成後會自動辨識靠牆柱、角柱與獨立柱。"
        setupOverlayUI()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !isRunning, !isProcessing, !isCancelled, let roomCaptureView else { return }
        previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        roomCaptureView.captureSession.run(configuration: RoomCaptureSession.Configuration())
        isRunning = true
        meshStatusTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.isRunning else { return }
            let count = self.roomCaptureView?.captureSession.arSession.currentFrame?.anchors.filter { $0 is ARMeshAnchor }.count ?? 0
            self.statusLabel.text = "掃過牆角與柱面高處，獨立柱需繞柱補掃。\n網格 \(count) 區塊 · 完成後自動辨識柱子"
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
        if isBeingDismissed || navigationController?.isBeingDismissed == true {
            isCancelled = true
            stopSession()
        }
    }

    private func setupOverlayUI() {
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textColor = .white
        statusLabel.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        statusLabel.numberOfLines = 0
        statusLabel.textAlignment = .center
        statusLabel.font = .preferredFont(forTextStyle: .subheadline)
        statusLabel.layer.cornerRadius = 12
        statusLabel.clipsToBounds = true
        var configuration = UIButton.Configuration.filled()
        configuration.title = "完成掃描"
        configuration.image = UIImage(systemName: "checkmark")
        configuration.imagePadding = 8
        configuration.baseBackgroundColor = .systemBlue
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 16, leading: 28, bottom: 16, trailing: 28)
        doneButton.configuration = configuration
        doneButton.translatesAutoresizingMaskIntoConstraints = false
        doneButton.accessibilityIdentifier = "roomplan.finish"
        doneButton.addTarget(self, action: #selector(handleDone), for: .touchUpInside)
        view.addSubview(statusLabel)
        view.addSubview(doneButton)
        NSLayoutConstraint.activate([
            statusLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            statusLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            statusLabel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            statusLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 64),
            doneButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            doneButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20)
        ])
    }

    @objc private func handleDone() {
        guard isRunning, !isProcessing else { return }
        isProcessing = true
        doneButton.isEnabled = false
        statusLabel.text = "正在整理房間結構，請稍候…"
        if let anchors = roomCaptureView?.captureSession.arSession.currentFrame?.anchors {
            // Copy Metal-backed geometry before RoomPlan disposes its capture session.
            let snapshot = ColumnMeshSection.snapshotWithStatus(anchors: anchors.compactMap { $0 as? ARMeshAnchor })
            meshTriangles = snapshot.triangles
            meshWasLimited = snapshot.wasTruncated || snapshot.skippedAnchorCount > 0
        }
        if let session = roomCaptureView?.captureSession.arSession {
            if let configuration = session.configuration as? ARWorldTrackingConfiguration {
                gravityAligned = configuration.worldAlignment == .gravity || configuration.worldAlignment == .gravityAndHeading
                planeDetectionWasEnabled = !configuration.planeDetection.isEmpty
            } else { gravityAligned = false }
            if let frame = session.currentFrame, case .normal = frame.camera.trackingState { trackingWasNormal = true }
            else { trackingWasNormal = false }
        }
        stopSession()
    }

    @objc private func handleCancel() {
        isCancelled = true
        stopSession()
        dismiss(animated: true) { [onFinished] in onFinished?(nil) }
    }

    private func stopSession() {
        meshStatusTimer?.invalidate()
        meshStatusTimer = nil
        roomCaptureView?.captureSession.arSession.pause()
        guard isRunning else { return }
        isRunning = false
        roomCaptureView?.captureSession.stop()
    }

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        guard !isCancelled else { return false }
        if let error {
            DispatchQueue.main.async { [weak self] in self?.showScanError(error.localizedDescription) }
            return false
        }
        return true
    }

    func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: Error?) {
        guard let error else { return }
        DispatchQueue.main.async { [weak self] in
            self?.showScanError(error.localizedDescription)
        }
    }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isCancelled else { return }
            self.meshStatusTimer?.invalidate()
            self.meshStatusTimer = nil
            self.roomCaptureView?.captureSession.arSession.pause()
            self.isRunning = false
            if let error {
                self.showScanError(error.localizedDescription)
                return
            }
            guard !processedResult.walls.isEmpty else {
                self.showScanError("沒有辨識到牆面，請沿著牆面與牆角重新掃描。")
                return
            }
            UIApplication.shared.isIdleTimerDisabled = self.previousIdleTimerDisabled
            if let onFinished = self.onFinished {
                RoomPlanManager.shared.setCapturedRoom(processedResult)
                self.dismiss(animated: true) { onFinished(processedResult) }
            } else {
                let document = FloorPlanDocument(room: processedResult)
                let sectionY = document.suggestedColumnSectionY
                let triangles = self.meshTriangles
                let meshWasLimited = self.meshWasLimited
                let gravityAligned = self.gravityAligned, trackingWasNormal = self.trackingWasNormal
                let planeDetectionWasEnabled = self.planeDetectionWasEnabled
                self.meshTriangles = []
                let wallTops = document.elements.filter { $0.kind == .wall }
                    .map { Double($0.transform.columns.3.y + $0.height / 2) }.sorted()
                let upperY = (wallTops.isEmpty ? sectionY + 1.5 : wallTops[wallTops.count / 2] - 0.25)
                self.statusLabel.text = "正在辨識柱子並量測牆面傾角…"
                DispatchQueue.global(qos: .userInitiated).async {
                    let points = ColumnMeshSection.sample(triangles: triangles, sectionY: sectionY)
                    var payload = ColumnScanPayload(sectionY: sectionY, sectionPoints: points)
                    if upperY > sectionY + 0.5 {
                        payload.upperSectionY = upperY
                        payload.upperSectionPoints = ColumnMeshSection.sample(triangles: triangles, sectionY: upperY)
                    }
                    if meshWasLimited || points.count >= ColumnScanPayload.maximumSectionPoints {
                        payload.samplingNote = "網格資料較大或部分無法讀取，斷面已限制取樣；缺面時請補掃或手動輸入。"
                    }
                    payload = AutomaticColumnDetector.detect(document: document, payload: payload)
                    let inclination = WallInclinationAnalyzer.analyze(document: document, triangles: triangles,
                        gravityAligned: gravityAligned, trackingWasNormal: trackingWasNormal,
                        planeDetectionWasEnabled: planeDetectionWasEnabled, samplingWasLimited: meshWasLimited,
                        occlusions: processedResult.objects.compactMap { InclinationOcclusion(transform: $0.transform, dimensions: $0.dimensions) })
                    DispatchQueue.main.async { [weak self] in
                        guard let self, !self.isCancelled else { return }
                        // Replace the scanner so navigating back cannot restart an old ARSession.
                        self.navigationController?.setViewControllers([
                            RoomPlanResultViewController(room: processedResult, document: document, columnPayload: payload, inclinationReport: inclination)
                        ], animated: true)
                    }
                }
            }
        }
    }

    private func showScanError(_ message: String) {
        guard !isCancelled, presentedViewController == nil else { return }
        stopSession()
        UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
        let alert = UIAlertController(title: "無法完成掃描", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "返回首頁", style: .cancel) { [weak self] _ in self?.handleCancel() })
        alert.addAction(UIAlertAction(title: "重新掃描", style: .default) { [weak self] _ in
            guard let self else { return }
            // A fresh view/session avoids callbacks from the failed capture.
            self.isCancelled = true
            let replacement = RoomPlanScanViewController()
            replacement.onFinished = self.onFinished
            self.navigationController?.setViewControllers([replacement], animated: false)
        })
        present(alert, animated: true)
    }
}
