import UIKit
import RoomPlan

final class RoomPlanScanViewController: UIViewController, RoomCaptureViewDelegate, RoomCaptureSessionDelegate {
    private var roomCaptureView: RoomCaptureView?
    private let doneButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    private var isRunning = false
    private var isProcessing = false
    private var isCancelled = false
    private var previousIdleTimerDisabled = false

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
        let captureView = RoomCaptureView(frame: view.bounds)
        captureView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        captureView.delegate = self
        captureView.captureSession.delegate = self
        view.addSubview(captureView)
        roomCaptureView = captureView
        statusLabel.text = "慢慢移動，掃過牆面、門、窗與牆角。\n掃描完成後可查看 3D 模型與平面圖。"
        setupOverlayUI()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !isRunning, !isProcessing, !isCancelled, let roomCaptureView else { return }
        previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        roomCaptureView.captureSession.run(configuration: RoomCaptureSession.Configuration())
        isRunning = true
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
        stopSession()
    }

    @objc private func handleCancel() {
        isCancelled = true
        stopSession()
        dismiss(animated: true) { [onFinished] in onFinished?(nil) }
    }

    private func stopSession() {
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
                // Replace the scanner so navigating back cannot restart an old ARSession.
                self.navigationController?.setViewControllers([RoomPlanResultViewController(room: processedResult)], animated: true)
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
