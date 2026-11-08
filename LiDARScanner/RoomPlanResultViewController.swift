import UIKit
import SceneKit
import RoomPlan

final class RoomPlanResultViewController: UIViewController, UIScrollViewDelegate, UITableViewDataSource, UITableViewDelegate {
    private let room: CapturedRoom?
    private let document: FloorPlanDocument
    private let modeControl = UISegmentedControl(items: ["3D 模型", "2D 平面圖", "構件清單"])
    private let modelView = SCNView()
    private let modelStatus = UILabel()
    private let scrollView = UIScrollView()
    private let canvas: FloorPlanCanvasView
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let selectionLabel = UILabel()
    private let rescanButton = UIButton(type: .system)
    private var isExporting = false
    private var previewFolder: URL?

    convenience init(room: CapturedRoom) {
        self.init(room: room, document: FloorPlanDocument(room: room))
    }

    init(room: CapturedRoom? = nil, document: FloorPlanDocument) {
        self.room = room
        self.document = document
        canvas = FloorPlanCanvasView(document: document)
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let previewFolder { try? FileManager.default.removeItem(at: previewFolder) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "RoomPlan 結果"
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "首頁", style: .plain, target: self, action: #selector(goHome))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "匯出", style: .plain, target: self, action: #selector(chooseExport))
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "roomplan.export"
        setupUI()
        prepareModel()
    }

    private func setupUI() {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let summary = UILabel()
        summary.text = document.summary
        summary.font = .preferredFont(forTextStyle: .subheadline)
        summary.textColor = .secondaryLabel
        summary.numberOfLines = 0
        modeControl.selectedSegmentIndex = 0
        modeControl.accessibilityIdentifier = "roomplan.displayMode"
        modeControl.addTarget(self, action: #selector(changeMode), for: .valueChanged)
        let content = UIView()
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
        tableView.dataSource = self
        tableView.delegate = self
        tableView.isHidden = true
        tableView.accessibilityIdentifier = "roomplan.components"
        for subview in [modelView, scrollView, tableView, modelStatus] {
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
        selectionLabel.text = "選擇「2D 平面圖」可縮放與點選牆、門、窗；\n也可在構件清單查看每個構件的尺寸。"
        selectionLabel.numberOfLines = 0
        selectionLabel.font = .preferredFont(forTextStyle: .subheadline)
        selectionLabel.accessibilityIdentifier = "roomplan.selection"
        let legend = UILabel()
        legend.text = "牆 W · 門 D · 窗 F · 開口 O｜單位 m\n\(document.drawingNote)"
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
        [summary, modeControl, content, selectionLabel, legend, rescanButton].forEach { stack.addArrangedSubview($0) }
        summary.setContentCompressionResistancePriority(.required, for: .vertical)
        selectionLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        legend.setContentCompressionResistancePriority(.required, for: .vertical)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16)
        ])
    }

    @objc private func changeMode() {
        modelView.isHidden = modeControl.selectedSegmentIndex != 0
        modelStatus.isHidden = modelView.isHidden || modelView.scene != nil
        scrollView.isHidden = modeControl.selectedSegmentIndex != 1
        tableView.isHidden = modeControl.selectedSegmentIndex != 2
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { canvas }

    private func showDetails(_ element: FloorPlanDocument.Element) {
        canvas.selectedID = element.id
        selectionLabel.text = "\(element.label)\n\(element.dimensionsText)"
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { document.elements.count }
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        let element = document.elements[indexPath.row]
        cell.textLabel?.text = element.label
        cell.textLabel?.textColor = .label
        cell.detailTextLabel?.text = element.dimensionsText
        cell.accessoryType = .disclosureIndicator
        cell.accessibilityIdentifier = "component.\(element.label.split(separator: " ").last ?? "")"
        return cell
    }
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        showDetails(document.elements[indexPath.row])
        modeControl.selectedSegmentIndex = 1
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
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let folder = try RoomPlanExportManager.makeFolder()
                let url = try RoomPlanExportManager.writeRoom(room, format: .usdz, folder: folder)
                let scene = try SCNScene(url: url, options: nil)
                DispatchQueue.main.async {
                    self?.previewFolder = folder
                    self?.showModel(scene)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.modelStatus.text = "3D 模型暫時無法顯示：\(error.localizedDescription)\n仍可查看與匯出平面圖。"
                }
            }
        }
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
    }

    @objc private func chooseExport() {
        guard !isExporting else { return }
        let sheet = UIAlertController(title: "匯出 RoomPlan", message: "平面圖包含構件編號與尺寸；PDF 另附構件尺寸表。", preferredStyle: .actionSheet)
        for format in RoomPlanExportManager.Format.allCases where room != nil || format == .pdf || format == .png {
            sheet.addAction(UIAlertAction(title: format.title, style: .default) { [weak self] _ in self?.export(format) })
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
        selectionLabel.text = "正在產生 \(format.title)…"
        do {
            let folder = try RoomPlanExportManager.makeFolder()
            // UIKit drawing stays on the main thread; USDZ and ZIP work runs in the background.
            var drawingURL: URL?
            if format == .pdf || format == .bundle {
                drawingURL = try RoomPlanExportManager.writePDF(document: document, folder: folder)
            }
            if format == .png || format == .bundle {
                drawingURL = try RoomPlanExportManager.writePNG(document: document, folder: folder)
            }
            let preparedDrawingURL = drawingURL
            let capturedRoom = room
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result: Result<URL, Error>
                do {
                    let url: URL
                    switch format {
                    case .bundle:
                        guard let capturedRoom else { throw RoomPlanExportManager.ExportError.noRoom }
                        _ = try RoomPlanExportManager.writeRoom(capturedRoom, format: .json, folder: folder)
                        _ = try RoomPlanExportManager.writeRoom(capturedRoom, format: .usdz, folder: folder)
                        url = try RoomPlanExportManager.zip(folder: folder)
                    case .json, .usdz:
                        guard let capturedRoom else { throw RoomPlanExportManager.ExportError.noRoom }
                        url = try RoomPlanExportManager.writeRoom(capturedRoom, format: format, folder: folder)
                    case .pdf, .png:
                        guard let preparedDrawingURL else { throw RoomPlanExportManager.ExportError.noImage }
                        url = preparedDrawingURL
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
        confirmLeaving(title: "返回首頁？") { [weak self] in self?.dismiss(animated: true) }
    }
    private func confirmLeaving(title: String, action: @escaping () -> Void) {
        let alert = UIAlertController(title: title, message: "這次結果尚未自動儲存，請先匯出需要的檔案。", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "繼續查看", style: .cancel))
        alert.addAction(UIAlertAction(title: title.replacingOccurrences(of: "？", with: ""), style: .destructive) { _ in action() })
        present(alert, animated: true)
    }
}
