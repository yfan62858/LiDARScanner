import UIKit

final class WallElevationView: UIView, UIScrollViewDelegate {
    let document: WallElevationDocument
    private let canvas = WallElevationCanvasView()
    private let scroll = UIScrollView()
    private let directions = UISegmentedControl(items: WallElevationDocument.Direction.allCases.map(\.title))
    private var currentIndex = 0
    var onElevationChanged: ((WallElevationDocument.Elevation) -> Void)?
    var onOpeningSelected: ((WallElevationDocument.Opening?) -> Void)?
    var currentElevation: WallElevationDocument.Elevation { document.elevations[currentIndex] }
    var selectedOpening: WallElevationDocument.Opening? { currentElevation.openings.first { $0.id == canvas.selectedID } }

    init(document: FloorPlanDocument) {
        self.document = WallElevationDocument(document: document)
        super.init(frame: .zero)
        backgroundColor = .white
        accessibilityIdentifier = "roomplan.elevation"
        directions.selectedSegmentIndex = 0
        directions.accessibilityIdentifier = "roomplan.elevation.direction"
        directions.accessibilityLabel = "立面方向"
        directions.addTarget(self, action: #selector(changeDirection), for: .valueChanged)
        let note = UILabel()
        note.numberOfLines = 0; note.font = .preferredFont(forTextStyle: .caption1); note.textColor = .secondaryLabel
        note.text = "前＝平面圖上方，後＝下方；左、右依平面圖。從室內看向各方向，斜牆依方向投影。單位 m，高度以全室最低牆底為 0，尺寸為掃描估計。"
        if self.document.hasCurvedSurfaces { note.text! += "曲面以直線近似。" }
        if self.document.unmatchedOpenings > 0 { note.text! += "另有 \(self.document.unmatchedOpenings) 個門窗／開口未匹配到牆面。" }
        scroll.minimumZoomScale = 1; scroll.maximumZoomScale = 5; scroll.delegate = self
        scroll.setContentHuggingPriority(UILayoutPriority(1), for: .vertical)
        scroll.addSubview(canvas)
        canvas.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            canvas.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            canvas.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            canvas.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])
        let stack = UIStackView(arrangedSubviews: [directions, scroll, note])
        stack.axis = .vertical; stack.spacing = 8; stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            directions.heightAnchor.constraint(equalToConstant: 44)
        ])
        directions.setContentCompressionResistancePriority(.required, for: .vertical)
        note.setContentCompressionResistancePriority(.required, for: .vertical)
        note.setContentHuggingPriority(.required, for: .vertical)
        canvas.onSelect = { [weak self] opening in self?.onOpeningSelected?(opening) }
        updateElevation(notify: false)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { canvas }

    func focus(on elementID: UUID) {
        // Prefer the current direction when an oblique wall appears in two views.
        if !currentElevation.contains(elementID) {
            guard let index = document.elevations.firstIndex(where: { $0.contains(elementID) }) else { return }
            currentIndex = index; updateElevation(notify: false)
        }
        canvas.selectedID = currentElevation.openings.contains { $0.id == elementID } ? elementID : nil
    }

    private func updateElevation(notify: Bool = true) {
        scroll.setZoomScale(1, animated: false)
        canvas.elevation = currentElevation
        directions.selectedSegmentIndex = currentIndex
        if notify { onElevationChanged?(currentElevation) }
    }
    @objc private func changeDirection() {
        currentIndex = directions.selectedSegmentIndex
        updateElevation()
    }
}
