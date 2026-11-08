import UIKit
import ARKit
import SceneKit
import RoomPlan

// MARK: - [ViewController 主類別]
class ViewController: UIViewController, ARSCNViewDelegate, ARSessionDelegate {
    
    // MARK: - 1. 核心元件
    let scanner = LiDARScanner()
    var arView: ARSCNView!; var pipView: SCNView!; var modelView: SCNView!
    
    // UI 元件
    let infoLabel = UILabel()
    let autoScanSwitch = UISwitch(); let autoScanLabel = UILabel()
    let finishButton = UIButton(type: .system); let captureButton = UIButton(type: .system)
    let shareButton = UIButton(type: .system); let openButton = UIButton(type: .system)
    let roomPlanButton = UIButton(type: .system)
    let areaBadgeLabel = UILabel()
    let scanPauseButton = UIButton(type: .system)
    let measurementAxisControl = UISegmentedControl(items: ["自由", "水平", "垂直"])
    // 加在 UI 元件宣告那邊
    let toggleMeshButton = UIButton(type: .system)
    var modelDisplayMode: ModelDisplayMode = .pointCloudOnly
    
    // 左側整合工具列
    let toolsStackView = UIStackView()
    let viewModeButton = UIButton(type: .system); let measureDragButton = UIButton(type: .system)
    let measureTapButton = UIButton(type: .system); let dimensionButton = UIButton(type: .system)
    let centerButton = UIButton(type: .system); let qaButton = UIButton(type: .system); let clearButton = UIButton(type: .system)

    private enum AdaptiveLayoutMode {
        case regular
        case compactScanning
        case compactReview
    }
    private var activeLayoutMode: AdaptiveLayoutMode?
    private var commonLayoutConstraints: [NSLayoutConstraint] = []
    private var regularLayoutConstraints: [NSLayoutConstraint] = []
    private var compactSharedLayoutConstraints: [NSLayoutConstraint] = []
    private var compactScanningLayoutConstraints: [NSLayoutConstraint] = []
    private var compactReviewLayoutConstraints: [NSLayoutConstraint] = []
    private var captureButtonWidthConstraint: NSLayoutConstraint?
    private var captureButtonHeightConstraint: NSLayoutConstraint?
    private var finishButtonWidthConstraint: NSLayoutConstraint?
    private var finishButtonHeightConstraint: NSLayoutConstraint?
    private var scanPauseButtonWidthConstraint: NSLayoutConstraint?
    private var scanPauseButtonHeightConstraint: NSLayoutConstraint?
    private var measurementAxisWidthConstraint: NSLayoutConstraint?
    private var toolsStackWidthConstraint: NSLayoutConstraint?
    private var secondaryButtonWidthConstraints: [NSLayoutConstraint] = []
    
    // 狀態管理
    enum InteractionMode { case view, measureDrag, measureTap }
    enum ModelDisplayMode {
        case combined
        case meshOnly
        case pointCloudOnly
    }
    var currentMode: InteractionMode = .view
    var is2DMode = false; var isScanning = true
    var isScanPaused = false
    /// 點雲是主掃描；RoomPlan 只作為同一個 ARSession 內的背景輔助資料。
    let inlineRoomPlanEnabled = false
    /// RoomPlan 和 sceneDepth/mesh 同時跑在部分 iPad 上會把相機串流拖到卡住，所以預設改成手動啟動。
    private let autoStartInlineRoomPlan = false
    private let liveMeshPreviewEnabled = true
    private let liveMeshPreviewInterval: TimeInterval = 0.85
    private let livePointPreviewMaxPoints = 120_000
    private var lastSceneDepthWarningTime: TimeInterval = 0
    private var lastAutoScanOffWarningTime: TimeInterval = 0
    private var lastRoomPlanInstructionTime: TimeInterval = 0
    private var missingSceneDepthStartTime: TimeInterval?
    private var inlineRoomPlanStoppedForSceneDepthLoss = false
    private var sceneDepthAvailableFrames = 0
    private var sceneDepthMissingFrames = 0
    private var trackingLimitedFrames = 0
    private var trackingNotAvailableFrames = 0
    private var autoCaptureCount = 0
    private var manualCaptureCount = 0
    private var fastMotionFrames = 0
    private var lowPointDensityWarnings = 0
    private var scanStartTime = Date()
    private var lastMotionSampleTime: TimeInterval?
    private var lastMotionSampleTransform: simd_float4x4?
    private var lastScanGuidanceTime: TimeInterval = 0
    private var lastFootprintUpdateTime: TimeInterval = 0
    private var lastAreaBadgeUpdateTime: TimeInterval = 0
    private var lastLiveMeshUpdateByAnchor: [UUID: TimeInterval] = [:]
    private var livePointPreviewNode: SCNNode?
    private var livePointPreviewOrigin: SCNVector3?
    private var scanFootprintNode: SCNNode?

    enum ScanCaptureSource {
        case auto
        case manual
    }

    enum MeasurementPickSource {
        case mesh
        case pointCloud
    }

    enum MeasurementAxisMode: Int {
        case free = 0
        case horizontal = 1
        case vertical = 2
    }

    struct MeasurementPick {
        let position: SCNVector3
        let source: MeasurementPickSource
        let confidence: Float
        let inlierCount: Int
    }
    
    var measurePanGesture: UIPanGestureRecognizer!; var measureTapGesture: UITapGestureRecognizer!
    var currentDeviceNode: SCNNode?; var currentStartNode: SCNNode?
    var currentEndNode, currentLineNode, currentTextNode: SCNNode?
    var currentStartPick: MeasurementPick?
    var dragStartDepth: Float = 0.0
    
    // MARK: - 2. 生命週期
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Point Cloud 點雲掃描"
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "首頁", style: .plain, target: self, action: #selector(returnToHome))
        view.backgroundColor = .black
        setupUI()
        startScanningMode()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true {
            stopScanningSession()
        }
    }

    @objc private func returnToHome() {
        guard !scanner.globalPoints.isEmpty else {
            stopScanningSession()
            dismiss(animated: true)
            return
        }
        let alert = UIAlertController(title: "返回首頁？", message: "尚未匯出的點雲將不會保留。", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "繼續查看", style: .cancel))
        alert.addAction(UIAlertAction(title: "返回首頁", style: .destructive) { [weak self] _ in
            self?.stopScanningSession()
            self?.dismiss(animated: true)
        })
        present(alert, animated: true)
    }

    private func stopScanningSession() {
        isScanning = false
        isScanPaused = true
        arView?.delegate = nil
        arView?.session.delegate = nil
        arView?.session.pause()
        stopInlineRoomPlanIfNeeded()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateAdaptiveLayout()
    }
    
    // MARK: - 3. 掃描模式 (包含自動疊加圖層)
    func startScanningMode() {
        modelView?.removeFromSuperview(); modelView = nil
        arView?.removeFromSuperview(); pipView?.removeFromSuperview()
        
        scanner.reset(); MeshDataManager.shared.reset(); is2DMode = false
        if #available(iOS 16.0, *) { RoomPlanManager.shared.reset() }
        if #available(iOS 17.0, *) { SharedRoomPlanManager.shared.reset() }
        missingSceneDepthStartTime = nil
        inlineRoomPlanStoppedForSceneDepthLoss = false
        isScanPaused = false
        lastLiveMeshUpdateByAnchor.removeAll()
        currentDeviceNode = nil
        livePointPreviewNode?.removeFromParentNode()
        livePointPreviewNode = nil
        livePointPreviewOrigin = nil
        scanFootprintNode?.removeFromParentNode()
        scanFootprintNode = nil
        modelDisplayMode = .pointCloudOnly
        resetScanQualityCounters()
        autoScanSwitch.isOn = true
        autoScanSwitch.isEnabled = true
        captureButton.isEnabled = true
        measurementAxisControl.selectedSegmentIndex = MeasurementAxisMode.free.rawValue
        updateAreaBadge()
        scanPauseButton.setTitle("Ⅱ", for: .normal)
        arView = ARSCNView(frame: view.bounds); arView.delegate = self; arView.session.delegate = self
        arView.autoenablesDefaultLighting = true
        arView.preferredFramesPerSecond = 30
        arView.contentScaleFactor = 1
        view.insertSubview(arView, at: 0); setupPiPView()
        
        let config = ARWorldTrackingConfiguration()
        // 🔥 開啟網格重建 (這是關鍵)
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }
        
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }
        
        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        
        isScanning = true; toggleButtons(isScanning: true)
        updateInfo("📡 準備就緒，請慢慢移動 iPad 開始掃描")
        startInlineRoomPlanIfPossible()
        view.bringSubviewToFront(infoLabel)
    }
    
    func renderer(_ renderer: SCNSceneRenderer, didAdd node: SCNNode, for anchor: ARAnchor) {
        guard let meshAnchor = anchor as? ARMeshAnchor else { return }
        
        // 把網格存進管理員
        MeshDataManager.shared.update(anchor: meshAnchor)
        
        _ = replaceLiveMeshPreview(in: node, with: meshAnchor, force: true)
        DispatchQueue.main.async { self.updateAreaBadge(force: true) }
    }
    
    func renderer(_ renderer: SCNSceneRenderer, didUpdate node: SCNNode, for anchor: ARAnchor) {
        guard let meshAnchor = anchor as? ARMeshAnchor else { return }
        
        // 更新管理員中的網格
        MeshDataManager.shared.update(anchor: meshAnchor)

        if replaceLiveMeshPreview(in: node, with: meshAnchor, force: false) {
            DispatchQueue.main.async { self.updateAreaBadge() }
        }
    }

    func renderer(_ renderer: SCNSceneRenderer, didRemove node: SCNNode, for anchor: ARAnchor) {
        guard anchor is ARMeshAnchor else { return }
        MeshDataManager.shared.remove(anchorID: anchor.identifier)
    }

    func shouldRefreshLiveMeshPreview(for anchorID: UUID) -> Bool {
        let now = CACurrentMediaTime()
        if let last = lastLiveMeshUpdateByAnchor[anchorID], now - last < liveMeshPreviewInterval {
            return false
        }
        lastLiveMeshUpdateByAnchor[anchorID] = now
        return true
    }

    func replaceLiveMeshPreview(in node: SCNNode, with meshAnchor: ARMeshAnchor, force: Bool) -> Bool {
        guard liveMeshPreviewEnabled else { return false }
        if !force && !shouldRefreshLiveMeshPreview(for: meshAnchor.identifier) {
            return false
        }
        node.childNode(withName: "mesh_layer", recursively: false)?.removeFromParentNode()
        let geometry = MeshManager.createGeometry(from: meshAnchor.geometry)
        let meshNode = SCNNode(geometry: geometry)
        meshNode.name = "mesh_layer"
        node.addChildNode(meshNode)
        return true
    }
    func setupPiPView() {
        pipView = SCNView()
        pipView.translatesAutoresizingMaskIntoConstraints = false // 開啟 Auto Layout
        pipView.backgroundColor = .black
        pipView.layer.cornerRadius = 12
        pipView.layer.borderWidth = 3
        pipView.layer.borderColor = UIColor.systemRed.cgColor
        pipView.scene = SCNScene()
        pipView.allowsCameraControl = true
        pipView.autoenablesDefaultLighting = true

        let box = SCNBox(width: 0.05, height: 0.03, length: 0.08, chamferRadius: 0.005)
        box.firstMaterial?.diffuse.contents = UIColor.yellow
        currentDeviceNode = SCNNode(geometry: box)
        pipView.scene?.rootNode.addChildNode(currentDeviceNode!)

        let cam = SCNNode()
        cam.camera = SCNCamera()
        cam.position = SCNVector3(0, 0.5, 2.0)
        pipView.scene?.rootNode.addChildNode(cam)
        pipView.pointOfView = cam
        
        view.addSubview(pipView)
        
        // PiP View 佈局：動態寬高比，且放在自動掃描開關上方
        let safeArea = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            pipView.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -20),
            pipView.bottomAnchor.constraint(equalTo: autoScanSwitch.topAnchor, constant: -15),
            
            // 寬度設定為螢幕寬度的 30%，但最多不超過 200 (保護 iPad 不會太大)
            pipView.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.3),
            pipView.widthAnchor.constraint(lessThanOrEqualToConstant: 200),
            // 高度維持與寬度 1:1.3 的比例
            pipView.heightAnchor.constraint(equalTo: pipView.widthAnchor, multiplier: 1.3)
        ])
    }
    
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard isScanning else { return }
        currentDeviceNode?.simdTransform = frame.camera.transform
        guard !isScanPaused else { return }
        updateMotionQuality(frame: frame)

        switch frame.camera.trackingState {
        case .notAvailable:
            trackingNotAvailableFrames += 1
            showScanGuidanceIfNeeded("tracking 暫時不可用，請回到已掃過的重疊區域，慢慢接回梁柱與牆角。")
        case .limited:
            trackingLimitedFrames += 1
            showScanGuidanceIfNeeded("tracking limited 偏多，請放慢並保持 30-50% 重疊，避免只從單一角度掃梁柱。")
        case .normal:
            break
        }

        guard frame.sceneDepth != nil else {
            sceneDepthMissingFrames += 1
            handleMissingSceneDepthWhileScanning()
            if #available(iOS 17.0, *), SharedRoomPlanManager.shared.isRunning {
                updateRoomPlanAssistStatusIfNeeded()
                return
            }
            let now = CACurrentMediaTime()
            if now - lastSceneDepthWarningTime > 1.5 {
                lastSceneDepthWarningTime = now
                updateInfo("sceneDepth 不穩，請放慢、避開反光/直射光，梁底與柱面要多角度補掃")
            }
            return
        }
        sceneDepthAvailableFrames += 1
        missingSceneDepthStartTime = nil

        guard autoScanSwitch.isOn else {
            let now = CACurrentMediaTime()
            if now - lastAutoScanOffWarningTime > 1.5 {
                lastAutoScanOffWarningTime = now
                updateInfo("自動掃描未開啟")
            }
            return
        }

        if scanner.shouldAutoCapture(currentTransform: frame.camera.transform) {
            performScan(frame: frame, source: .auto)
        }
    }
    
    func performScan(frame: ARFrame, source: ScanCaptureSource = .auto) {
        guard frame.sceneDepth != nil else {
            updateInfo("沒有 sceneDepth，無法產生點雲")
            return
        }

        scanner.processFrame(frame: frame) { [weak self] pts, cls in
            guard let self = self, !pts.isEmpty else { return }
            let previewNode = PointCloudRenderer.createNode(points: pts, colors: cls)
            switch source {
            case .auto:
                self.autoCaptureCount += 1
            case .manual:
                self.manualCaptureCount += 1
            }
            if pts.count < 2_000 {
                self.lowPointDensityWarnings += 1
                self.showScanGuidanceIfNeeded("這段點雲密度偏低，請靠近必量面，慢慢補掃梁底、柱面與牆角。")
            } else {
                self.showCoverageGuidanceIfNeeded()
            }
            let captureCount = self.autoCaptureCount + self.manualCaptureCount
            DispatchQueue.main.async {
                self.pipView?.scene?.rootNode.addChildNode(previewNode)
                self.updateAreaBadge()
                self.updateScanFootprintOverlayIfNeeded()
                let guidance = captureCount % 4 == 0 ? "\n\(self.coverageGuidanceText(for: captureCount))" : ""
                self.updateInfo("成功收點，目前 point count：\(self.scanner.globalPoints.count)\(guidance)")
            }
        }
    }

    func updateLivePointPreview() {
        guard let pipView, !scanner.globalPoints.isEmpty else { return }
        if livePointPreviewOrigin == nil {
            livePointPreviewOrigin = currentPointCloudCenterForPiP()
        }
        let node = PointCloudRenderer.createPreviewNode(
            points: scanner.globalPoints,
            colors: scanner.globalColors,
            maxPointCount: livePointPreviewMaxPoints,
            origin: livePointPreviewOrigin
        )
        if let livePointPreviewNode {
            livePointPreviewNode.geometry = node.geometry
        } else {
            node.name = "live_point_preview"
            pipView.scene?.rootNode.addChildNode(node)
            livePointPreviewNode = node
        }
    }

    func currentPointCloudCenterForPiP() -> SCNVector3? {
        let points = scanner.globalPoints
        guard !points.isEmpty else { return nil }

        let sampleStride = max(1, points.count / livePointPreviewMaxPoints)
        var minX = Float.greatestFiniteMagnitude
        var maxX = -Float.greatestFiniteMagnitude
        var minY = Float.greatestFiniteMagnitude
        var maxY = -Float.greatestFiniteMagnitude
        var minZ = Float.greatestFiniteMagnitude
        var maxZ = -Float.greatestFiniteMagnitude

        for index in stride(from: 0, to: points.count, by: sampleStride) {
            let point = points[index]
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
            minZ = min(minZ, point.z)
            maxZ = max(maxZ, point.z)
        }

        guard
            minX.isFinite, maxX.isFinite,
            minY.isFinite, maxY.isFinite,
            minZ.isFinite, maxZ.isFinite
        else { return nil }

        return SCNVector3(
            (minX + maxX) * 0.5,
            minY,
            (minZ + maxZ) * 0.5
        )
    }

    func estimatedScanAreaSquareMeters() -> Double {
        let points = scanner.globalPoints
        guard points.count >= 20 else { return 0 }

        let sampleStride = max(1, points.count / 6_000)
        var minX = Float.greatestFiniteMagnitude
        var maxX = -Float.greatestFiniteMagnitude
        var minZ = Float.greatestFiniteMagnitude
        var maxZ = -Float.greatestFiniteMagnitude

        for index in stride(from: 0, to: points.count, by: sampleStride) {
            let point = points[index]
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minZ = min(minZ, point.z)
            maxZ = max(maxZ, point.z)
        }

        guard minX.isFinite, maxX.isFinite, minZ.isFinite, maxZ.isFinite else { return 0 }
        let width = maxX - minX
        let depth = maxZ - minZ
        guard width > 0, depth > 0 else { return 0 }

        return Double(width * depth)
    }

    func updateAreaBadge(force: Bool = false) {
        let now = CACurrentMediaTime()
        guard force || now - lastAreaBadgeUpdateTime > 0.5 else { return }
        lastAreaBadgeUpdateTime = now
        let area = estimatedScanAreaSquareMeters()
        let roundedArea = Int(area.rounded())
        let meshCount = MeshDataManager.shared.meshAnchorCount
        areaBadgeLabel.text = "▱  est \(roundedArea) m²\nmesh \(meshCount)"
    }

    func updateScanFootprintOverlayIfNeeded(force: Bool = false) {
        let now = CACurrentMediaTime()
        guard force || now - lastFootprintUpdateTime > 1.0 else { return }
        lastFootprintUpdateTime = now
        updateScanFootprintOverlay()
    }

    func updateScanFootprintOverlay() {
        guard let arView, scanner.globalPoints.count >= 20 else { return }

        let points = scanner.globalPoints
        let sampleStride = max(1, points.count / 4_000)
        var minX = Float.greatestFiniteMagnitude
        var maxX = -Float.greatestFiniteMagnitude
        var minY = Float.greatestFiniteMagnitude
        var minZ = Float.greatestFiniteMagnitude
        var maxZ = -Float.greatestFiniteMagnitude

        for index in stride(from: 0, to: points.count, by: sampleStride) {
            let point = points[index]
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            minZ = min(minZ, point.z)
            maxZ = max(maxZ, point.z)
        }

        guard
            minX.isFinite, maxX.isFinite,
            minY.isFinite,
            minZ.isFinite, maxZ.isFinite,
            maxX - minX > 0.15,
            maxZ - minZ > 0.15
        else { return }

        scanFootprintNode?.removeFromParentNode()
        let y = minY + 0.02
        let corners = [
            SCNVector3(minX, y, minZ),
            SCNVector3(maxX, y, minZ),
            SCNVector3(maxX, y, maxZ),
            SCNVector3(minX, y, maxZ)
        ]
        let root = SCNNode()
        root.name = "scan_footprint"

        for index in 0..<corners.count {
            let start = corners[index]
            let end = corners[(index + 1) % corners.count]
            let line = PointCloudRenderer.createLine(from: start, to: end, dist: distance(start, end))
            line.name = "scan_footprint"
            line.geometry?.firstMaterial?.diffuse.contents = UIColor.white
            line.geometry?.firstMaterial?.emission.contents = UIColor.white
            root.addChildNode(line)
        }

        scanFootprintNode = root
        arView.scene.rootNode.addChildNode(root)
    }

    func updateMotionQuality(frame: ARFrame) {
        let timestamp = frame.timestamp
        let currentTransform = frame.camera.transform

        defer {
            lastMotionSampleTime = timestamp
            lastMotionSampleTransform = currentTransform
        }

        guard
            let lastTime = lastMotionSampleTime,
            let lastTransform = lastMotionSampleTransform
        else { return }

        let dt = Float(timestamp - lastTime)
        guard dt > 0.01 else { return }

        let currentPosition = SIMD3<Float>(
            currentTransform.columns.3.x,
            currentTransform.columns.3.y,
            currentTransform.columns.3.z
        )
        let lastPosition = SIMD3<Float>(
            lastTransform.columns.3.x,
            lastTransform.columns.3.y,
            lastTransform.columns.3.z
        )
        let linearSpeed = simd_length(currentPosition - lastPosition) / dt

        let currentForward = simd_normalize(SIMD3<Float>(
            -currentTransform.columns.2.x,
            -currentTransform.columns.2.y,
            -currentTransform.columns.2.z
        ))
        let lastForward = simd_normalize(SIMD3<Float>(
            -lastTransform.columns.2.x,
            -lastTransform.columns.2.y,
            -lastTransform.columns.2.z
        ))
        let angularDelta = acos(min(max(simd_dot(currentForward, lastForward), -1.0), 1.0))
        let angularSpeed = angularDelta / dt

        if linearSpeed > 0.7 || angularSpeed > 1.8 {
            fastMotionFrames += 1
            showScanGuidanceIfNeeded("請放慢掃描速度；梁底、柱面、牆角要用重疊路徑慢慢掃。")
        }
    }

    func showCoverageGuidanceIfNeeded() {
        let captureCount = autoCaptureCount + manualCaptureCount
        guard captureCount > 0 else { return }
        showScanGuidanceIfNeeded(coverageGuidanceText(for: captureCount), interval: 7.0)
    }

    func coverageGuidanceText(for captureCount: Int) -> String {
        let prompts = [
            "請慢慢掃梁底，讓 mesh 有足夠三角面可量淨距。",
            "請繞柱面用多角度掃描，避免只抓到單一深度層。",
            "請提高/降低鏡頭補足高處與底部，保持 30-50% 重疊。",
            "請沿牆角與轉角補掃，讓平面偵測和 mesh raycast 更穩。"
        ]
        return prompts[captureCount % prompts.count]
    }

    func showScanGuidanceIfNeeded(_ text: String, interval: TimeInterval = 2.5) {
        let now = CACurrentMediaTime()
        guard now - lastScanGuidanceTime > interval else { return }
        lastScanGuidanceTime = now
        updateInfo(text)
    }
    

    // MARK: - Inline RoomPlan + PointCloud
    func startInlineRoomPlanIfPossible() {
        guard inlineRoomPlanEnabled else { return }
        guard autoStartInlineRoomPlan else {
            updateInfo("📡 點雲 + mesh 主掃描中；需要 RoomPlan 時按 🏠 手動啟動，避免一開始相機卡住")
            return
        }
        guard #available(iOS 17.0, *) else {
            updateInfo("📡 點雲掃描中；RoomPlan 共用 ARSession 需要 iOS 17+，可用 🏠 RoomPlan 分開掃")
            return
        }
        guard SharedRoomPlanManager.shared.start(with: arView.session) else {
            updateInfo("📡 點雲掃描中；此裝置不支援背景 RoomPlan 輔助")
            return
        }
        updateInfo("📡 點雲主掃描中；RoomPlan 以同一座標背景輔助")
    }

    func stopInlineRoomPlanIfNeeded() {
        guard inlineRoomPlanEnabled else { return }
        if #available(iOS 17.0, *) {
            SharedRoomPlanManager.shared.stopKeepingARSessionAlive()
        }
    }

    func resetScanQualityCounters() {
        sceneDepthAvailableFrames = 0
        sceneDepthMissingFrames = 0
        trackingLimitedFrames = 0
        trackingNotAvailableFrames = 0
        autoCaptureCount = 0
        manualCaptureCount = 0
        fastMotionFrames = 0
        lowPointDensityWarnings = 0
        scanStartTime = Date()
        lastMotionSampleTime = nil
        lastMotionSampleTransform = nil
        lastScanGuidanceTime = 0
        lastAreaBadgeUpdateTime = 0
    }

    func currentScanQualitySummary() -> ScanQualitySummary {
        let depthMissingRatio: String
        let totalDepthFrames = sceneDepthAvailableFrames + sceneDepthMissingFrames
        if totalDepthFrames > 0 {
            let ratio = Double(sceneDepthMissingFrames) / Double(totalDepthFrames)
            depthMissingRatio = String(format: "%.1f%% sceneDepth missing", ratio * 100.0)
        } else {
            depthMissingRatio = "no AR frames counted"
        }
        let weakTrackingFrames = trackingLimitedFrames + trackingNotAvailableFrames
        let weakTrackingRatio = totalDepthFrames > 0 ? Double(weakTrackingFrames) / Double(totalDepthFrames) : 0
        let captureCount = autoCaptureCount + manualCaptureCount
        let pointsPerCapture = captureCount > 0 ? Double(scanner.globalPoints.count) / Double(captureCount) : 0
        let fastMotionRatio = totalDepthFrames > 0 ? Double(fastMotionFrames) / Double(totalDepthFrames) : 0
        let qaPassed = scanner.globalPoints.count >= 100_000
            && MeshDataManager.shared.meshAnchorCount > 0
            && captureCount >= 5
            && weakTrackingRatio <= 0.1
            && fastMotionRatio <= 0.1
            && lowPointDensityWarnings <= max(2, captureCount / 3)

        return ScanQualitySummary(
            qa_passed: qaPassed,
            auto_capture_count: autoCaptureCount,
            manual_capture_count: manualCaptureCount,
            scene_depth_available_frames: sceneDepthAvailableFrames,
            scene_depth_missing_frames: sceneDepthMissingFrames,
            tracking_limited_frames: trackingLimitedFrames,
            tracking_not_available_frames: trackingNotAvailableFrames,
            fast_motion_frames: fastMotionFrames,
            low_point_density_warnings: lowPointDensityWarnings,
            mesh_anchor_count: MeshDataManager.shared.meshAnchorCount,
            point_density_points_per_capture: pointsPerCapture,
            recommended_overlap_percent: "30-50%",
            qa_note: "Scan slowly with overlapping passes. Pay attention to beam underside, column faces, corners, and high areas. \(depthMissingRatio).",
            coverage_focus: [
                "beam_underside",
                "column_faces_multi_angle",
                "wall_planes",
                "corners",
                "high_and_low_areas"
            ],
            scanner_role: "scan_app",
            target_devices: ["iPad Pro LiDAR", "iPhone Pro LiDAR"],
            pointcloud_source: "arkit_scene_depth",
            scan_workflow: "pointcloud_mesh_roomplan_zip_export"
        )
    }

    func scanQualityAssessment() -> (status: String, details: [String], recommendations: [String]) {
        let summary = currentScanQualitySummary()
        let pointCount = scanner.globalPoints.count
        let totalDepthFrames = summary.scene_depth_available_frames + summary.scene_depth_missing_frames
        let depthMissingRatio = totalDepthFrames > 0 ? Double(summary.scene_depth_missing_frames) / Double(totalDepthFrames) : 0
        let totalTrackingFrames = totalDepthFrames
        let weakTrackingFrames = summary.tracking_limited_frames + summary.tracking_not_available_frames
        let weakTrackingRatio = totalTrackingFrames > 0 ? Double(weakTrackingFrames) / Double(totalTrackingFrames) : 0
        let captureCount = summary.auto_capture_count + summary.manual_capture_count

        var warnings: [String] = []
        var recommendations: [String] = []

        if pointCount < 30_000 {
            warnings.append("點數偏少")
            recommendations.append("請針對梁底、柱面、牆面補掃正面、左斜、右斜三個視角。")
        } else if pointCount < 100_000 {
            warnings.append("點數普通")
            recommendations.append("梁柱距離與淨距區域建議再補一圈重疊掃描。")
        }

        if depthMissingRatio > 0.2 {
            warnings.append("sceneDepth 不穩")
            recommendations.append("避開直射窗光/反光面，保持距離穩定並慢速掃梁底與柱面。")
        }

        if weakTrackingRatio > 0.1 {
            warnings.append("tracking 不穩")
            recommendations.append("回到已掃過且特徵明顯的位置接續，保持 30-50% 重疊，不要硬掃低紋理白牆。")
        }

        if captureCount < 5 {
            warnings.append("收點次數偏少")
            recommendations.append("保持 30-50% 重疊，沿必量面多走幾段連續路徑。")
        }

        if summary.fast_motion_frames > max(10, totalDepthFrames / 10) {
            warnings.append("掃描速度偏快")
            recommendations.append("請放慢移動與轉身速度，梁底、柱面、高處與底部都要慢慢補足。")
        }

        if summary.low_point_density_warnings > max(2, captureCount / 3) {
            warnings.append("局部點雲密度不足")
            recommendations.append("請靠近必量面，從多角度補掃，避免 snap 抓到錯誤深度層。")
        }

        if summary.mesh_anchor_count == 0 {
            warnings.append("mesh anchors 不足")
            recommendations.append("請確認裝置支援 LiDAR Scene Reconstruction，並慢慢掃牆角、梁底與柱面。")
        } else if summary.mesh_anchor_count < 3 {
            warnings.append("mesh anchors 偏少")
            recommendations.append("請沿梁柱與牆角再補掃，讓 mesh triangle 足夠支援桌面端 raycast。")
        }

        if recommendations.isEmpty {
            recommendations.append("QA 看起來可進桌面端；仍請目視確認梁底、柱面、牆角沒有洞、重影或雙層。")
        }

        let status = warnings.isEmpty ? "QA 通過" : "QA 注意：\(warnings.joined(separator: "、"))"
        let details = [
            "point count: \(pointCount)",
            "sceneDepth: \(summary.scene_depth_available_frames) ok / \(summary.scene_depth_missing_frames) missing",
            String(format: "sceneDepth missing ratio: %.1f%%", depthMissingRatio * 100.0),
            "tracking limited/notAvailable: \(summary.tracking_limited_frames) / \(summary.tracking_not_available_frames)",
            String(format: "weak tracking ratio: %.1f%%", weakTrackingRatio * 100.0),
            "capture count auto/manual: \(summary.auto_capture_count) / \(summary.manual_capture_count)",
            "fast motion frames: \(summary.fast_motion_frames)",
            "low density warnings: \(summary.low_point_density_warnings)",
            String(format: "points per capture: %.0f", summary.point_density_points_per_capture),
            "mesh anchors: \(summary.mesh_anchor_count)",
            "metadata QA passed: \(summary.qa_passed)"
        ]

        return (status, details, recommendations)
    }

    func scanQualityStatusLine() -> String {
        scanQualityAssessment().status
    }

    func updateRoomPlanAssistStatusIfNeeded() {
        guard #available(iOS 17.0, *) else { return }
        let now = CACurrentMediaTime()
        guard now - lastRoomPlanInstructionTime > 1.5 else { return }
        lastRoomPlanInstructionTime = now
        updateInfo("RoomPlan 結構輔助掃描中\n\(roomPlanInstructionText(SharedRoomPlanManager.shared.latestInstruction))")
    }

    @available(iOS 17.0, *)
    func roomPlanInstructionText(_ instruction: RoomCaptureSession.Instruction) -> String {
        switch instruction {
        case .moveCloseToWall: return "請靠近牆面"
        case .moveAwayFromWall: return "請離牆遠一點"
        case .slowDown: return "請放慢移動速度"
        case .turnOnLight: return "請增加光線"
        case .lowTexture: return "牆面紋理不足，請換角度掃"
        case .normal: return "請沿著牆面、門窗慢慢掃；按完成建立結構"
        @unknown default: return "請沿著牆面、門窗慢慢掃；按完成建立結構"
        }
    }

    func handleMissingSceneDepthWhileScanning() {
        guard inlineRoomPlanEnabled, !inlineRoomPlanStoppedForSceneDepthLoss else { return }
        guard #available(iOS 17.0, *), SharedRoomPlanManager.shared.isRunning else { return }

        let now = CACurrentMediaTime()
        if missingSceneDepthStartTime == nil {
            missingSceneDepthStartTime = now
        }

        guard let start = missingSceneDepthStartTime, now - start > 2.0 else { return }
        SharedRoomPlanManager.shared.stopKeepingARSessionAlive()
        inlineRoomPlanStoppedForSceneDepthLoss = true
        updateInfo("RoomPlan 輔助已暫停，保留點雲 sceneDepth 掃描")
    }

    func resumePointCloudScanningWithoutReset() {
        guard let arView else {
            startScanningMode()
            return
        }

        let config = ARWorldTrackingConfiguration()
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }
        arView.session.delegate = self
        arView.session.run(config)
        isScanning = true
        toggleButtons(isScanning: true)
        updateInfo("📡 已回到點雲掃描，請移動 iPad 繼續收點")
    }

    // MARK: - 4. 模式切換邏輯 (核心修復：清理機制)
    @objc func handleFinish() {
        if #available(iOS 17.0, *), SharedRoomPlanManager.shared.isRunning, scanner.globalPoints.isEmpty {
            updateInfo("正在完成 RoomPlan 結構，完成後會回到同一 ARSession 收點雲...")
            SharedRoomPlanManager.shared.stopAndBuildFinalRoom { [weak self] room in
                guard let self = self else { return }
                DispatchQueue.main.async {
                    if let room {
                        self.updateInfo("RoomPlan 結構已取得，同一 ARSession 座標\n\(RoomPlanManager.shared.summary(for: room))\n請繼續掃點雲")
                    } else {
                        self.updateInfo("未取得 RoomPlan 結構；請繼續掃點雲")
                    }
                    self.resumePointCloudScanningWithoutReset()
                }
            }
            return
        }

        // 檢查是否有掃描到資料
        if scanner.globalPoints.isEmpty {
            // 🔥 加上這行：讓按鈕按下去時，UI 有反應告訴你為什麼不能完成
            updateInfo("⚠️ 尚未收集到點雲資料！\n請確認 sceneDepth 可用並移動 iPad 掃描")
            return
        }
        
        updateInfo("完成掃描，最終 point count：\(scanner.globalPoints.count)")
        if #available(iOS 17.0, *), inlineRoomPlanEnabled {
            SharedRoomPlanManager.shared.stopAndBuildFinalRoom { [weak self] room in
                guard let self = self else { return }
                DispatchQueue.main.async {
                    if let room {
                        self.updateInfo("RoomPlan 結構已取得，同座標輔助資料可輸出\n\(RoomPlanManager.shared.summary(for: room))")
                    } else {
                        self.updateInfo("完成掃描，最終 point count：\(self.scanner.globalPoints.count)\n未取得 RoomPlan 結構資料")
                    }
                }
            }
        } else {
            stopInlineRoomPlanIfNeeded()
        }
        isScanning = false
        toggleButtons(isScanning: false)
        
        let currentFrame = arView?.session.currentFrame
        // 抓取「所有」曾掃描過的網格
        let allAnchors = MeshDataManager.shared.allCapturedMeshAnchors()
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            let finalMeshNode = SCNNode()
            finalMeshNode.name = "mesh_layer"
            
            // 這裡會耗電，所以一定要在背景跑
            for anchor in allAnchors {
                // 使用 ColorizedMeshManager 進行強拷貝，避免 ARKit 釋放記憶體
                let baseGeometry = MeshManager.createGeometry(from: anchor.geometry)
                let geometry: SCNGeometry
                if let currentFrame {
                    geometry = ColorizedMeshManager.applyColorFromFrame(to: baseGeometry, using: anchor, and: currentFrame) ?? baseGeometry
                } else {
                    geometry = baseGeometry
                }
                let node = SCNNode(geometry: geometry)

                // 🔥 就是這行！一定要把網格從局部座標轉移到真實世界的錨點位置！
                node.simdTransform = anchor.transform

                finalMeshNode.addChildNode(node)
            }
            
            let cloudNode = PointCloudRenderer.createNode(points: self.scanner.globalPoints, colors: self.scanner.globalColors)
            cloudNode.name = "point_cloud_layer"
            
            let scene = SCNScene()
            scene.rootNode.addChildNode(cloudNode)
            scene.rootNode.addChildNode(finalMeshNode)
            
            DispatchQueue.main.async {
                // 1. 清理舊的掃描視圖
                self.modelView?.removeFromSuperview()
                self.arView?.session.pause()
                self.arView?.removeFromSuperview(); self.arView = nil
                self.pipView?.removeFromSuperview(); self.pipView = nil
                
                // 2. 🔥 關鍵修復：必須重新建立 modelView 實體！
                self.modelView = SCNView(frame: self.view.bounds)
                self.modelView.backgroundColor = .black
                self.modelView.autoenablesDefaultLighting = true
                self.view.insertSubview(self.modelView, at: 0)
                
                // 3. 重新綁定量測手勢
                self.measurePanGesture = UIPanGestureRecognizer(target: self, action: #selector(self.handlePan(_:)))
                self.modelView.addGestureRecognizer(self.measurePanGesture)
                self.measureTapGesture = UITapGestureRecognizer(target: self, action: #selector(self.handleTap(_:)))
                self.modelView.addGestureRecognizer(self.measureTapGesture)
                
                // 4. 預載 SceneKit 資源並顯示
                self.modelView.prepare([scene]) { _ in
                    DispatchQueue.main.async {
                        self.modelView.scene = scene
                        self.modelDisplayMode = .pointCloudOnly
                        self.applyModelDisplayMode()
                        self.selectViewMode() // 確保預設為視角模式
                        self.view.bringSubviewToFront(self.infoLabel)
                        self.updateInfo("完成掃描，已顯示點雲結果\npoint count：\(self.scanner.globalPoints.count)｜mesh 已保留：\(allAnchors.count)\n\(self.scanQualityStatusLine())")
                    }
                }
            }
        }
    }
    
    func updateToolbarAppearance() {
        let modeButtons = [viewModeButton, measureDragButton, measureTapButton]
        modeButtons.forEach { $0.setTitleColor(.white, for: .normal); $0.titleLabel?.font = .systemFont(ofSize: 15) }
        switch currentMode {
        case .view: viewModeButton.setTitleColor(.systemBlue, for: .normal); viewModeButton.titleLabel?.font = .boldSystemFont(ofSize: 16)
        case .measureDrag: measureDragButton.setTitleColor(.systemBlue, for: .normal); measureDragButton.titleLabel?.font = .boldSystemFont(ofSize: 16)
        case .measureTap: measureTapButton.setTitleColor(.systemBlue, for: .normal); measureTapButton.titleLabel?.font = .boldSystemFont(ofSize: 16)
        }
        dimensionButton.setTitleColor(is2DMode ? .systemBlue : .white, for: .normal)
    }
    
    // MARK: - 5. UI 設定
    func setupUI() {
        // 1. 基本樣式設定 (不設定 Frame)
        infoLabel.backgroundColor = UIColor(white: 0.1, alpha: 0.85); infoLabel.textColor = .white; infoLabel.textAlignment = .center; infoLabel.numberOfLines = 3; infoLabel.layer.cornerRadius = 10; infoLabel.clipsToBounds = true

        areaBadgeLabel.text = "▱  est 0 m²\nmesh 0"
        areaBadgeLabel.textColor = .black
        areaBadgeLabel.backgroundColor = UIColor.white.withAlphaComponent(0.92)
        areaBadgeLabel.numberOfLines = 2
        areaBadgeLabel.textAlignment = .center
        areaBadgeLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        areaBadgeLabel.layer.cornerRadius = 22
        areaBadgeLabel.clipsToBounds = true
        
        captureButton.setTitle("➕", for: .normal); captureButton.backgroundColor = .systemBlue; captureButton.layer.cornerRadius = 35 // 稍微放大變圓
        finishButton.layer.cornerRadius = 25
        scanPauseButton.setTitle("Ⅱ", for: .normal)
        scanPauseButton.setTitleColor(.white, for: .normal)
        scanPauseButton.titleLabel?.font = .systemFont(ofSize: 30, weight: .bold)
        scanPauseButton.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.82)
        scanPauseButton.layer.cornerRadius = 32
        scanPauseButton.layer.borderColor = UIColor.white.cgColor
        scanPauseButton.layer.borderWidth = 2
        scanPauseButton.addTarget(self, action: #selector(handlePauseScan), for: .touchUpInside)
        autoScanSwitch.onTintColor = .systemBlue
        autoScanSwitch.isOn = true
        autoScanLabel.text = "自動"; autoScanLabel.textColor = .white; autoScanLabel.font = .systemFont(ofSize: 16)
        captureButton.addTarget(self, action: #selector(handleManualCapture), for: .touchUpInside)
        
        [openButton, shareButton, roomPlanButton].forEach { $0.backgroundColor = .darkGray; $0.setTitleColor(.white, for: .normal); $0.layer.cornerRadius = 22 }
        openButton.setTitle("📂 開啟舊檔", for: .normal); openButton.addTarget(self, action: #selector(handleOpen), for: .touchUpInside)
        shareButton.setTitle("📤 輸出模型", for: .normal); shareButton.addTarget(self, action: #selector(handleShare), for: .touchUpInside)
        roomPlanButton.setTitle("🏠 RoomPlan", for: .normal); roomPlanButton.addTarget(self, action: #selector(handleRoomPlanScan), for: .touchUpInside)

        measurementAxisControl.selectedSegmentIndex = MeasurementAxisMode.free.rawValue
        measurementAxisControl.backgroundColor = UIColor(white: 0.08, alpha: 0.9)
        measurementAxisControl.selectedSegmentTintColor = .systemBlue
        measurementAxisControl.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .normal)
        measurementAxisControl.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .selected)
        measurementAxisControl.addTarget(self, action: #selector(handleMeasurementAxisChanged), for: .valueChanged)
        
        toolsStackView.axis = .vertical; toolsStackView.distribution = .fillEqually; toolsStackView.spacing = 10; toolsStackView.backgroundColor = UIColor(white: 0.15, alpha: 0.9); toolsStackView.layer.cornerRadius = 15; toolsStackView.layoutMargins = UIEdgeInsets(top: 15, left: 10, bottom: 15, right: 10); toolsStackView.isLayoutMarginsRelativeArrangement = true
        
        let toolButtons = [(toggleMeshButton, "☁️ 點雲", #selector(handleToggleMesh)), (viewModeButton, "🖐️ 視角", #selector(selectViewMode)), (measureDragButton, "📏 拖曳", #selector(selectMeasureDragMode)), (measureTapButton, "📍 點擊", #selector(selectMeasureTapMode)), (dimensionButton, "🗺️ 2D", #selector(toggleDimensionMode)), (centerButton, "🎯 回正", #selector(handleCenter)), (qaButton, "✅ QA", #selector(handleShowScanQA)), (clearButton, "🗑️ 清除", #selector(handleClearMeasurements))]
        
        for (btn, title, action) in toolButtons {
            btn.setTitle(title, for: .normal); btn.setTitleColor(.white, for: .normal); btn.contentHorizontalAlignment = .left; btn.titleEdgeInsets = UIEdgeInsets(top: 0, left: 5, bottom: 0, right: 0); btn.addTarget(self, action: action, for: .touchUpInside); toolsStackView.addArrangedSubview(btn)
        }
        
        // 2. 將所有元件加入 View 並開啟 Auto Layout
        let allViews: [UIView] = [infoLabel, areaBadgeLabel, captureButton, finishButton, scanPauseButton, autoScanSwitch, autoScanLabel, openButton, shareButton, roomPlanButton, measurementAxisControl, toolsStackView]
        allViews.forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false // 🔥 這是開啟 Auto Layout 的關鍵
            view.addSubview($0)
        }
        
        // 3. 設定響應式約束 (Constraints)
        let safeArea = view.safeAreaLayoutGuide
        let compactScanActionsGuide = UILayoutGuide()
        view.addLayoutGuide(compactScanActionsGuide)
        let captureWidth = captureButton.widthAnchor.constraint(equalToConstant: 70)
        let captureHeight = captureButton.heightAnchor.constraint(equalToConstant: 70)
        let finishWidth = finishButton.widthAnchor.constraint(equalToConstant: 110)
        let finishHeight = finishButton.heightAnchor.constraint(equalToConstant: 50)
        let pauseWidth = scanPauseButton.widthAnchor.constraint(equalToConstant: 64)
        let pauseHeight = scanPauseButton.heightAnchor.constraint(equalToConstant: 64)
        let axisWidth = measurementAxisControl.widthAnchor.constraint(equalToConstant: 250)
        let toolsWidth = toolsStackView.widthAnchor.constraint(equalToConstant: 105)
        let shareWidth = shareButton.widthAnchor.constraint(equalToConstant: 120)
        let openWidth = openButton.widthAnchor.constraint(equalToConstant: 120)
        let roomPlanWidth = roomPlanButton.widthAnchor.constraint(equalToConstant: 120)

        captureButtonWidthConstraint = captureWidth
        captureButtonHeightConstraint = captureHeight
        finishButtonWidthConstraint = finishWidth
        finishButtonHeightConstraint = finishHeight
        scanPauseButtonWidthConstraint = pauseWidth
        scanPauseButtonHeightConstraint = pauseHeight
        measurementAxisWidthConstraint = axisWidth
        toolsStackWidthConstraint = toolsWidth
        secondaryButtonWidthConstraints = [shareWidth, openWidth, roomPlanWidth]

        commonLayoutConstraints = [
            areaBadgeLabel.topAnchor.constraint(equalTo: safeArea.topAnchor, constant: 10),
            areaBadgeLabel.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: 20),
            areaBadgeLabel.widthAnchor.constraint(equalToConstant: 128),
            areaBadgeLabel.heightAnchor.constraint(equalToConstant: 56),

            // 頂部資訊列 (避開瀏海/動態島)
            infoLabel.topAnchor.constraint(equalTo: safeArea.topAnchor, constant: 10),
            infoLabel.leadingAnchor.constraint(equalTo: areaBadgeLabel.trailingAnchor, constant: 12),
            infoLabel.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -20),
            infoLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 64),
            
            // 左側工具列 (垂直置中)
            toolsStackView.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: 15),
            toolsStackView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            toolsWidth,

            captureWidth,
            captureHeight,
            finishWidth,
            finishHeight,
            pauseWidth,
            pauseHeight,
            measurementAxisControl.heightAnchor.constraint(equalToConstant: 38),

            shareWidth,
            shareButton.heightAnchor.constraint(equalToConstant: 45),
            openWidth,
            openButton.heightAnchor.constraint(equalToConstant: 45),
            roomPlanWidth,
            roomPlanButton.heightAnchor.constraint(equalToConstant: 45)
        ]

        regularLayoutConstraints = [
            // 底部中間：手動掃描按鈕
            captureButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            captureButton.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -20),

            measurementAxisControl.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            measurementAxisControl.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -86),
            axisWidth,

            // 底部左側：分享與開啟舊檔 (垂直排列)
            shareButton.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: 20),
            shareButton.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -20),
            openButton.leadingAnchor.constraint(equalTo: shareButton.leadingAnchor),
            openButton.bottomAnchor.constraint(equalTo: shareButton.topAnchor, constant: -10),
            roomPlanButton.leadingAnchor.constraint(equalTo: shareButton.leadingAnchor),
            roomPlanButton.bottomAnchor.constraint(equalTo: openButton.topAnchor, constant: -10),

            // 底部右側：完成/重來按鈕
            finishButton.trailingAnchor.constraint(equalTo: scanPauseButton.leadingAnchor, constant: -12),
            finishButton.centerYAnchor.constraint(equalTo: scanPauseButton.centerYAnchor),

            scanPauseButton.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -20),
            scanPauseButton.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -20),
            
            // 底部右側：自動掃描開關 (放在完成按鈕上方)
            autoScanSwitch.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -20),
            autoScanSwitch.bottomAnchor.constraint(equalTo: scanPauseButton.topAnchor, constant: -20),
            
            autoScanLabel.trailingAnchor.constraint(equalTo: autoScanSwitch.leadingAnchor, constant: -10),
            autoScanLabel.centerYAnchor.constraint(equalTo: autoScanSwitch.centerYAnchor)
        ]

        compactSharedLayoutConstraints = [
            measurementAxisControl.centerXAnchor.constraint(equalTo: safeArea.centerXAnchor),
            measurementAxisControl.bottomAnchor.constraint(equalTo: roomPlanButton.topAnchor, constant: -16),
            axisWidth,
            measurementAxisControl.leadingAnchor.constraint(greaterThanOrEqualTo: safeArea.leadingAnchor, constant: 16),
            measurementAxisControl.trailingAnchor.constraint(lessThanOrEqualTo: safeArea.trailingAnchor, constant: -16)
        ]

        compactScanningLayoutConstraints = [
            compactScanActionsGuide.leadingAnchor.constraint(equalTo: captureButton.leadingAnchor),
            compactScanActionsGuide.trailingAnchor.constraint(equalTo: scanPauseButton.trailingAnchor),
            compactScanActionsGuide.centerXAnchor.constraint(equalTo: safeArea.centerXAnchor),

            captureButton.trailingAnchor.constraint(equalTo: finishButton.leadingAnchor, constant: -10),
            scanPauseButton.leadingAnchor.constraint(equalTo: finishButton.trailingAnchor, constant: 10),
            captureButton.centerYAnchor.constraint(equalTo: scanPauseButton.centerYAnchor),
            finishButton.centerYAnchor.constraint(equalTo: scanPauseButton.centerYAnchor),
            scanPauseButton.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -20),

            openButton.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: 20),
            openButton.bottomAnchor.constraint(equalTo: scanPauseButton.topAnchor, constant: -18),

            autoScanSwitch.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -20),
            autoScanSwitch.bottomAnchor.constraint(equalTo: scanPauseButton.topAnchor, constant: -18),
            autoScanLabel.trailingAnchor.constraint(equalTo: autoScanSwitch.leadingAnchor, constant: -10),
            autoScanLabel.centerYAnchor.constraint(equalTo: autoScanSwitch.centerYAnchor)
        ]

        compactReviewLayoutConstraints = [
            shareButton.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: 20),
            shareButton.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -20),
            openButton.leadingAnchor.constraint(equalTo: shareButton.leadingAnchor),
            openButton.bottomAnchor.constraint(equalTo: shareButton.topAnchor, constant: -10),
            roomPlanButton.leadingAnchor.constraint(equalTo: shareButton.leadingAnchor),
            roomPlanButton.bottomAnchor.constraint(equalTo: openButton.topAnchor, constant: -10),

            finishButton.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -20),
            finishButton.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -20),
            captureButton.centerXAnchor.constraint(equalTo: safeArea.centerXAnchor),
            captureButton.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -20),
            scanPauseButton.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -20),
            scanPauseButton.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -20),
            autoScanSwitch.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -20),
            autoScanSwitch.bottomAnchor.constraint(equalTo: scanPauseButton.topAnchor, constant: -18),
            autoScanLabel.trailingAnchor.constraint(equalTo: autoScanSwitch.leadingAnchor, constant: -10),
            autoScanLabel.centerYAnchor.constraint(equalTo: autoScanSwitch.centerYAnchor)
        ]

        NSLayoutConstraint.activate(commonLayoutConstraints)
        updateAdaptiveLayout()
    }

    private var usesCompactUILayout: Bool {
        traitCollection.horizontalSizeClass == .compact || view.bounds.width < 600
    }

    private func updateAdaptiveLayout() {
        let nextMode: AdaptiveLayoutMode
        if usesCompactUILayout {
            nextMode = isScanning ? .compactScanning : .compactReview
        } else {
            nextMode = .regular
        }

        applyAdaptiveMetrics(for: nextMode)

        guard activeLayoutMode != nextMode else { return }

        NSLayoutConstraint.deactivate(regularLayoutConstraints)
        NSLayoutConstraint.deactivate(compactSharedLayoutConstraints)
        NSLayoutConstraint.deactivate(compactScanningLayoutConstraints)
        NSLayoutConstraint.deactivate(compactReviewLayoutConstraints)

        switch nextMode {
        case .regular:
            NSLayoutConstraint.activate(regularLayoutConstraints)
        case .compactScanning:
            NSLayoutConstraint.activate(compactScanningLayoutConstraints)
        case .compactReview:
            NSLayoutConstraint.activate(compactSharedLayoutConstraints + compactReviewLayoutConstraints)
        }

        activeLayoutMode = nextMode
    }

    private func applyAdaptiveMetrics(for mode: AdaptiveLayoutMode) {
        let compact = mode != .regular
        let safeWidth = max(view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right, 320)

        captureButtonWidthConstraint?.constant = compact ? 64 : 70
        captureButtonHeightConstraint?.constant = compact ? 64 : 70
        finishButtonWidthConstraint?.constant = compact ? 102 : 110
        finishButtonHeightConstraint?.constant = compact ? 48 : 50
        scanPauseButtonWidthConstraint?.constant = compact ? 60 : 64
        scanPauseButtonHeightConstraint?.constant = compact ? 60 : 64
        measurementAxisWidthConstraint?.constant = min(compact ? safeWidth - 32 : 250, 250)
        toolsStackWidthConstraint?.constant = compact ? 98 : 105
        secondaryButtonWidthConstraints.forEach { $0.constant = compact ? 116 : 120 }

        captureButton.layer.cornerRadius = (captureButtonHeightConstraint?.constant ?? 70) / 2
        finishButton.layer.cornerRadius = (finishButtonHeightConstraint?.constant ?? 50) / 2
        scanPauseButton.layer.cornerRadius = (scanPauseButtonHeightConstraint?.constant ?? 64) / 2

        let commandFontSize: CGFloat = compact ? 16 : 17
        [openButton, shareButton, roomPlanButton, finishButton].forEach {
            $0.titleLabel?.font = .systemFont(ofSize: commandFontSize, weight: .semibold)
        }
    }
    
    // 🔥 移到 setupUI 外面：新增的切換網格功能
    @objc func handleToggleMesh() {
        switch modelDisplayMode {
        case .combined:
            modelDisplayMode = .meshOnly
        case .meshOnly:
            modelDisplayMode = .pointCloudOnly
        case .pointCloudOnly:
            modelDisplayMode = .combined
        }

        applyModelDisplayMode()
        updateInfo("顯示模式：\(modelDisplayModeText())")
    }

    func applyModelDisplayMode() {
        modelView?.scene?.rootNode.enumerateChildNodes { (node, _) in
            if node.name == "point_cloud_layer" {
                node.isHidden = modelDisplayMode == .meshOnly
            } else if node.name == "mesh_layer" {
                node.isHidden = modelDisplayMode == .pointCloudOnly
            }
        }

        toggleMeshButton.setTitle(modelDisplayModeButtonTitle(), for: .normal)
    }

    func modelDisplayModeText() -> String {
        switch modelDisplayMode {
        case .combined:
            return "點雲 + mesh 建模"
        case .meshOnly:
            return "只看 mesh 建模"
        case .pointCloudOnly:
            return "只看點雲"
        }
    }

    func modelDisplayModeButtonTitle() -> String {
        switch modelDisplayMode {
        case .combined:
            return "🧊 疊合"
        case .meshOnly:
            return "🧱 Mesh"
        case .pointCloudOnly:
            return "☁️ 點雲"
        }
    }
    
    
    func toggleButtons(isScanning: Bool) {
        captureButton.isHidden = !isScanning; autoScanSwitch.isHidden = !isScanning; autoScanLabel.isHidden = !isScanning
        areaBadgeLabel.isHidden = !isScanning; scanPauseButton.isHidden = !isScanning
        measurementAxisControl.isHidden = isScanning
        toolsStackView.isHidden = isScanning; shareButton.isHidden = isScanning; roomPlanButton.isHidden = true; openButton.isHidden = false
        finishButton.setTitle(isScanning ? "👀 完成" : "🔄 重來", for: .normal); finishButton.backgroundColor = isScanning ? .systemGreen : .gray
        finishButton.removeTarget(nil, action: nil, for: .allEvents); finishButton.addTarget(self, action: isScanning ? #selector(handleFinish) : #selector(handleRestart), for: .touchUpInside)
        updateAdaptiveLayout()
        view.bringSubviewToFront(areaBadgeLabel)
        view.bringSubviewToFront(scanPauseButton)
        view.bringSubviewToFront(measurementAxisControl)
        view.bringSubviewToFront(finishButton)
        view.bringSubviewToFront(infoLabel)
    }
    
    // MARK: - 6. 功能方法與手勢 (略，與原版一致)
    @objc func selectViewMode() { currentMode = .view; modelView?.allowsCameraControl = true; measurePanGesture?.isEnabled = false; measureTapGesture?.isEnabled = false; updateInfo("🖐️ 視角模式"); updateToolbarAppearance() }
    @objc func selectMeasureDragMode() { currentMode = .measureDrag; modelView?.allowsCameraControl = false; measurePanGesture?.isEnabled = true; measureTapGesture?.isEnabled = false; updateInfo("📏 拖曳量測"); updateToolbarAppearance() }
    @objc func selectMeasureTapMode() { currentMode = .measureTap; modelView?.allowsCameraControl = false; measurePanGesture?.isEnabled = false; measureTapGesture?.isEnabled = true; updateInfo("📍 點擊量測"); updateToolbarAppearance() }
    @objc func handleRestart() {
        MeshDataManager.shared.reset() // 記得清理舊網格
        if #available(iOS 16.0, *) { RoomPlanManager.shared.reset() }
        if #available(iOS 17.0, *) { SharedRoomPlanManager.shared.reset() }
        startScanningMode()
    }
    @objc func handleShowScanQA() {
        let assessment = scanQualityAssessment()
        let message = """
        \(assessment.details.joined(separator: "\n"))

        建議：
        \(assessment.recommendations.map { "• \($0)" }.joined(separator: "\n"))
        """

        let alert = UIAlertController(title: assessment.status, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "知道了", style: .default))
        present(alert, animated: true)
    }
    @objc func handlePauseScan() {
        isScanPaused.toggle()
        scanPauseButton.setTitle(isScanPaused ? "▶" : "Ⅱ", for: .normal)
        captureButton.isEnabled = !isScanPaused
        autoScanSwitch.isEnabled = !isScanPaused

        if isScanPaused {
            updateInfo("掃描已暫停，可旋轉查看目前 mesh；再按 ▶ 繼續")
        } else {
            updateInfo("掃描繼續，請慢慢掃梁底、柱面與牆角")
        }
    }
    @objc func handleMeasurementAxisChanged() {
        updateInfo("量測模式：\(measurementAxisModeText())")
    }
    @objc func handleClearMeasurements() { UIImpactFeedbackGenerator(style: .medium).impactOccurred(); modelView?.scene?.rootNode.enumerateChildNodes { (n, _) in if n.name == "measurement" { n.removeFromParentNode() } }; updateInfo("🗑️ 量測已清除") }
    @objc func handleCenter() { guard let cameraNode = modelView?.pointOfView else { return }; SCNTransaction.begin(); SCNTransaction.animationDuration = 0.6; if is2DMode { cameraNode.position = SCNVector3(0, 5, 0); cameraNode.eulerAngles = SCNVector3(-Float.pi/2, 0, 0) } else { cameraNode.position = SCNVector3(0, 1.5, 4); cameraNode.eulerAngles = SCNVector3(-Float.pi/6, 0, 0) }; SCNTransaction.commit(); updateInfo("🎯 視角重設") }
    @objc func toggleDimensionMode() { guard let cameraNode = modelView?.pointOfView, let camera = cameraNode.camera else { return }; is2DMode.toggle(); SCNTransaction.begin(); SCNTransaction.animationDuration = 0.5; if is2DMode { camera.usesOrthographicProjection = true; camera.orthographicScale = 3.0; cameraNode.eulerAngles = SCNVector3(-Float.pi/2, 0, 0); dimensionButton.setTitle("🕋 3D", for: .normal) } else { camera.usesOrthographicProjection = false; cameraNode.eulerAngles = SCNVector3(-Float.pi/6, 0, 0); dimensionButton.setTitle("🗺️ 2D", for: .normal) }; SCNTransaction.commit(); updateToolbarAppearance() }
    @objc func handlePan(_ sender: UIPanGestureRecognizer) {
        let loc = sender.location(in: modelView)
        guard let scene = modelView?.scene else { return }

        switch sender.state {
        case .began:
            guard let pick = pickMeasurementPoint(at: loc) else { return }
            currentStartPick = pick
            currentStartNode = PointCloudRenderer.createSphere(at: pick.position, color: .yellow)
            scene.rootNode.addChildNode(currentStartNode!)
            dragStartDepth = modelView!.projectPoint(pick.position).z
            updateInfo("量測起點：\(pickSourceText(pick.source)) snap")

        case .changed:
            guard let startPick = currentStartPick else { return }
            let endPick = pickMeasurementPoint(at: loc)
            let endPosition = endPick?.position ?? modelView!.unprojectPoint(SCNVector3(Float(loc.x), Float(loc.y), dragStartDepth))
            updateMeasurementVisuals(start: startPick.position, end: endPosition, scene: scene)

        case .ended:
            guard let startPick = currentStartPick else {
                clearIncompleteMeasurement()
                return
            }
            guard let endPick = pickMeasurementPoint(at: loc) else {
                clearIncompleteMeasurement()
                currentStartPick = nil
                return
            }
            updateMeasurementVisuals(start: startPick.position, end: endPick.position, scene: scene)
            updateInfo(measurementQualityLine(start: startPick, end: endPick))
            currentStartPick = nil
            currentStartNode = nil
            currentEndNode = nil
            currentLineNode = nil
            currentTextNode = nil

        default:
            break
        }
    }

    @objc func handleTap(_ sender: UITapGestureRecognizer) {
        let loc = sender.location(in: modelView)
        guard let scene = modelView?.scene, let pick = pickMeasurementPoint(at: loc) else { return }

        if let startPick = currentStartPick {
            updateMeasurementVisuals(start: startPick.position, end: pick.position, scene: scene)
            updateInfo(measurementQualityLine(start: startPick, end: pick))
            currentStartPick = nil
            currentStartNode = nil
            currentEndNode = nil
            currentLineNode = nil
            currentTextNode = nil
        } else {
            currentStartPick = pick
            currentStartNode = PointCloudRenderer.createSphere(at: pick.position, color: .yellow)
            scene.rootNode.addChildNode(currentStartNode!)
            updateInfo("量測起點：\(pickSourceText(pick.source)) snap")
        }
    }
    func updateMeasurementVisuals(start: SCNVector3, end: SCNVector3, scene: SCNScene) {
        currentEndNode?.removeFromParentNode()
        currentLineNode?.removeFromParentNode()
        currentTextNode?.removeFromParentNode()

        let constrainedEnd = constrainedMeasurementEnd(start: start, end: end)
        let dist = distance(start, constrainedEnd)
        if dist < 0.005 { return }

        currentEndNode = PointCloudRenderer.createSphere(at: constrainedEnd, color: .red)
        scene.rootNode.addChildNode(currentEndNode!)
        currentLineNode = PointCloudRenderer.createLine(from: start, to: constrainedEnd, dist: dist)
        scene.rootNode.addChildNode(currentLineNode!)
        currentTextNode = PointCloudRenderer.createText(dist: dist, at: SCNVector3((start.x+constrainedEnd.x)/2, (start.y+constrainedEnd.y)/2, (start.z+constrainedEnd.z)/2))
        scene.rootNode.addChildNode(currentTextNode!)
    }

    func currentMeasurementAxisMode() -> MeasurementAxisMode {
        MeasurementAxisMode(rawValue: measurementAxisControl.selectedSegmentIndex) ?? .free
    }

    func constrainedMeasurementEnd(start: SCNVector3, end: SCNVector3) -> SCNVector3 {
        switch currentMeasurementAxisMode() {
        case .free:
            return end
        case .horizontal:
            return SCNVector3(end.x, start.y, end.z)
        case .vertical:
            return SCNVector3(start.x, end.y, start.z)
        }
    }

    func measurementAxisModeText() -> String {
        switch currentMeasurementAxisMode() {
        case .free:
            return "自由 3D"
        case .horizontal:
            return "水平距離"
        case .vertical:
            return "垂直高度"
        }
    }

    func pickMeasurementPoint(at loc: CGPoint) -> MeasurementPick? {
        if let meshPick = findBestMeshPick(at: loc) {
            return meshPick
        }

        return findBestPointCloudPick(at: loc)
    }

    func findBestMeshPick(at loc: CGPoint) -> MeasurementPick? {
        guard let mv = modelView else { return nil }

        let options: [SCNHitTestOption: Any] = [
            .ignoreHiddenNodes: false,
            .backFaceCulling: false,
            .boundingBoxOnly: false
        ]
        let hits = mv.hitTest(loc, options: options)

        guard let meshHit = hits.first(where: { isMeshHitNode($0.node) }) else {
            return nil
        }

        let point = meshHit.worldCoordinates
        let inliers = pointCloudInlierCount(around: point, radius: 0.035)
        let confidence = min(0.98, 0.84 + Float(min(inliers, 30)) / 200.0)
        return MeasurementPick(position: point, source: .mesh, confidence: confidence, inlierCount: inliers)
    }

    func isMeshHitNode(_ node: SCNNode) -> Bool {
        var current: SCNNode? = node
        while let node = current {
            if node.name == "mesh_layer" {
                return true
            }
            current = node.parent
        }
        return false
    }

    func findBestPointCloudPick(at loc: CGPoint) -> MeasurementPick? {
        var best: SCNVector3?
        var minDist: CGFloat = 1000
        guard let mv = modelView else { return nil }

        let points = scanner.globalPoints
        let sampleStride = max(1, points.count / 120_000)
        for index in stride(from: 0, to: points.count, by: sampleStride) {
            let point = points[index]
            let proj = mv.projectPoint(point)
            guard proj.z > 0 && proj.z < 1 else { continue }

            let d = pow(CGFloat(proj.x) - loc.x, 2) + pow(CGFloat(proj.y) - loc.y, 2)
            if d < minDist {
                minDist = d
                best = point
            }
        }

        guard let best else { return nil }
        let inliers = pointCloudInlierCount(around: best, radius: 0.025)
        return MeasurementPick(position: best, source: .pointCloud, confidence: 0.45, inlierCount: inliers)
    }

    func pointCloudInlierCount(around center: SCNVector3, radius: Float) -> Int {
        let points = scanner.globalPoints
        guard !points.isEmpty else { return 0 }

        let radiusSquared = radius * radius
        let sampleStride = max(1, points.count / 20_000)
        var count = 0

        for index in stride(from: 0, to: points.count, by: sampleStride) {
            let point = points[index]
            let dx = point.x - center.x
            let dy = point.y - center.y
            let dz = point.z - center.z
            if dx * dx + dy * dy + dz * dz <= radiusSquared {
                count += 1
            }
        }

        return count
    }

    func pickSourceText(_ source: MeasurementPickSource) -> String {
        switch source {
        case .mesh:
            return "mesh surface"
        case .pointCloud:
            return "point cloud fallback"
        }
    }

    func measurementQualityLine(start: MeasurementPick, end: MeasurementPick) -> String {
        let constrainedEnd = constrainedMeasurementEnd(start: start.position, end: end.position)
        let dist = distance(start.position, constrainedEnd)
        let confidence = min(start.confidence, end.confidence)
        let source = start.source == .mesh && end.source == .mesh
            ? "mesh raycast"
            : "point cloud fallback"
        let inliers = min(start.inlierCount, end.inlierCount)
        return String(format: "%@ %.1fcm｜%@｜confidence %.0f%%｜inliers %d", measurementAxisModeText(), dist * 100.0, source, confidence * 100.0, inliers)
    }

    func clearIncompleteMeasurement() {
        currentStartNode?.removeFromParentNode()
        currentEndNode?.removeFromParentNode()
        currentLineNode?.removeFromParentNode()
        currentTextNode?.removeFromParentNode()
        currentStartPick = nil
    }
    func updateInfo(_ text: String) { DispatchQueue.main.async { self.infoLabel.text = text } }
    func distance(_ a: SCNVector3, _ b: SCNVector3) -> Float { return sqrt(pow(a.x-b.x,2) + pow(a.y-b.y,2) + pow(a.z-b.z,2)) }
    @objc func handleManualCapture() {
        guard !isScanPaused else {
            updateInfo("掃描暫停中，按 ▶ 繼續後再收點")
            return
        }
        guard let frame = arView?.session.currentFrame else { return }
        performScan(frame: frame, source: .manual)
    }

    @objc func handleRoomPlanScan() {
        guard #available(iOS 16.0, *) else {
            updateInfo("⚠️ RoomPlan 需要 iOS 16 或以上")
            return
        }

        if #available(iOS 17.0, *), let arView {
            if SharedRoomPlanManager.shared.isRunning {
                updateInfo("正在完成 RoomPlan 結構，完成後會回到點雲掃描...")
                SharedRoomPlanManager.shared.stopAndBuildFinalRoom { [weak self] room in
                    DispatchQueue.main.async {
                        guard let self = self else { return }
                        if let room {
                            self.updateInfo("RoomPlan 結構已取得，同一 ARSession 座標\n\(RoomPlanManager.shared.summary(for: room))")
                        } else {
                            self.updateInfo("未取得 RoomPlan 結構")
                        }
                        self.resumePointCloudScanningWithoutReset()
                    }
                }
                return
            }

            guard SharedRoomPlanManager.shared.start(with: arView.session) else {
                updateInfo("此裝置不支援 RoomPlan 結構輔助")
                return
            }
            updateInfo("RoomPlan 結構輔助掃描中\n請沿著牆面、門窗慢慢掃；按完成建立結構")
            return
        }

        let shouldResumePointCloudScan = isScanning
        stopInlineRoomPlanIfNeeded()
        if isScanning {
            arView?.session.pause()
            isScanning = false
            updateInfo("🏠 進入 RoomPlan 重掃；完成後會回到點雲掃描")
        }

        let vc = RoomPlanScanViewController()
        vc.modalPresentationStyle = .fullScreen
        vc.onFinished = { [weak self] room in
            guard let self = self else { return }
            if room != nil {
                self.updateInfo(RoomPlanManager.shared.summary(for: room))
            } else {
                self.updateInfo("⚠️ RoomPlan 未完成或取消")
            }
            if shouldResumePointCloudScan {
                self.resumePointCloudScanningWithoutReset()
            }
        }
        present(vc, animated: true)
    }
    @objc func handleShare() {
        // 1. 檢查是否有資料可以分享
        if scanner.globalPoints.isEmpty {
            updateInfo("⚠️ 沒有可分享的掃描資料！")
            return
        }

        if MeshDataManager.shared.isEmpty {
            updateInfo("⚠️ 尚未取得 mesh，請慢慢補掃梁底、柱面與牆角後再分享")
            return
        }
        
        // 2. 提示使用者正在處理
        updateInfo("📦 正在打包 ZIP，請稍候...")
        shareButton.isEnabled = false // 暫時停用按鈕，防止狂按

        if #available(iOS 17.0, *), inlineRoomPlanEnabled,
           SharedRoomPlanManager.shared.isRunning || SharedRoomPlanManager.shared.isProcessingFinalRoom {
            updateInfo("📦 正在完成 RoomPlan 結構處理，再打包 ZIP...")
            SharedRoomPlanManager.shared.stopAndBuildFinalRoom { [weak self] _ in
                DispatchQueue.main.async {
                    self?.exportShareZip()
                }
            }
            return
        }

        exportShareZip()
    }

    func exportShareZip() {
        let scanQuality = currentScanQualitySummary()
        let scanDurationSeconds = Date().timeIntervalSince(scanStartTime)
        let meshAnchors = MeshDataManager.shared.sortedCapturedMeshAnchors()

        // 進入背景執行序做壓縮 (避免畫面卡住)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            // 新版：輸出 scan bundle ZIP；有 RoomPlan 結果時才附上 roomplan.json / roomplan.usdz。
            let capturedRoom: Any? = {
                if #available(iOS 16.0, *) {
                    return RoomPlanManager.shared.capturedRoom
                } else {
                    return nil
                }
            }()

            let zipURL: URL?
            if #available(iOS 16.0, *), let room = capturedRoom as? CapturedRoom {
                zipURL = ScanBundleManager.shared.exportBasicScanBundle(
                    points: self.scanner.globalPoints,
                    colors: self.scanner.globalColors,
                    meshAnchors: meshAnchors,
                    capturedRoom: room,
                    roomPlanCoordinateSource: RoomPlanManager.shared.coordinateSource,
                    scanQuality: scanQuality,
                    scanDurationSeconds: scanDurationSeconds,
                    baseName: "scan"
                )
            } else {
                zipURL = ScanBundleManager.shared.exportBasicScanBundle(
                    points: self.scanner.globalPoints,
                    colors: self.scanner.globalColors,
                    meshAnchors: meshAnchors,
                    capturedRoom: nil,
                    scanQuality: scanQuality,
                    scanDurationSeconds: scanDurationSeconds,
                    baseName: "scan"
                )
            }

            // 切回主執行序更新畫面與彈出分享
            DispatchQueue.main.async {
                self.shareButton.isEnabled = true
                
                if let finalURL = zipURL {
                    self.updateInfo("✅ 打包完成！請選擇分享方式")
                    
                    let vc = UIActivityViewController(activityItems: [finalURL], applicationActivities: nil)
                    
                    // 針對 iPad 的防閃退設定
                    if let popover = vc.popoverPresentationController {
                        popover.sourceView = self.shareButton
                        popover.sourceRect = self.shareButton.bounds
                    }
                    
                    self.present(vc, animated: true)
                } else {
                    self.updateInfo("❌ 打包失敗，請重試")
                }
            }
        }
    }
}

// MARK: - 7. 檔案讀取 (解決卡頓核心)
extension ViewController: UIDocumentPickerDelegate {
    @objc func handleOpen() { let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data, .json], asCopy: true); picker.delegate = self; present(picker, animated: true) }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        updateInfo("⏳ 正在開啟檔案，請稍候...")
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let access = url.startAccessingSecurityScopedResource()
            
            // ✨ 重點：根據副檔名選擇讀取方式
            let loadedData: (points: [SCNVector3], colors: [SCNVector3])?
            
            if url.pathExtension.lowercased() == "ply" {
                loadedData = ScanDataManager.shared.loadPLY(from: url)
            } else {
                loadedData = ScanDataManager.shared.loadScan(from: url)
            }
            
            if access { url.stopAccessingSecurityScopedResource() }
            
            DispatchQueue.main.async {
                if let data = loadedData {
                    self.scanner.globalPoints = data.points
                    self.scanner.globalColors = data.colors
                    self.handleFinish() // 重新觸發渲染
                    self.updateInfo("✅ 成功載入 (\(data.points.count) 點)")
                } else {
                    self.updateInfo("❌ 讀取失敗：檔案格式不符或損壞")
                }
            }
        }
    }
}
