import UIKit
import SceneKit

final class SavedScanViewController: UIViewController {
    private let file: ImportedScanFile
    private let sceneView = SCNView()
    private let status = UILabel()
    private let display = UISegmentedControl(items: ["點雲", "Mesh", "疊合"])
    private var cloudNode: SCNNode?, meshNode: SCNNode?

    init(file: ImportedScanFile) { self.file = file; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "已儲存的掃描"
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "首頁", style: .plain, target: self, action: #selector(goHome))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "分享原檔", style: .plain, target: self, action: #selector(share))
        status.numberOfLines = 0
        status.font = .preferredFont(forTextStyle: .subheadline)
        status.accessibilityIdentifier = "savedscan.status"
        status.text = "正在開啟 \(file.sourceURL.lastPathComponent)…"
        sceneView.backgroundColor = .white
        sceneView.autoenablesDefaultLighting = true
        sceneView.allowsCameraControl = true
        sceneView.accessibilityIdentifier = "savedscan.model"
        display.isHidden = true
        display.selectedSegmentIndex = 0
        display.accessibilityIdentifier = "savedscan.displayMode"
        display.addTarget(self, action: #selector(changeDisplay), for: .valueChanged)
        let note = UILabel()
        note.text = "拖曳與縮放查看；這裡開啟的是儲存結果，未啟動相機。"
        note.font = .preferredFont(forTextStyle: .footnote)
        note.textColor = .secondaryLabel
        note.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [status, display, sceneView, note])
        stack.axis = .vertical; stack.spacing = 12; stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16)
        ])
        loadScene()
    }

    private func loadScene() {
        let file = file
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let scene: SCNScene, summary: String, is2D: Bool
                var cloud: SCNNode?, mesh: SCNNode?
                var bounds: (min: SCNVector3, max: SCNVector3)?
                switch file.content {
                case .pointCloud(let geometry, let savedMesh):
                    scene = SCNScene(); is2D = false
                    if geometry.triangles.isEmpty {
                        cloud = PointCloudRenderer.createPreviewNode(points: geometry.points, colors: geometry.colors, maxPointCount: 500_000)
                    } else { mesh = SavedScanSceneBuilder.mesh(geometry) }
                    if let savedMesh { mesh = SavedScanSceneBuilder.mesh(savedMesh) }
                    if let cloud { scene.rootNode.addChildNode(cloud) }
                    if let mesh { scene.rootNode.addChildNode(mesh) }
                    summary = "\(file.sourceURL.lastPathComponent)\n頂點 \(geometry.points.count)｜三角形 \((savedMesh?.triangles.count ?? geometry.triangles.count) / 3)"
                        + (geometry.points.count > 500_000 && geometry.triangles.isEmpty ? "\n大型點雲以抽樣預覽顯示。" : "")
                case .cad(let document):
                    scene = SavedScanSceneBuilder.cad(document); is2D = document.is2D
                    bounds = document.bounds
                    summary = "\(file.sourceURL.lastPathComponent)\n\(is2D ? "2D 平面圖" : "3D 結構模型")｜DXF 毫米已轉換為公尺顯示"
                case .model(let url):
                    scene = try SCNScene(url: url, options: nil); is2D = false
                    summary = "\(file.sourceURL.lastPathComponent)\nUSDZ 3D 模型"
                case .room: throw ScanFileImporter.ImportError.unsupported
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.status.text = summary
                    self.cloudNode = cloud; self.meshNode = mesh
                    self.display.isHidden = cloud == nil || mesh == nil
                    if cloud != nil { mesh?.isHidden = true }
                    self.view.layoutIfNeeded()
                    SavedScanSceneBuilder.fitCamera(scene: scene, view: self.sceneView, is2D: is2D, bounds: bounds)
                }
            } catch {
                DispatchQueue.main.async { self?.status.text = "無法開啟：\(error.localizedDescription)" }
            }
        }
    }

    @objc private func changeDisplay() {
        cloudNode?.isHidden = display.selectedSegmentIndex == 1
        meshNode?.isHidden = display.selectedSegmentIndex == 0
    }
    @objc private func goHome() { dismiss(animated: true) }
    @objc private func share() {
        let share = UIActivityViewController(activityItems: [file.sourceURL], applicationActivities: nil)
        share.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(share, animated: true)
    }
}
