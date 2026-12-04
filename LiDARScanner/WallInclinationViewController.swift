import UIKit

final class WallInclinationViewController: UITableViewController {
    private let report: WallInclinationReport?
    private let walls: [FloorPlanDocument.Element]
    private let thresholdControl = UISegmentedControl(items: ["0.5°", "1.0°", "2.0°"])
    private let header = UIStackView()
    private let selectedLabel = UILabel()
    private let angleLabel = UILabel()
    private let offsetLabel = UILabel()
    private let spanLabel = UILabel()
    private let directionLabel = UILabel()
    private let floorLabel = UILabel()
    private let qualityLabel = UILabel()
    private let wallMenuButton = UIButton(type: .system)
    private let detailsButton = UIButton(type: .system)
    private let detailsStack = UIStackView()
    private let selectionRow = UIStackView()
    private let angleRow = UIStackView()
    private let visualRow = UIStackView()
    private let profile = WallInclinationProfileView()
    private let plan: WallInclinationPlanView
    private var detailsVisible = false
    private var selectedID: UUID?
    private var threshold: Double { [0.5, 1.0, 2.0][thresholdControl.selectedSegmentIndex] }

    init(document: FloorPlanDocument, report: WallInclinationReport?, selectedWallID: UUID? = nil) {
        self.report = report
        walls = document.elements.filter { $0.kind == .wall }
        plan = WallInclinationPlanView(document: document)
        selectedID = walls.contains(where: { $0.id == selectedWallID }) ? selectedWallID :
            (report?.walls.filter { $0.status == .estimated }
                .max(by: { ($0.tiltDegrees ?? 0) < ($1.tiltDegrees ?? 0) })?.id ?? walls.first?.id)
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "牆面傾角"
        tableView.accessibilityIdentifier = "inclination.walls"
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 130
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "匯出報告", style: .plain, target: self, action: #selector(shareReport))
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "inclination.export"
        navigationItem.rightBarButtonItem?.isEnabled = report != nil
        let holder = UIView()
        header.axis = .vertical; header.spacing = 12
        header.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(header)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 20),
            header.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -20),
            header.topAnchor.constraint(equalTo: holder.topAnchor, constant: 16),
            header.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -16)
        ])
        selectedLabel.font = .preferredFont(forTextStyle: .headline)
        selectedLabel.numberOfLines = 0; selectedLabel.adjustsFontForContentSizeCategory = true
        var menuConfig = UIButton.Configuration.plain()
        menuConfig.title = "換一面牆"; menuConfig.image = UIImage(systemName: "chevron.down")
        menuConfig.imagePlacement = .trailing; menuConfig.imagePadding = 6
        wallMenuButton.configuration = menuConfig
        wallMenuButton.showsMenuAsPrimaryAction = true
        wallMenuButton.accessibilityIdentifier = "inclination.chooseWall"
        wallMenuButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        [selectedLabel, wallMenuButton].forEach { selectionRow.addArrangedSubview($0) }
        selectionRow.axis = .horizontal; selectionRow.alignment = .center; selectionRow.spacing = 8

        offsetLabel.font = .preferredFont(forTextStyle: .title2)
        offsetLabel.numberOfLines = 0; offsetLabel.adjustsFontForContentSizeCategory = true
        offsetLabel.accessibilityIdentifier = "inclination.offset"
        configure(spanLabel, style: .subheadline, color: .secondaryLabel)
        spanLabel.accessibilityIdentifier = "inclination.observedSpan"
        let summary = vertical([offsetLabel, spanLabel], spacing: 4)

        [diagram(title: "牆面側視", view: profile, caption: "虛線：垂直基準\n沿偏移方向觀看\n偏移放大示意，非比例"),
         diagram(title: "平面圖位置", view: plan, caption: "目前選取的牆\n箭頭：上緣偏移方向")]
            .forEach { visualRow.addArrangedSubview($0) }
        visualRow.axis = .horizontal; visualRow.distribution = .fillEqually; visualRow.spacing = 16

        let anglePrefix = label("偏離垂直", style: .subheadline)
        angleLabel.font = .preferredFont(forTextStyle: .title3)
        angleLabel.adjustsFontForContentSizeCategory = true
        angleLabel.accessibilityIdentifier = "inclination.selectedAngle"
        angleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        [anglePrefix, angleLabel, label("0° 為垂直", style: .caption1, color: .secondaryLabel)]
            .forEach { angleRow.addArrangedSubview($0) }
        angleRow.axis = .horizontal; angleRow.alignment = .firstBaseline; angleRow.spacing = 8
        configure(directionLabel, style: .subheadline)
        directionLabel.accessibilityIdentifier = "inclination.direction"
        configure(floorLabel, style: .footnote, color: .secondaryLabel)
        floorLabel.accessibilityIdentifier = "inclination.floor"
        let metrics = vertical([angleRow, directionLabel, floorLabel], spacing: 4)

        var source = "此結果沒有牆面傾角量測資料，請重新掃描。"
        if let report {
            source = report.isSynthetic ? "合成範例，非實測；估計值尚未經實機精度校正。" : "掃描估計值，尚未經實機精度校正。"
            if report.planeDetectionWasEnabled { source += "\n重建表面可能經平滑，小角度需校驗。" }
            if report.samplingWasLimited { source += "\n取樣受限，請核對觀測範圍。" }
        }
        let note = label(source, style: .footnote, color: .secondaryLabel)
        note.accessibilityIdentifier = "inclination.source"
        thresholdControl.selectedSegmentIndex = 1
        thresholdControl.accessibilityIdentifier = "inclination.threshold"
        thresholdControl.addTarget(self, action: #selector(thresholdChanged), for: .valueChanged)
        let screening = vertical([label("偏垂提示門檻", style: .caption1), thresholdControl,
            label("只調整提示；非裝置精度或工程允收標準。", style: .caption1, color: .secondaryLabel)], spacing: 6)

        configure(qualityLabel, style: .footnote, color: .secondaryLabel)
        qualityLabel.accessibilityIdentifier = "inclination.quality"
        detailsStack.axis = .vertical; detailsStack.spacing = 8; detailsStack.isHidden = true
        [qualityLabel, label(report?.sourceNote ?? "重新掃描取得牆面高低處的 3D 資料後，才可估計傾角。", style: .footnote, color: .secondaryLabel),
         label("牆地夾角是對主要觀測地坪的銳二面角，90° 為垂直。地面本身可能有坡度，需與偏垂分開閱讀。RMSE 是點到平面的殘差，不等於角度精度。", style: .footnote, color: .secondaryLabel)]
            .forEach { detailsStack.addArrangedSubview($0) }
        detailsButton.accessibilityIdentifier = "inclination.details"
        detailsButton.contentHorizontalAlignment = .leading
        detailsButton.addTarget(self, action: #selector(toggleDetails), for: .touchUpInside)
        updateDetailsButton()
        [selectionRow, summary, visualRow, metrics, note, screening, detailsButton, detailsStack].forEach { header.addArrangedSubview($0) }
        tableView.tableHeaderView = holder
        updateSelection()
    }

    private func configure(_ label: UILabel, style: UIFont.TextStyle, color: UIColor = .label) {
        label.font = .preferredFont(forTextStyle: style); label.textColor = color
        label.numberOfLines = 0; label.adjustsFontForContentSizeCategory = true
    }
    private func label(_ text: String, style: UIFont.TextStyle, color: UIColor = .label) -> UILabel {
        let result = UILabel(); configure(result, style: style, color: color); result.text = text; return result
    }
    private func vertical(_ views: [UIView], spacing: CGFloat) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views); stack.axis = .vertical; stack.spacing = spacing; return stack
    }
    private func diagram(title: String, view: UIView, caption: String) -> UIView {
        view.heightAnchor.constraint(equalToConstant: 140).isActive = true
        return vertical([label(title, style: .caption1), view, label(caption, style: .caption2, color: .secondaryLabel)], spacing: 4)
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let largeText = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        selectionRow.axis = largeText ? .vertical : .horizontal
        selectionRow.alignment = largeText ? .fill : .center
        angleRow.axis = largeText ? .vertical : .horizontal
        angleRow.alignment = largeText ? .leading : .firstBaseline
        visualRow.axis = largeText ? .vertical : .horizontal
        visualRow.distribution = largeText ? .fill : .fillEqually
        guard let holder = tableView.tableHeaderView else { return }
        holder.frame.size.width = tableView.bounds.width
        let size = holder.systemLayoutSizeFitting(CGSize(width: tableView.bounds.width, height: 0),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        if abs(holder.frame.height - size.height) > 1 {
            holder.frame.size.height = size.height; tableView.tableHeaderView = holder
        }
    }
    @objc private func thresholdChanged() { tableView.reloadData(); updateSelection() }
    private func updateSelection() {
        let wall = walls.first { $0.id == selectedID }
        let measurement = report?.walls.first { $0.id == selectedID }
        selectedLabel.text = wall?.label ?? "尚無牆面"
        wallMenuButton.isEnabled = !walls.isEmpty
        wallMenuButton.menu = UIMenu(children: walls.map { wall in
            UIAction(title: wall.label, state: wall.id == selectedID ? .on : .off) { [weak self] _ in self?.select(wall.id) }
        })
        guard let value = measurement, let tilt = value.tiltDegrees, let offset = value.horizontalOffset else {
            offsetLabel.text = "這面牆尚未量到角度"; offsetLabel.textColor = .secondaryLabel
            spanLabel.text = "請重新掃描牆面的低處與高處，並避開遮擋。"
            angleLabel.text = "未量測"; angleLabel.textColor = .secondaryLabel
            directionLabel.text = "偏移方向：未量測"
            floorLabel.text = report?.floorSlopeDegrees.map { String(format: "主要地面坡度 %.2f°；此牆的夾角未量測", $0) } ?? "地面與牆地夾角：未量測"
            qualityLabel.text = valueReason(measurement)
            profile.update(nil, color: .secondaryLabel)
            plan.update(wallID: selectedID, measurement: nil, color: .systemBlue)
            view.setNeedsLayout(); return
        }
        let color: UIColor = tilt >= threshold ? .systemOrange : .systemBlue
        offsetLabel.text = String(format: "上緣偏移約 %.1f 公分", hypot(offset.x, offset.z) * 100)
        offsetLabel.textColor = color
        spanLabel.text = String(format: "在已觀測的 %.2f 公尺高度內", value.heightSpanMeters ?? 0)
        angleLabel.text = String(format: "%.2f°", tilt)
        angleLabel.textColor = color
        directionLabel.text = value.directionText + String(format: "\n偏垂%@ %.1f° 提示門檻", tilt >= threshold ? "超過" : "低於", threshold)
        let floor = report?.floorSlopeDegrees.map { String(format: "主要地面坡度 %.2f°", $0) } ?? "地面坡度未量測"
        let floorAngle = report?.floorAngle(for: value).map { String(format: "牆地夾角 %.2f°", $0) } ?? "牆地夾角未量測"
        floorLabel.text = floor + " · " + floorAngle
        if let plane = value.plane {
            qualityLabel.text = String(format: "觀測寬 %.2f × 高 %.2f m\n平面 RMSE %.1f mm；內點 %d／唯一取樣點 %d\n偏移僅由已觀測高度與擬合平面換算，未外推整面牆。",
                value.widthSpanMeters ?? 0, value.heightSpanMeters ?? 0, plane.rmseMeters * 1000, plane.inlierCount, plane.sampleCount)
        }
        profile.update(value, color: color); plan.update(wallID: selectedID, measurement: value, color: color)
        view.setNeedsLayout()
    }
    private func valueReason(_ measurement: WallInclinationMeasurement?) -> String {
        measurement?.reason ?? "舊檔沒有牆面傾角量測資料，請重新掃描。"
    }
    private func select(_ id: UUID) {
        selectedID = id; updateSelection(); tableView.reloadData()
        tableView.setContentOffset(CGPoint(x: 0, y: -tableView.adjustedContentInset.top), animated: true)
    }
    @objc private func toggleDetails() {
        detailsVisible.toggle(); detailsStack.isHidden = !detailsVisible
        updateDetailsButton(); view.setNeedsLayout(); view.layoutIfNeeded()
    }
    private func updateDetailsButton() {
        var config = UIButton.Configuration.plain()
        config.title = detailsVisible ? "收起量測詳細資料" : "查看量測詳細資料"
        config.image = UIImage(systemName: detailsVisible ? "chevron.up" : "chevron.down")
        config.imagePlacement = .trailing; config.imagePadding = 6
        detailsButton.configuration = config
        detailsButton.accessibilityValue = detailsVisible ? "已展開" : "已收合"
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { walls.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        let valid = report?.walls.filter { $0.status == .estimated }.count ?? 0
        return "牆面結果 · 有效 \(valid)／\(walls.count)"
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let wall = walls[indexPath.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.font = .preferredFont(forTextStyle: .headline)
        cell.textLabel?.adjustsFontForContentSizeCategory = true
        cell.detailTextLabel?.font = .preferredFont(forTextStyle: .footnote)
        cell.detailTextLabel?.adjustsFontForContentSizeCategory = true
        cell.textLabel?.numberOfLines = 0
        cell.detailTextLabel?.numberOfLines = 0
        let tag = wall.label.split(separator: " ").last.map(String.init) ?? wall.label
        cell.accessibilityIdentifier = "inclination.wall.\(tag)"
        if let value = report?.walls.first(where: { $0.id == wall.id }), let tilt = value.tiltDegrees, let offset = value.horizontalOffset {
            cell.textLabel?.text = String(format: "%@ · 上緣偏移約 %.1f 公分", wall.label, hypot(offset.x, offset.z) * 100)
            cell.textLabel?.textColor = tilt >= threshold ? .systemOrange : .label
            let floor = report?.floorAngle(for: value).map { String(format: "%.2f°", $0) } ?? "未量測"
            cell.detailTextLabel?.text = String(format: "偏離垂直 %.2f° · %@\n觀測高度 %.2f m；牆地夾角 %@\n%@", tilt,
                tilt >= threshold ? "超過設定門檻" : "低於設定門檻", value.heightSpanMeters ?? 0, floor, value.directionText)
        } else {
            cell.textLabel?.text = wall.label + " · 資料不足／未量測"
            cell.textLabel?.textColor = .secondaryLabel
            cell.detailTextLabel?.text = valueReason(report?.walls.first { $0.id == wall.id })
        }
        cell.accessoryType = selectedID == wall.id ? .checkmark : .none
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        select(walls[indexPath.row].id)
    }
    @objc private func shareReport() {
        guard let report else { return }
        do {
            let folder = try RoomPlanExportManager.makeFolder()
            let files = try WallInclinationExporter.write(report, folder: folder).filter { $0.pathExtension != "json" }
            let share = UIActivityViewController(activityItems: files, applicationActivities: nil)
            share.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
            present(share, animated: true)
        } catch {
            let alert = UIAlertController(title: "無法匯出傾角報告", message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "知道了", style: .default)); present(alert, animated: true)
        }
    }
}
