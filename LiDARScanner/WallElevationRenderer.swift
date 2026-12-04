import UIKit

enum WallElevationRenderer {
    struct Layout {
        let scale: CGFloat, origin: CGPoint
        func project(_ point: CGPoint) -> CGPoint {
            CGPoint(x: origin.x + point.x * scale, y: origin.y - point.y * scale)
        }
    }

    static func layout(elevation: WallElevationDocument.Elevation, rect: CGRect) -> Layout {
        let insetX = min(64, rect.width * 0.17), insetY = min(64, rect.height * 0.19)
        let scale = max(0.001, min(max(1, rect.width - 2 * insetX) / elevation.width,
                                   max(1, rect.height - 2 * insetY) / elevation.height))
        return Layout(scale: scale, origin: CGPoint(x: rect.midX - elevation.width * scale / 2,
                                                    y: rect.midY + elevation.height * scale / 2 - 4))
    }

    static func path(_ outline: [CGPoint], layout: Layout) -> CGPath {
        let path = CGMutablePath()
        if let first = outline.first {
            path.move(to: layout.project(first))
            outline.dropFirst().forEach { path.addLine(to: layout.project($0)) }
            path.closeSubpath()
        }
        return path
    }

    static func opening(at point: CGPoint, elevation: WallElevationDocument.Elevation, rect: CGRect) -> WallElevationDocument.Opening? {
        let layout = layout(elevation: elevation, rect: rect)
        for wall in elevation.walls.reversed() where path(wall.outline, layout: layout).contains(point) {
            // Stop at the visible wall, rather than selecting an opening hidden behind it.
            return wall.openings.filter { path($0.outline, layout: layout).contains(point) }
                .min { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
        }
        return nil
    }

    static func draw(elevation: WallElevationDocument.Elevation?, in rect: CGRect, context: CGContext, selectedID: UUID?) {
        context.saveGState(); defer { context.restoreGState() }
        context.setFillColor(UIColor.white.cgColor); context.fill(rect)
        guard let elevation else { return }
        text("\(elevation.direction.title)立面 · 平面圖\(elevation.direction.planSide)", center: CGPoint(x: rect.midX, y: rect.minY + 23), size: 17, color: .black, context: context)
        guard !elevation.walls.isEmpty else {
            text("此方向尚無可繪製的牆面", center: CGPoint(x: rect.midX, y: rect.midY), size: 16, color: .darkGray, context: context)
            return
        }
        let layout = layout(elevation: elevation, rect: rect)
        for wall in elevation.walls { draw(wall: wall, layout: layout, context: context, selectedID: selectedID) }
        let left = layout.origin.x, right = left + elevation.width * layout.scale
        let bottom = layout.origin.y, top = bottom - elevation.height * layout.scale
        dimension(from: CGPoint(x: left, y: bottom + 23), to: CGPoint(x: right, y: bottom + 23),
                  label: String(format: "%.2f m（投影寬）", elevation.width), vertical: false, context: context)
        dimension(from: CGPoint(x: left - 24, y: top), to: CGPoint(x: left - 24, y: bottom),
                  label: String(format: "%.2f m", elevation.height), vertical: true, context: context)
        text("全室最低牆底 0.00 m · 點選門窗查看高度", center: CGPoint(x: rect.midX, y: rect.maxY - 15),
             size: 11, color: .darkGray, context: context)
    }

    private static func draw(wall: WallElevationDocument.ProjectedWall, layout: Layout, context: CGContext, selectedID: UUID?) {
        let wallPath = path(wall.outline, layout: layout)
        context.addPath(wallPath)
        context.setFillColor(UIColor(white: 0.94, alpha: 1).cgColor)
        context.fillPath()
        context.saveGState()
        context.addPath(wallPath); context.clip()
        for opening in wall.openings {
            let shape = path(opening.outline, layout: layout), color = opening.element.kind.color
            context.addPath(shape)
            context.setFillColor((opening.id == selectedID ? UIColor.systemYellow.withAlphaComponent(0.4) : color.withAlphaComponent(0.12)).cgColor)
            context.fillPath()
            context.setLineDash(phase: 0, lengths: opening.element.kind == .opening ? [6, 4] : [])
            context.addPath(shape); context.setStrokeColor(color.cgColor); context.setLineWidth(2.5); context.strokePath()
            context.setLineDash(phase: 0, lengths: [])
            let center = layout.project(CGPoint(x: opening.bounds.midX, y: opening.bounds.midY))
            let caption = opening.bounds.width * layout.scale < 100 || opening.bounds.height * layout.scale < 55
                ? opening.element.label
                : opening.element.label + String(format: "\n%.2f × %.2f m", opening.element.length, opening.element.height)
            text(caption, center: center, size: 12, color: color, context: context)
        }
        context.restoreGState()
        context.addPath(wallPath); context.setStrokeColor(FloorPlanDocument.Kind.wall.color.cgColor)
        context.setLineWidth(3); context.strokePath()
        let minX = wall.outline.map(\.x).min()!, maxX = wall.outline.map(\.x).max()!, top = wall.outline.map(\.y).max()!
        if (maxX - minX) * layout.scale > 45 {
            let point = layout.project(CGPoint(x: (minX + maxX) / 2, y: top))
            text(wall.element.label, center: CGPoint(x: point.x, y: point.y - 12), size: 11, color: .darkGray, context: context)
        }
    }

    private static func dimension(from a: CGPoint, to b: CGPoint, label: String, vertical: Bool, context: CGContext) {
        context.setStrokeColor(UIColor.gray.cgColor); context.setLineWidth(0.8)
        context.beginPath(); context.move(to: a); context.addLine(to: b)
        for point in [a, b] {
            context.move(to: CGPoint(x: point.x - 4, y: point.y - 4))
            context.addLine(to: CGPoint(x: point.x + 4, y: point.y + 4))
        }
        context.strokePath()
        text(label, center: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), size: 12, color: .darkGray,
             context: context, angle: vertical ? -.pi / 2 : 0)
    }

    private static func text(_ value: String, center: CGPoint, size: CGFloat, color: UIColor, context: CGContext, angle: CGFloat = 0) {
        let style = NSMutableParagraphStyle(); style.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: .medium),
                                                        .foregroundColor: color, .paragraphStyle: style]
        let bounds = (value as NSString).boundingRect(with: CGSize(width: 300, height: 100), options: [.usesLineFragmentOrigin], attributes: attributes, context: nil)
        context.saveGState(); defer { context.restoreGState() }
        context.translateBy(x: center.x, y: center.y); context.rotate(by: angle)
        let rect = CGRect(x: -bounds.width / 2 - 3, y: -bounds.height / 2 - 2, width: bounds.width + 6, height: bounds.height + 4)
        context.setFillColor(UIColor.white.withAlphaComponent(0.92).cgColor); context.fill(rect)
        (value as NSString).draw(in: rect.insetBy(dx: 3, dy: 2), withAttributes: attributes)
    }
}

final class WallElevationCanvasView: UIView {
    var elevation: WallElevationDocument.Elevation? { didSet { selectedID = nil; setNeedsDisplay() } }
    var selectedID: UUID? {
        didSet {
            setNeedsDisplay()
            accessibilityValue = elevation?.openings.first { $0.id == selectedID }?.details ?? elevation?.details
        }
    }
    var onSelect: ((WallElevationDocument.Opening?) -> Void)?

    init() {
        super.init(frame: .zero)
        backgroundColor = .white; isOpaque = true; contentMode = .redraw
        accessibilityIdentifier = "roomplan.elevation.canvas"
        isAccessibilityElement = true; accessibilityLabel = "方向立面圖"
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(selectOpening(_:))))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        WallElevationRenderer.draw(elevation: elevation, in: bounds, context: context, selectedID: selectedID)
    }
    @objc private func selectOpening(_ gesture: UITapGestureRecognizer) {
        guard let elevation else { return }
        let opening = WallElevationRenderer.opening(at: gesture.location(in: self), elevation: elevation, rect: bounds)
        selectedID = opening?.id; onSelect?(opening)
    }
}
