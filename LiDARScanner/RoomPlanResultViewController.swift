import UIKit
import SceneKit
import RoomPlan

final class RoomPlanResultViewController: UIViewController, UIScrollViewDelegate, UITableViewDataSource, UITableViewDelegate {
    private let room: CapturedRoom?
    private var document: FloorPlanDocument
    private var columnPayload: ColumnScanPayload
    private let sourceFile: ImportedScanFile?
    private let inclinationReport: WallInclinationReport?
    private lazy var inclinationButton: UIBarButtonItem = {
        let item = UIBarButtonItem(title: "傾角", style: .plain, target: self, action: #selector(openInclination))
        item.accessibilityIdentifier = "roomplan.inclination"
        item.accessibilityLabel = "牆面傾角"
        return item
    }()
    private enum DisplayMode: Int { case model, plan, elevation, components }
    private let modeControl = UISegmentedControl(items: ["3D 模型", "2D 平面圖", "立面圖", "構件清單"])
    private let modelView = SCNView()
    private let modelStatus = UILabel()
    private let scrollView = UIScrollView()
    private let canvas: FloorPlanCanvasView
    private let elevationView: WallElevationView
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let selectionLabel = UILabel()
    private let rescanButton = UIButton(type: .system)
    private let columnButton = UIButton(type: .system)
    private let summaryLabel = UILabel()
    private let legendLabel = UILabel()
    private let actionsRow = UIStackView()
    private var exportNavigationButton: UIBarButtonItem?
    private lazy var compactColumnButton: UIBarButtonItem = {
        let item = UIBarButtonItem(title: "柱位", style: .plain, target: self, action: #selector(openColumns))
        item.accessibilityIdentifier = "roomplan.columns.compact"
        return item
    }()
    private var resultStack: UIStackView?
    private var compactLayout = false
    private var isExporting = false
    private var isDetectingColumns = false
    private var columnsHaveChanges = false
    private var previewFolder: URL?

    convenience init(room: CapturedRoom) {
        self.init(room: room, document: FloorPlanDocument(room: room))
    }

    init(room: CapturedRoom? = nil, document: FloorPlanDocument, sourceFile: ImportedScanFile? = nil,
         columnPayload: ColumnScanPayload? = nil, inclinationReport: WallInclinationReport? = nil) {
        self.room = room
        let columns = columnPayload ?? sourceFile?.columnPayload
            ?? ColumnScanPayload(sectionY: document.suggestedColumnSectionY, columns: document.columns)
        var completeDocument = document
        completeDocument.columns = columns.columns
        self.document = completeDocument
        self.columnPayload = columns
        self.sourceFile = sourceFile
        self.inclinationReport = inclinationReport ?? sourceFile?.inclinationReport
        canvas = FloorPlanCanvasView(document: completeDocument)
        elevationView = WallElevationView(document: completeDocument)
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let previewFolder { try? FileManager.default.removeItem(at: previewFolder) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = sourceFile == nil ? "RoomPlan 結果" : "已儲存的 RoomPlan"
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--columns-preview") { title = "柱位範例（非實測）" }
        if ProcessInfo.processInfo.arguments.contains("--automatic-columns-preview") { title = "自動辨識範例（非實測）" }
        if ProcessInfo.processInfo.arguments.contains("--wall-inclination-preview") { title = "傾角範例（非實測）" }
        #endif
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "首頁", style: .plain, target: self, action: #selector(goHome))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "匯出", style: .plain, target: self, action: #selector(chooseExport))
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "roomplan.export"
        exportNavigationButton = navigationItem.rightBarButtonItem
        navigationItem.rightBarButtonItems = [exportNavigationButton!, inclinationButton]
        setupUI()
        prepareModel()
        automaticallyDetectColumnsIfNeeded()
    }

    private func setupUI() {
        let stack = UIStackView()
        resultStack = stack
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let summary = summaryLabel
        summary.accessibilityIdentifier = "roomplan.summary"
        summary.text = document.summary
        summary.font = .preferredFont(forTextStyle: .subheadline)
        summary.textColor = .secondaryLabel
        summary.numberOfLines = 0
        modeControl.selectedSegmentIndex = 0
        modeControl.apportionsSegmentWidthsByContent = true
        modeControl.accessibilityIdentifier = "roomplan.displayMode"
        modeControl.addTarget(self, action: #selector(changeMode), for: .valueChanged)
        let content = UIView()
        content.setContentHuggingPriority(UILayoutPriority(1), for: .vertical)
        content.clipsToBounds = true
        content.layer.cornerRadius = 14
        content.backgroundColor = .secondarySystemBackground
        modelView.backgroundColor = .secondarySystemBackground
        modelView.allowsCameraControl = true
        modelView.autoenablesDefaultLighting = true
        modelView.accessibilityIdentifier = "roomplan.model"
        modelStatus.numberOfLines = 0
        modelStatus.textAlignment = .center
        modelStatus.font = .preferredFont(forTextStyle: .body)
        modelStatus.text = "正在準備 3D 模型…"
        modelStatus.accessibilityIdentifier = "roomplan.modelStatus"
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 5
        scrollView.delegate = self
        scrollView.backgroundColor = .white
        scrollView.isHidden = true
        scrollView.addSubview(canvas)
        canvas.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            canvas.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            canvas.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            canvas.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        ])
        canvas.onSelect = { [weak self] element in self?.showDetails(element) }
        canvas.onSelectColumn = { [weak self] column in
            self?.selectionLabel.text = Self.columnDetails(column)
        }
        elevationView.isHidden = true
        elevationView.onElevationChanged = { [weak self] elevation in
            self?.canvas.selectedID = elevation.walls.count == 1 ? elevation.walls.first?.id : nil
            self?.selectionLabel.text = elevation.details
        }
        elevationView.onOpeningSelected = { [weak self] opening in
            if let opening {
                self?.canvas.selectedID = opening.id
                self?.selectionLabel.text = opening.details
            } else {
                self?.canvas.selectedID = nil
                self?.selectionLabel.text = self?.elevationView.currentElevation.details
            }
        }
        tableView.dataSource = self
        tableView.delegate = self
        tableView.isHidden = true
        tableView.accessibilityIdentifier = "roomplan.components"
        for subview in [modelView, scrollView, elevationView, tableView, modelStatus] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(subview)
            NSLayoutConstraint.activate([
                subview.topAnchor.constraint(equalTo: content.topAnchor),
                subview.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                subview.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                subview.trailingAnchor.constraint(equalTo: content.trailingAnchor)
            ])
        }
        modelStatus.isUserInteractionEnabled = false
        selectionLabel.text = "「2D 平面圖」可縮放與點選構件；「立面圖」可逐面牆查看門窗高度。"
        if !columnPayload.columns.isEmpty {
            selectionLabel.text = "柱以量測高度的斷面顯示；點「柱位與柱距」可編輯尺寸與查看淨距。"
        }
        selectionLabel.numberOfLines = 0
        selectionLabel.font = .preferredFont(forTextStyle: .subheadline)
        selectionLabel.accessibilityIdentifier = "roomplan.selection"
        let legend = legendLabel
        legend.text = "牆 W · 門 D · 窗 F · 開口 O · 柱 C｜單位 m\n\(document.drawingNote)"
        legend.numberOfLines = 0
        legend.font = .preferredFont(forTextStyle: .caption1)
        legend.textColor = .secondaryLabel
        var configuration = UIButton.Configuration.tinted()
        configuration.title = "重新掃描"
        configuration.image = UIImage(systemName: "arrow.clockwise")
        configuration.imagePadding = 8
        configuration.cornerStyle = .capsule
        rescanButton.configuration = configuration
        rescanButton.addTarget(self, action: #selector(rescan), for: .touchUpInside)
        rescanButton.accessibilityIdentifier = "roomplan.rescan"
        rescanButton.isHidden = sourceFile != nil
        columnButton.configuration = .filled()
        columnButton.accessibilityIdentifier = "roomplan.columns"
        columnButton.addTarget(self, action: #selector(openColumns), for: .touchUpInside)
        updateColumnButton()
        let actions = actionsRow
        actions.addArrangedSubview(columnButton)
        actions.addArrangedSubview(rescanButton)
        actions.spacing = 12
        actions.distribution = .fillEqually
        actions.setContentHuggingPriority(.required, for: .vertical)
        [summary, modeControl, content, selectionLabel, legend, actions].forEach { stack.addArrangedSubview($0) }
        summary.setContentCompressionResistancePriority(.required, for: .vertical)
        selectionLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        legend.setContentCompressionResistancePriority(.required, for: .vertical)
        // Charts take the remaining height; labels and buttons retain their
        // intrinsic heights even when a hidden page has its own minimum size.
        [summary, modeControl, selectionLabel, columnButton, legend, rescanButton].forEach {
            $0.setContentHuggingPriority(.required, for: .vertical)
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16)
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let compact = view.bounds.width > view.bounds.height
        guard compactLayout != compact else { return }
        compactLayout = compact
        summaryLabel.isHidden = compact
        legendLabel.isHidden = compact
        actionsRow.isHidden = compact
        if let exportNavigationButton {
            navigationItem.rightBarButtonItems = compact ? [exportNavigationButton, inclinationButton, compactColumnButton] : [exportNavigationButton, inclinationButton]
        }
        selectionLabel.numberOfLines = compact ? 2 : 0
        resultStack?.spacing = compact ? 6 : 12
    }

    private func updateColumnButton() {
        columnButton.setTitle("柱位與柱距（\(columnPayload.columns.count)）", for: .normal)
    }
    @objc private func openInclination() {
        guard !isExporting else { return }
        navigationController?.pushViewController(WallInclinationViewController(document: document,
            report: inclinationReport, selectedWallID: canvas.selectedID), animated: true)
    }
    private static func columnDetails(_ column: RoomColumn) -> String {
        String(format: "%@ %@ · %@寬 %.3f × 深 %.3f m · %@\n%@ · %@",
               column.label, column.kindTitle, column.isPartial ? "外露" : "", column.width, column.depth,
               column.isConfirmed ? "已確認" : "待確認", column.source.title,
               column.isPartial ? "背面未觀測；完整柱心未知" : "柱高" + (column.height.map { String(format: " %.3f m", $0) } ?? "未量測"))
    }
    private func automaticallyDetectColumnsIfNeeded() {
        if columnPayload.automaticDetectionVersion == AutomaticColumnDetector.currentVersion {
            showAutomaticDetectionResult()
            return
        }
        isDetectingColumns = true
        columnButton.isEnabled = false; exportNavigationButton?.isEnabled = false
        selectionLabel.text = "正在自動辨識柱子…"
        let input = columnPayload, plan = document
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let updated = AutomaticColumnDetector.detect(document: plan, payload: input)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isDetectingColumns = false
                self.columnButton.isEnabled = true; self.exportNavigationButton?.isEnabled = true
                self.applyColumns(updated)
                self.showAutomaticDetectionResult()
            }
        }
    }
    private func showAutomaticDetectionResult() {
        guard let message = columnPayload.automaticDetectionMessage else { return }
        selectionLabel.text = message
        if columnPayload.columns.contains(where: { $0.detection != nil }) {
            modeControl.selectedSegmentIndex = DisplayMode.plan.rawValue
            changeMode()
        }
    }
    private func applyColumns(_ updated: ColumnScanPayload) {
        columnPayload = updated
        document.columns = updated.columns
        canvas.document = document
        summaryLabel.text = document.summary
        tableView.reloadData()
        updateColumnButton()
        updateColumnModel()
    }
    @objc private func openColumns() {
        guard !isExporting, !isDetectingColumns else { return }
        let editor = ColumnEditorViewController(document: document, payload: columnPayload) { [weak self] updated in
            guard let self else { return }
            self.columnsHaveChanges = true
            self.applyColumns(updated)
        }
        navigationController?.pushViewController(editor, animated: true)
    }

    /// A section ring conveys known geometry without inventing column base or height.
    private func updateColumnModel() {
        guard let scene = modelView.scene else { return }
        scene.rootNode.childNode(withName: "column_sections", recursively: false)?.removeFromParentNode()
        let group = SCNNode(); group.name = "column_sections"
        for column in columnPayload.columns {
            let vertices = column.visibleOutline.map { SCNVector3(Float($0.x), Float(column.sectionY), Float($0.z)) }
            let source = SCNGeometrySource(vertices: vertices)
            let indices: [Int32] = (0..<(vertices.count - 1)).flatMap { [Int32($0), Int32($0 + 1)] }
            let element = SCNGeometryElement(indices: indices, primitiveType: .line)
            let geometry = SCNGeometry(sources: [source], elements: [element])
            let material = SCNMaterial()
            material.diffuse.contents = column.isConfirmed ? UIColor.systemIndigo : UIColor.systemOrange
            material.lightingModel = .constant
            material.readsFromDepthBuffer = false
            geometry.materials = [material]
            group.addChildNode(SCNNode(geometry: geometry))
            let text = SCNText(string: column.label, extrusionDepth: 0)
            text.font = .systemFont(ofSize: 0.16, weight: .bold)
            text.firstMaterial = material
            let tag = SCNNode(geometry: text)
            tag.position = SCNVector3(Float(column.center.x), Float(column.sectionY + 0.12), Float(column.center.z))
            tag.constraints = [SCNBillboardConstraint()]
            group.addChildNode(tag)
        }
        scene.rootNode.addChildNode(group)
    }

    @objc private func changeMode() {
        let mode = DisplayMode(rawValue: modeControl.selectedSegmentIndex) ?? .model
        modelView.isHidden = mode != .model
        modelStatus.isHidden = modelView.isHidden || modelView.scene != nil
        scrollView.isHidden = mode != .plan
        elevationView.isHidden = mode != .elevation
        tableView.isHidden = mode != .components
        if mode == .elevation {
            selectionLabel.text = elevationView.selectedOpening?.details ?? elevationView.currentElevation.details
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { canvas }

    private func showDetails(_ element: FloorPlanDocument.Element) {
        canvas.selectedID = element.id
        elevationView.focus(on: element.id)
        selectionLabel.text = "\(element.label)\n\(element.dimensionsText)"
        if element.kind == .wall, let value = inclinationReport?.walls.first(where: { $0.id == element.id }) {
            selectionLabel.text! += value.tiltDegrees.map { String(format: "\n重力偏垂估計 %.2f°；詳見「傾角」", $0) } ?? "\n傾角資料不足；詳見「傾角」"
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { document.elements.count + document.columns.count }
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        if indexPath.row >= document.elements.count {
            let column = document.columns[indexPath.row - document.elements.count]
            cell.textLabel?.text = "柱 \(column.label)"
            cell.detailTextLabel?.text = Self.columnDetails(column)
            cell.detailTextLabel?.numberOfLines = 0
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityIdentifier = "component.\(column.label)"
            return cell
        }
        let element = document.elements[indexPath.row]
        cell.textLabel?.text = element.label
        cell.textLabel?.textColor = .label
        cell.detailTextLabel?.text = element.dimensionsText
        cell.accessoryType = .disclosureIndicator
        cell.accessibilityIdentifier = "component.\(element.label.split(separator: " ").last ?? "")"
        return cell
    }
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if indexPath.row >= document.elements.count {
            let column = document.columns[indexPath.row - document.elements.count]
            canvas.selectedID = column.id
            selectionLabel.text = Self.columnDetails(column)
            modeControl.selectedSegmentIndex = DisplayMode.plan.rawValue
            changeMode()
            return
        }
        showDetails(document.elements[indexPath.row])
        modeControl.selectedSegmentIndex = DisplayMode.plan.rawValue
        changeMode()
    }

    private func prepareModel() {
        guard let room else {
            #if DEBUG
            let scene = SCNScene()
            for element in document.elements {
                let box = SCNBox(width: CGFloat(element.length), height: CGFloat(element.height), length: 0.06, chamferRadius: 0)
                box.firstMaterial?.diffuse.contents = element.kind.color.withAlphaComponent(0.65)
                let node = SCNNode(geometry: box)
                node.simdTransform = element.transform
                scene.rootNode.addChildNode(node)
            }
            showModel(scene)
            #endif
            return
        }
        let document = document, cachedModelURL = savedModelURL, openedSource = sourceFile
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer { withExtendedLifetime(openedSource) {} }
            var temporaryFolder: URL?
            do {
                let folder = try RoomPlanExportManager.makeFolder()
                temporaryFolder = folder
                let scene: SCNScene, usedStructuralPreview: Bool
                var structuralBounds: (min: SCNVector3, max: SCNVector3)?
                do {
                    let url = try cachedModelURL ?? RoomPlanExportManager.writeRoom(room, format: .usdz, folder: folder)
                    scene = try SCNScene(url: url, options: nil)
                    usedStructuralPreview = false
                } catch {
                    var structuralDocument = document
                    structuralDocument.columns = []
                    let url = try RoomPlanCADExporter.write(document: structuralDocument, drawing: .model, folder: folder)
                    let cad = try SavedCADDocument(data: Data(contentsOf: url))
                    scene = SavedScanSceneBuilder.cad(cad)
                    structuralBounds = cad.bounds
                    usedStructuralPreview = true
                }
                DispatchQueue.main.async {
                    guard let self else { try? FileManager.default.removeItem(at: folder); return }
                    self.previewFolder = folder
                    if let structuralBounds {
                        self.view.layoutIfNeeded()
                        SavedScanSceneBuilder.fitCamera(scene: scene, view: self.modelView, bounds: structuralBounds)
                        self.modelStatus.isHidden = true
                        self.updateColumnModel()
                    } else { self.showModel(scene) }
                    if usedStructuralPreview && self.modeControl.selectedSegmentIndex == DisplayMode.model.rawValue {
                        self.selectionLabel.text = "3D 目前顯示結構面片；可切換平面圖與構件清單查看尺寸。"
                    }
                }
            } catch {
                if let temporaryFolder { try? FileManager.default.removeItem(at: temporaryFolder) }
                DispatchQueue.main.async {
                    self?.modelStatus.text = "3D 模型暫時無法顯示：\(error.localizedDescription)\n仍可查看與匯出平面圖。"
                }
            }
        }
    }

    private var savedModelURL: URL? {
        if let sourceFile, case .room(_, let url) = sourceFile.content { return url }
        return nil
    }

    private func showModel(_ scene: SCNScene) {
        let bounds = scene.rootNode.boundingBox
        let center = SCNVector3((bounds.min.x + bounds.max.x) / 2,
                               (bounds.min.y + bounds.max.y) / 2, (bounds.min.z + bounds.max.z) / 2)
        let extent = max(2, max(bounds.max.x - bounds.min.x, max(bounds.max.y - bounds.min.y, bounds.max.z - bounds.min.z)))
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.zNear = 0.01
        camera.camera?.zFar = Double(extent * 20)
        camera.position = SCNVector3(center.x + extent, center.y + extent * 0.9, center.z + extent)
        camera.look(at: center)
        scene.rootNode.addChildNode(camera)
        modelView.scene = scene
        modelView.pointOfView = camera
        modelView.defaultCameraController.target = center
        modelStatus.isHidden = true
        updateColumnModel()
    }

    @objc private func chooseExport() {
        guard !isExporting, !isDetectingColumns else { return }
        let message = room == nil
            ? "範例預覽可匯出 DXF，單位為毫米；完整 ZIP 需實際掃描資料。"
            : "ZIP 保存房間、柱位與距離 CSV；兩份 DXF 適用 AutoCAD，單位為毫米。"
        let sheet = UIAlertController(title: "匯出 RoomPlan", message: message, preferredStyle: .actionSheet)
        for format in RoomPlanExportManager.Format.allCases {
            let action = UIAlertAction(title: format.title, style: .default) { [weak self] _ in self?.export(format) }
            action.isEnabled = room != nil || !format.requiresCapturedRoom
            sheet.addAction(action)
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        sheet.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(sheet, animated: true)
    }

    private func export(_ format: RoomPlanExportManager.Format) {
        isExporting = true
        navigationItem.rightBarButtonItem?.isEnabled = false
        navigationItem.leftBarButtonItem?.isEnabled = false
        rescanButton.isEnabled = false
        columnButton.isEnabled = false
        selectionLabel.text = "正在產生 \(format.title)…"
        do {
            let folder = try RoomPlanExportManager.makeFolder()
            // UIKit drawing stays on the main thread; USDZ and ZIP work runs in the background.
            if format == .bundle {
                _ = try RoomPlanExportManager.writePDF(document: document, folder: folder)
                _ = try RoomPlanExportManager.writePNG(document: document, folder: folder)
                if let inclinationReport { try WallInclinationExporter.write(inclinationReport, folder: folder) }
            }
            let capturedRoom = room
            let cadDocument = document
            let columnData = columnPayload
            let cachedModelURL = savedModelURL
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result: Result<URL, Error>
                do {
                    let url: URL
                    switch format {
                    case .bundle:
                        guard let capturedRoom else { throw RoomPlanExportManager.ExportError.noRoom }
                        _ = try RoomPlanExportManager.writeRoom(capturedRoom, format: .json, folder: folder)
                        if let cachedModelURL {
                            try FileManager.default.copyItem(at: cachedModelURL, to: folder.appendingPathComponent("room.usdz"))
                        } else { _ = try RoomPlanExportManager.writeRoom(capturedRoom, format: .usdz, folder: folder) }
                        _ = try RoomPlanCADExporter.write(document: cadDocument, drawing: .model, folder: folder)
                        _ = try RoomPlanCADExporter.write(document: cadDocument, drawing: .floorPlan, folder: folder)
                        try RoomPlanExportManager.writeColumnFiles(payload: columnData, folder: folder, document: cadDocument)
                        url = try RoomPlanExportManager.zip(folder: folder)
                    case .dxf3D, .dxf2D:
                        url = try RoomPlanCADExporter.write(document: cadDocument,
                                                           drawing: format == .dxf3D ? .model : .floorPlan, folder: folder)
                    }
                    result = .success(url)
                } catch { result = .failure(error) }
                DispatchQueue.main.async { self?.finishExport(result) }
            }
        } catch { finishExport(.failure(error)) }
    }

    private func finishExport(_ result: Result<URL, Error>) {
        isExporting = false
        navigationItem.rightBarButtonItem?.isEnabled = true
        navigationItem.leftBarButtonItem?.isEnabled = true
        rescanButton.isEnabled = true
        columnButton.isEnabled = true
        switch result {
        case .success(let url):
            selectionLabel.text = "已產生 \(url.lastPathComponent)\n請透過分享選單儲存到「檔案」或傳送。"
            let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            share.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
            present(share, animated: true)
        case .failure(let error):
            selectionLabel.text = "匯出失敗，請重試。"
            let alert = UIAlertController(title: "無法匯出", message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "知道了", style: .default))
            present(alert, animated: true)
        }
    }

    @objc private func rescan() {
        confirmLeaving(title: "重新掃描？") { [weak self] in
            self?.navigationController?.setViewControllers([RoomPlanScanViewController()], animated: true)
        }
    }
    @objc private func goHome() {
        if sourceFile != nil && !columnsHaveChanges { dismiss(animated: true); return }
        confirmLeaving(title: "返回首頁？") { [weak self] in self?.dismiss(animated: true) }
    }
    private func confirmLeaving(title: String, action: @escaping () -> Void) {
        let alert = UIAlertController(title: title, message: "這次結果尚未自動儲存，請先匯出需要的檔案。", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "繼續查看", style: .cancel))
        alert.addAction(UIAlertAction(title: title.replacingOccurrences(of: "？", with: ""), style: .destructive) { _ in action() })
        present(alert, animated: true)
    }
}
