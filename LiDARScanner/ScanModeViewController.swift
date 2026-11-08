import UIKit
import ARKit
import AVFoundation
import RoomPlan

final class ScanModeViewController: UIViewController {
    #if DEBUG
    private var didShowPreview = false
    #endif
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        let scrollView = UIScrollView()
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 20
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        scrollView.addSubview(stack)

        let title = UILabel()
        title.text = "空間掃描"
        title.font = .preferredFont(forTextStyle: .largeTitle)
        title.adjustsFontForContentSizeCategory = true
        let subtitle = UILabel()
        subtitle.text = "選擇適合這次工作的掃描模式"
        subtitle.font = .preferredFont(forTextStyle: .body)
        subtitle.textColor = .secondaryLabel
        subtitle.numberOfLines = 0
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(subtitle)
        stack.setCustomSpacing(32, after: subtitle)
        stack.addArrangedSubview(modeButton(
            title: "RoomPlan 房間掃描", symbol: "house",
            detail: "辨識牆、門與窗，建立 3D 房間模型與尺寸平面圖。\n匯出 USDZ、JSON、PDF 與 PNG。",
            identifier: "mode.roomplan", action: #selector(openRoomPlan)))
        stack.addArrangedSubview(modeButton(
            title: "Point Cloud 點雲掃描", symbol: "cube.transparent",
            detail: "保留現場表面與梁柱細節，查看彩色點雲、Mesh 並量測距離。\n匯出 PLY 掃描資料包。",
            identifier: "mode.pointcloud", action: #selector(openPointCloud)))
        let note = UILabel()
        note.text = "實際掃描需要具備 LiDAR 的 iPhone Pro 或 iPad Pro。掃描結果可透過系統分享儲存到「檔案」。"
        note.font = .preferredFont(forTextStyle: .footnote)
        note.textColor = .secondaryLabel
        note.numberOfLines = 0
        stack.addArrangedSubview(note)
        let versionLabel = UILabel()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        versionLabel.text = "版本 \(version)（Build \(build)）"
        versionLabel.font = .preferredFont(forTextStyle: .caption1)
        versionLabel.textColor = .secondaryLabel
        versionLabel.accessibilityIdentifier = "home.version"
        stack.addArrangedSubview(versionLabel)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 40),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -32),
            stack.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: scrollView.frameLayoutGuide.widthAnchor, constant: -40),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 640)
        ])
        // On iPad, keep the content centered instead of stretching the cards across the screen.
        let width = stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -40)
        width.priority = .defaultHigh
        width.isActive = true
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--roomplan-preview"), !didShowPreview, presentedViewController == nil {
            didShowPreview = true
            showFlow(RoomPlanResultViewController(document: .preview))
        }
        #endif
    }

    private func modeButton(title: String, symbol: String, detail: String, identifier: String, action: Selector) -> UIButton {
        var configuration = UIButton.Configuration.filled()
        configuration.title = title
        configuration.subtitle = detail
        configuration.image = UIImage(systemName: symbol)
        configuration.imagePlacement = .top
        configuration.imagePadding = 16
        configuration.titlePadding = 12
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 24, leading: 24, bottom: 24, trailing: 24)
        configuration.baseBackgroundColor = .secondarySystemGroupedBackground
        configuration.baseForegroundColor = .label
        configuration.cornerStyle = .large
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.preferredFont(forTextStyle: .title2)
            return outgoing
        }
        let button = UIButton(configuration: configuration)
        button.contentHorizontalAlignment = .leading
        button.accessibilityIdentifier = identifier
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }

    @objc private func openRoomPlan() {
        guard RoomCaptureSession.isSupported else {
            showMessage("此裝置不支援 RoomPlan", message: "請使用具備 LiDAR 的 iPhone Pro 或 iPad Pro 進行房間掃描。")
            return
        }
        requestCamera { [weak self] in self?.showFlow(RoomPlanScanViewController()) }
    }

    @objc private func openPointCloud() {
        guard ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth),
              ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) else {
            showMessage("此裝置不支援 LiDAR 掃描", message: "請使用具備 LiDAR 的裝置。")
            return
        }
        requestCamera { [weak self] in self?.showFlow(ViewController()) }
    }

    private func requestCamera(then completion: @escaping () -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: completion()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted { completion() } else { self?.showCameraSettings() }
                }
            }
        default: showCameraSettings()
        }
    }

    private func showCameraSettings() {
        let alert = UIAlertController(title: "需要相機權限", message: "請在設定中允許相機權限後開始掃描。", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "開啟設定", style: .default) { _ in
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            UIApplication.shared.open(url)
        })
        present(alert, animated: true)
    }

    private func showMessage(_ title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "知道了", style: .default))
        present(alert, animated: true)
    }

    private func showFlow(_ controller: UIViewController) {
        let navigation = UINavigationController(rootViewController: controller)
        navigation.modalPresentationStyle = .fullScreen
        navigation.navigationBar.tintColor = .systemBlue
        present(navigation, animated: true)
    }
}
