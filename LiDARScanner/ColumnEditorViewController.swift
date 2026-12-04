import UIKit
import simd

/// A column is an independently confirmed footprint, never a relabeled RoomPlan wall.
final class ColumnEditorViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private var document: FloorPlanDocument
    private var payload: ColumnScanPayload
    private let onChange: (ColumnScanPayload) -> Void
    private let tools = UISegmentedControl(items: ["選取柱", "手動新增", "斷面擬合"])
    private let radiusControl = UISegmentedControl(items: ["0.5 m", "1.0 m", "1.5 m"])
    private let instruction = UILabel()
    private let details = UILabel()
    private let table = UITableView(frame: .zero, style: .insetGrouped)
    private let chart: ColumnSurveyCanvas
    private let zoom = UIScrollView()
    private let editButton = UIButton(type: .system)
    private let deleteButton = UIButton(type: .system)
    private var selectedID: UUID?
    private var isFitting = false

    init(document: FloorPlanDocument, payload: ColumnScanPayload, onChange: @escaping (ColumnScanPayload) -> Void) {
        self.document = document
        self.payload = payload
        self.onChange = onChange
        chart = ColumnSurveyCanvas(document: document, points: payload.sectionPoints)
        super.init(nibName: nil, bundle: nil)
        selectedID = payload.columns.first?.id
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "柱位與柱距"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "完成", style: .done, target: self, action: #selector(finish))
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "columns.done"
        let outer = UIScrollView()
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        outer.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(outer); outer.addSubview(stack)
        NSLayoutConstraint.activate([
            outer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            outer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            outer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            outer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: outer.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: outer.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: outer.contentLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: outer.contentLayoutGuide.bottomAnchor, constant: -20),
            stack.widthAnchor.constraint(equalTo: outer.frameLayoutGuide.widthAnchor, constant: -32)
        ])
        let metadata = UILabel()
        let prefix = payload.sectionPoints.isEmpty ? "沒有 Mesh 斷面，可手動定位並輸入尺寸。" : "青色點為同次掃描的 Mesh 水平斷面。"
        metadata.text = prefix + String(format: "\n斷面 Y = %.3f m（掃描座標）；柱高另行輸入。", payload.sectionY)
            + (payload.samplingNote.map { "\n" + $0 } ?? "")
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--columns-preview") || ProcessInfo.processInfo.arguments.contains("--automatic-columns-preview") {
            metadata.text = "合成範例，非實測\n" + (metadata.text ?? "")
        }
        #endif
        metadata.numberOfLines = 0
        metadata.font = .preferredFont(forTextStyle: .footnote)
        metadata.textColor = .secondaryLabel
        tools.selectedSegmentIndex = 0
        tools.accessibilityIdentifier = "columns.tool"
        tools.setEnabled(!payload.sectionPoints.isEmpty, forSegmentAt: 2)
        tools.addTarget(self, action: #selector(toolChanged), for: .valueChanged)
        radiusControl.selectedSegmentIndex = 1
        radiusControl.accessibilityIdentifier = "columns.radius"
        let radiusRow = UIStackView()
        radiusRow.spacing = 8; radiusRow.alignment = .center
        let radiusLabel = UILabel()
        radiusLabel.text = "擬合搜尋半徑"
        radiusLabel.font = .preferredFont(forTextStyle: .caption1)
        radiusRow.addArrangedSubview(radiusLabel); radiusRow.addArrangedSubview(radiusControl)
        radiusControl.setContentHuggingPriority(.defaultLow, for: .horizontal)
        instruction.numberOfLines = 0
        instruction.font = .preferredFont(forTextStyle: .subheadline)
        instruction.accessibilityIdentifier = "columns.instruction"
        zoom.delegate = chart
        zoom.minimumZoomScale = 1; zoom.maximumZoomScale = 5
        zoom.backgroundColor = .white
        zoom.layer.cornerRadius = 12
        zoom.clipsToBounds = true
        zoom.addSubview(chart)
        chart.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            chart.leadingAnchor.constraint(equalTo: zoom.contentLayoutGuide.leadingAnchor),
            chart.trailingAnchor.constraint(equalTo: zoom.contentLayoutGuide.trailingAnchor),
            chart.topAnchor.constraint(equalTo: zoom.contentLayoutGuide.topAnchor),
            chart.bottomAnchor.constraint(equalTo: zoom.contentLayoutGuide.bottomAnchor),
            chart.widthAnchor.constraint(equalTo: zoom.frameLayoutGuide.widthAnchor),
            chart.heightAnchor.constraint(equalTo: zoom.frameLayoutGuide.heightAnchor),
            zoom.heightAnchor.constraint(equalToConstant: min(400, max(260, view.bounds.width * 0.70)))
        ])
        chart.onTap = { [weak self] point, column in self?.tapped(point, column: column) }
        let legend = UILabel()
        legend.text = "紫色：已確認　橘色：待確認\n靠牆柱／角柱：實線為可見面，虛線為外露範圍框"
        legend.font = .preferredFont(forTextStyle: .caption1)
        legend.textColor = .secondaryLabel
        legend.numberOfLines = 0
        details.numberOfLines = 0
        details.font = .preferredFont(forTextStyle: .subheadline)
        details.accessibilityIdentifier = "columns.selection"
        let actions = UIStackView()
        actions.spacing = 12; actions.distribution = .fillEqually
        editButton.configuration = .tinted()
        editButton.setTitle("編輯尺寸／確認", for: .normal)
        editButton.accessibilityIdentifier = "columns.edit"
        editButton.addTarget(self, action: #selector(editSelected), for: .touchUpInside)
        deleteButton.configuration = .tinted()
        deleteButton.tintColor = .systemRed
        deleteButton.setTitle("刪除柱", for: .normal)
        deleteButton.accessibilityIdentifier = "columns.delete"
        deleteButton.addTarget(self, action: #selector(deleteSelected), for: .touchUpInside)
        actions.addArrangedSubview(editButton); actions.addArrangedSubview(deleteButton)
        table.dataSource = self; table.delegate = self
        table.accessibilityIdentifier = "columns.measurements"
        table.heightAnchor.constraint(equalToConstant: 300).isActive = true
        let note = UILabel()
        note.text = "靠牆柱／角柱只記錄外露範圍，參考中心不代表完整柱心；淨距以可見面計算。完整方柱才提供柱心距。柱到牆以目前牆線計算，未包含牆厚。"
        note.font = .preferredFont(forTextStyle: .footnote)
        note.textColor = .secondaryLabel; note.numberOfLines = 0
        [metadata, tools, radiusRow, instruction, zoom, legend, details, actions, table, note].forEach { stack.addArrangedSubview($0) }
        refresh()
        toolChanged()
    }

    private var selected: RoomColumn? { payload.columns.first { $0.id == selectedID } }
    private var otherColumns: [RoomColumn] { payload.columns.filter { $0.id != selectedID } }
    private var walls: [FloorPlanDocument.Element] { document.elements.filter { $0.kind == .wall } }
    private var nextNumber: Int { (payload.columns.map(\.number).max() ?? 0) + 1 }

    @objc private func toolChanged() {
        switch tools.selectedSegmentIndex {
        case 1: instruction.text = "點平面圖定位柱心，再輸入現場確認的寬、深與方向。"
        case 2: instruction.text = "點柱心附近；搜尋範圍需涵蓋四面，並避開牆和其他物件。"
        default: instruction.text = "點柱輪廓或下方清單選取，查看柱距、編輯尺寸。"
        }
    }

    private func tapped(_ point: ColumnPlanPoint, column: RoomColumn?) {
        guard !isFitting else { return }
        if tools.selectedSegmentIndex == 0 {
            selectedID = column?.id
            chart.comparisonID = nil
            refresh()
        } else if tools.selectedSegmentIndex == 1 {
            guard payload.columns.count < ColumnScanPayload.maximumColumns else { showError("此掃描最多支援 \(ColumnScanPayload.maximumColumns) 根柱。"); return }
            showForm(column: nil, seed: point)
        } else {
            guard payload.columns.count < ColumnScanPayload.maximumColumns else { showError("柱數已達上限。"); return }
            let radius = [0.5, 1.0, 1.5][radiusControl.selectedSegmentIndex]
            let points = payload.sectionPoints, y = payload.sectionY, number = nextNumber
            isFitting = true; tools.isEnabled = false
            instruction.text = "正在檢查四個柱面的斷面支持…"
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result = Result { try ColumnGeometry.fitRectangle(points: points, near: point, radius: radius, sectionY: y, number: number) }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isFitting = false; self.tools.isEnabled = true; self.toolChanged()
                    switch result {
                    case .success(let candidate): self.showForm(column: candidate, seed: candidate.center)
                    case .failure(let error): self.showError(error.localizedDescription)
                    }
                }
            }
        }
    }

    private func showForm(column: RoomColumn?, seed: ColumnPlanPoint) {
        let form = ColumnFormViewController(column: column, seed: seed, number: nextNumber, sectionY: payload.sectionY) { [weak self] updated in
            guard let self else { return }
            if let index = self.payload.columns.firstIndex(where: { $0.id == updated.id }) { self.payload.columns[index] = updated }
            else { self.payload.columns.append(updated) }
            self.selectedID = updated.id
            self.tools.selectedSegmentIndex = 0
            self.toolChanged()
            self.changed()
        }
        let navigation = UINavigationController(rootViewController: form)
        navigation.modalPresentationStyle = .pageSheet
        present(navigation, animated: true)
    }

    @objc private func editSelected() {
        guard let selected else { return }
        showForm(column: selected, seed: selected.center)
    }
    @objc private func deleteSelected() {
        guard let selected else { return }
        let alert = UIAlertController(title: "刪除 \(selected.label)？", message: "這根柱的尺寸與相關距離會從目前結果移除。", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "刪除", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.payload.columns.removeAll { $0.id == selected.id }
            if let key = selected.detection?.key {
                self.payload.suppressedDetectionKeys = Array(Set((self.payload.suppressedDetectionKeys ?? []) + [key])).sorted()
            }
            self.selectedID = self.payload.columns.first?.id
            self.chart.comparisonID = nil
            self.changed()
        })
        present(alert, animated: true)
    }
    @objc private func finish() { navigationController?.popViewController(animated: true) }
    private func changed() { onChange(payload); refresh() }
    private func refresh() {
        document.columns = payload.columns
        chart.document = document; chart.selectedID = selectedID
        editButton.isEnabled = selected != nil; deleteButton.isEnabled = selected != nil
        if let selected {
            details.text = String(format: "%@ %@  %@寬 %.3f × 深 %.3f m · %@\n%@ · %@", selected.label, selected.kindTitle,
                                  selected.isPartial ? "外露" : "", selected.width, selected.depth,
                                  selected.isConfirmed ? "已確認" : "待確認", selected.source.title,
                                  selected.isPartial ? "背面未觀測，完整柱心未知" : "柱高" + (selected.height.map { String(format: " %.3f m", $0) } ?? "未量測"))
        } else { details.text = "方柱 \(payload.columns.count) 根。選柱後可查看柱心距、最短淨距與柱到牆線距離。" }
        table.reloadData()
    }
    private func showError(_ message: String) {
        let alert = UIAlertController(title: "無法建立方柱", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "知道了", style: .default))
        present(alert, animated: true)
    }
    func numberOfSections(in tableView: UITableView) -> Int { selected == nil ? 1 : 3 }
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? payload.columns.count : (section == 1 ? otherColumns.count : walls.count)
    }
    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "方柱清單（\(payload.columns.count)）" : (section == 1 ? "與 \(selected?.label ?? "") 的水平柱距" : "到牆線的最短淨距（無牆厚）")
    }
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.detailTextLabel?.numberOfLines = 0
        if indexPath.section == 0 {
            let column = payload.columns[indexPath.row]
            cell.textLabel?.text = "\(column.label) \(column.kindTitle) · \(column.isConfirmed ? "已確認" : "待確認")"
            cell.detailTextLabel?.text = String(format: "%@寬 %.3f × 深 %.3f m  |  %@ X %.3f / Z %.3f",
                column.isPartial ? "外露" : "", column.width, column.depth, column.isPartial ? "參考" : "", column.center.x, column.center.z)
            cell.accessoryType = column.id == selectedID ? .checkmark : .none
            cell.accessibilityIdentifier = "columns.row.\(column.label)"
        } else if let selected, indexPath.section == 1 {
            let other = otherColumns[indexPath.row]
            let gap = ColumnGeometry.clearance(selected, other)
            cell.textLabel?.text = "\(selected.label) ↔ \(other.label)"
            let partial = selected.isPartial || other.isPartial
            cell.detailTextLabel?.text = String(format: "%@ %.3f m · %@ %.3f m%@", partial ? "外露框參考距" : "柱心距",
                                              ColumnGeometry.centerDistance(selected, other), partial ? "可見面淨距" : "最短淨距", gap,
                                              gap < 0.000001 ? "（接觸／重疊）" : "")
                + (selected.isConfirmed && other.isConfirmed ? "" : " · 含待確認柱")
            cell.accessibilityIdentifier = "columns.distance.\(other.label)"
        } else if let selected {
            let wall = walls[indexPath.row]
            let gap = ColumnGeometry.wallClearance(selected, wallStart: ColumnPlanPoint(x: wall.start.x, z: wall.start.y),
                                                    wallEnd: ColumnPlanPoint(x: wall.end.x, z: wall.end.y))
            cell.textLabel?.text = "\(selected.label) → \(wall.label)"
            cell.detailTextLabel?.text = String(format: "最短淨距 %.3f m（到有限牆線）", gap)
        }
        return cell
    }
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if indexPath.section == 0 { selectedID = payload.columns[indexPath.row].id; chart.comparisonID = nil; refresh() }
        else if indexPath.section == 1 { chart.comparisonID = otherColumns[indexPath.row].id }
    }
}

private final class ColumnSurveyCanvas: UIView, UIScrollViewDelegate {
    var document: FloorPlanDocument { didSet { setNeedsDisplay() } }
    let points: [ColumnPlanPoint]
    private let pointBounds: CGRect?
    private var drawingDocument: FloorPlanDocument {
        var result = document
        result.additionalBounds = pointBounds
        return result
    }
    var selectedID: UUID? { didSet { setNeedsDisplay() } }
    var comparisonID: UUID? { didSet { setNeedsDisplay() } }
    var onTap: ((ColumnPlanPoint, RoomColumn?) -> Void)?
    init(document: FloorPlanDocument, points: [ColumnPlanPoint]) {
        self.document = document; self.points = points
        if let first = points.first {
            var minX = first.x, maxX = first.x, minZ = first.z, maxZ = first.z
            for point in points {
                minX = min(minX, point.x); maxX = max(maxX, point.x)
                minZ = min(minZ, point.z); maxZ = max(maxZ, point.z)
            }
            pointBounds = CGRect(x: minX, y: minZ, width: maxX - minX, height: maxZ - minZ)
        } else { pointBounds = nil }
        super.init(frame: .zero)
        isOpaque = true; backgroundColor = .white; contentMode = .redraw
        accessibilityIdentifier = "columns.canvas"
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { self }
    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let document = drawingDocument
        FloorPlanRenderer.draw(document: document, in: bounds, context: context, selectedID: selectedID, showsSurfaceLabels: false)
        let layout = FloorPlanRenderer.layout(document: document, rect: bounds)
        context.saveGState(); context.clip(to: bounds.insetBy(dx: 8, dy: 8))
        context.setFillColor(UIColor.systemTeal.withAlphaComponent(0.65).cgColor)
        for point in points {
            let p = layout.project(point.cgPoint)
            context.fillEllipse(in: CGRect(x: p.x - 1.1, y: p.y - 1.1, width: 2.2, height: 2.2))
        }
        context.restoreGState()
        FloorPlanRenderer.drawColumns(document: document, in: bounds, context: context, selectedID: selectedID)
        if let first = document.columns.first(where: { $0.id == selectedID }),
           let second = document.columns.first(where: { $0.id == comparisonID }) {
            let a = layout.project(first.center.cgPoint), b = layout.project(second.center.cgPoint)
            context.setStrokeColor(UIColor.systemIndigo.cgColor); context.setLineWidth(1)
            context.setLineDash(phase: 0, lengths: [5, 4])
            context.move(to: a); context.addLine(to: b); context.strokePath()
            context.setLineDash(phase: 0, lengths: [])
            let caption = String(format: "%@ %.3f m", first.isPartial || second.isPartial ? "參考距" : "柱心距", ColumnGeometry.centerDistance(first, second))
            (caption as NSString).draw(at: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2),
                                      withAttributes: [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.systemIndigo,
                                                       .backgroundColor: UIColor.white])
        }
    }
    @objc private func tap(_ gesture: UITapGestureRecognizer) {
        let document = drawingDocument
        let point = gesture.location(in: self)
        let layout = FloorPlanRenderer.layout(document: document, rect: bounds)
        let world = ColumnPlanPoint(x: (point.x - layout.origin.x) / layout.scale, z: (point.y - layout.origin.y) / layout.scale)
        onTap?(world, FloorPlanRenderer.nearestColumn(to: point, document: document, rect: bounds))
    }
}

private final class ColumnFormViewController: UIViewController {
    private let original: RoomColumn?
    private let seed: ColumnPlanPoint
    private let number: Int
    private let sectionY: Double
    private let save: (RoomColumn) -> Void
    private var fields: [String: UITextField] = [:]
    private let confirmed = UISwitch()
    private let completeSection = UISwitch()
    init(column: RoomColumn?, seed: ColumnPlanPoint, number: Int, sectionY: Double, save: @escaping (RoomColumn) -> Void) {
        original = column; self.seed = seed; self.number = number; self.sectionY = sectionY; self.save = save
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = original.map { "編輯 \($0.label)" } ?? "新增 C\(number)"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "取消", style: .plain, target: self, action: #selector(cancel))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "儲存方柱", style: .done, target: self, action: #selector(submit))
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "column.save"
        let scroll = UIScrollView(), stack = UIStackView()
        scroll.keyboardDismissMode = .onDrag
        stack.axis = .vertical; stack.spacing = 14
        scroll.translatesAutoresizingMaskIntoConstraints = false; stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll); scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40)
        ])
        let note = UILabel()
        note.text = original?.isPartial == true
            ? "自動辨識為\(original!.kindTitle)，目前只有外露範圍。背面未觀測，框中心不是完整柱心；確認物件也不會自動補齊背面。"
            : original?.source == .mesh
            ? "候選來自 Mesh 四面斷面。請核對輪廓和尺寸，再標記已確認；修改幾何後會記錄為手動輸入。"
            : "輸入現場量測或已知的方柱尺寸。柱高可留白，不會由房高推定。"
        note.font = .preferredFont(forTextStyle: .subheadline); note.numberOfLines = 0
        stack.addArrangedSubview(note)
        func add(_ key: String, _ title: String, _ value: Double?, _ placeholder: String = "") {
            let label = UILabel(); label.text = title; label.font = .preferredFont(forTextStyle: .footnote)
            let field = UITextField()
            field.borderStyle = .roundedRect; field.keyboardType = .numbersAndPunctuation
            field.autocorrectionType = .no; field.placeholder = placeholder
            field.accessibilityIdentifier = "column.field.\(key)"
            if let value { field.text = String(format: "%.6f", value) }
            fields[key] = field
            stack.addArrangedSubview(label); stack.addArrangedSubview(field)
        }
        let partial = original?.isPartial == true
        add("width", partial ? "外露範圍寬（m）" : "柱寬（m，必填）", original?.width, "例如 0.400")
        add("depth", partial ? "外露範圍深（m）" : "柱深（m，必填）", original?.depth, "例如 0.600")
        add("x", partial ? "外露框參考 X（m）" : "柱心 X（m，掃描座標）", original?.center.x ?? seed.x)
        add("z", partial ? "外露框參考 Z（m）" : "柱心 Z（m，掃描座標）", original?.center.z ?? seed.z)
        add("yaw", "方向角（度；從 +X 朝 +Z）", (original?.yaw ?? 0) * 180 / .pi)
        add("height", "柱高（m，未量測可留白）", original?.height)
        let confirmation = UIStackView(); confirmation.spacing = 12
        let label = UILabel(); label.text = partial ? "確認這是柱子及其外露尺寸" : "我已核對柱面與尺寸"; label.numberOfLines = 0
        confirmed.isOn = original?.isConfirmed ?? false
        confirmed.accessibilityIdentifier = "column.confirmed"
        confirmation.addArrangedSubview(label); confirmation.addArrangedSubview(confirmed)
        stack.addArrangedSubview(confirmation)
        if partial {
            let completion = UIStackView(); completion.spacing = 12
            let title = UILabel(); title.text = "我已另外輸入完整柱斷面及柱心（含牆內部分）"
            title.numberOfLines = 0; title.font = .preferredFont(forTextStyle: .footnote)
            completeSection.accessibilityIdentifier = "column.completeSection"
            completion.addArrangedSubview(title); completion.addArrangedSubview(completeSection)
            stack.addArrangedSubview(completion)
        }
        let unitNote = UILabel()
        unitNote.text = partial
            ? "確認柱子仍保留『部分輪廓』。只有另外取得完整尺寸及柱心、並開啟上方完整斷面選項，才改為完整方柱。"
            : "尺寸以公尺輸入。柱心是掃描相對座標；方向角是平面方向，並非地理方位。斷面 Y 不代表柱底。"
        unitNote.numberOfLines = 0; unitNote.font = .preferredFont(forTextStyle: .footnote); unitNote.textColor = .secondaryLabel
        stack.addArrangedSubview(unitNote)
    }
    @objc private func cancel() { dismiss(animated: true) }
    @objc private func submit() {
        func value(_ key: String) -> Double? { fields[key]?.text.flatMap { Double($0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) } }
        guard let width = value("width"), let depth = value("depth"), let x = value("x"), let z = value("z"),
              let degrees = value("yaw"), degrees.isFinite, abs(degrees) <= 360 else {
            invalid("請填寫有效的寬、深、中心座標與方向角；方向角範圍為 -360～360 度。"); return
        }
        let heightText = fields["height"]?.text?.trimmingCharacters(in: .whitespaces) ?? ""
        let height = value("height")
        guard heightText.isEmpty || height != nil else { invalid("柱高請輸入正數，未量測時留白。"); return }
        var column = RoomColumn(id: original?.id ?? UUID(), number: original?.number ?? number,
                                center: ColumnPlanPoint(x: x, z: z), width: width, depth: depth, yaw: degrees * .pi / 180,
                                sectionY: original?.sectionY ?? sectionY, height: height,
                                source: original?.source ?? .manual, isConfirmed: confirmed.isOn)
        column.detection = original?.detection
        if let original, abs(original.center.x - x) > 0.000001 || abs(original.center.z - z) > 0.000001 ||
            abs(original.width - width) > 0.000001 || abs(original.depth - depth) > 0.000001 || abs(original.yaw - column.yaw) > 0.000001 {
            column.source = .manual
            if original.isPartial, let outline = original.detection?.visibleOutline {
                let oldU = SIMD2<Double>(cos(original.yaw), sin(original.yaw)), oldV = SIMD2<Double>(-sin(original.yaw), cos(original.yaw))
                let newU = SIMD2<Double>(cos(column.yaw), sin(column.yaw)), newV = SIMD2<Double>(-sin(column.yaw), cos(column.yaw))
                column.detection?.visibleOutline = outline.map {
                    let offset = $0.vector - original.center.vector
                    return ColumnPlanPoint(column.center.vector + newU * (simd_dot(offset, oldU) / original.width * width)
                        + newV * (simd_dot(offset, oldV) / original.depth * depth))
                }
            }
        }
        if original?.isPartial == true && completeSection.isOn {
            column.detection?.isPartial = false
            column.source = .manual
        }
        guard column.isValid else { invalid("尺寸必須大於 0 並在支援範圍內，座標也必須是有限數值。"); return }
        save(column); dismiss(animated: true)
    }
    private func invalid(_ message: String) {
        let alert = UIAlertController(title: "請檢查柱尺寸", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "知道了", style: .default)); present(alert, animated: true)
    }
}
