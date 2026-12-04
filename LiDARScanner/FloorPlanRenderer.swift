import UIKit

struct FloorPlanRenderer {
    struct Layout {
        let scale: CGFloat
        let origin: CGPoint
        func project(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x * scale + origin.x, y: point.y * scale + origin.y)
        }
    }

    static func layout(document: FloorPlanDocument, rect: CGRect) -> Layout {
        let bounds = document.bounds
        let drawingRect = rect.insetBy(dx: min(74, rect.width * 0.18), dy: min(72, rect.height * 0.18))
        let scale = max(0.01, min(drawingRect.width / bounds.width, drawingRect.height / bounds.height))
        return Layout(scale: scale, origin: CGPoint(x: rect.midX - bounds.midX * scale,
                                                    y: rect.midY - bounds.midY * scale))
    }

    static func draw(document: FloorPlanDocument, in rect: CGRect, context: CGContext, selectedID: UUID? = nil,
                     showsSurfaceLabels: Bool = true) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(UIColor.white.cgColor)
        context.fill(rect)
        guard !document.elements.isEmpty || !document.columns.isEmpty else {
            text("尚無可繪製的牆、門或窗", center: CGPoint(x: rect.midX, y: rect.midY), size: 16, color: .darkGray)
            return
        }
        let layout = layout(document: document, rect: rect)
        // Paint walls first, then erase wall strokes beneath doors/windows/openings.
        let ordered = document.elements.filter { $0.kind == .wall }
            + document.elements.filter { $0.kind != .wall }
        for element in ordered {
            let a = layout.project(element.start), b = layout.project(element.end)
            if element.kind != .wall {
                line(a, b, color: .white, width: 13, context: context)
            }
            if element.id == selectedID {
                line(a, b, color: UIColor.systemYellow.withAlphaComponent(0.7), width: 19, context: context)
            }
            context.setLineDash(phase: 0, lengths: element.kind == .opening ? [5, 4] : [])
            line(a, b, color: element.kind.color, width: element.kind == .wall ? 7 : 4, context: context)
            context.setLineDash(phase: 0, lengths: [])
            if element.kind == .window {
                let dx = b.x - a.x, dy = b.y - a.y, length = max(1, hypot(b.x - a.x, b.y - a.y))
                let n = CGPoint(x: -dy / length * 3, y: dx / length * 3)
                line(CGPoint(x: a.x + n.x, y: a.y + n.y), CGPoint(x: b.x + n.x, y: b.y + n.y),
                     color: element.kind.color, width: 1, context: context)
            }
        }
        var occupied: [CGRect] = document.columns.map { column in
            let points = column.corners.map { layout.project($0.cgPoint) }
            return CGRect(x: points.map(\.x).min()!, y: points.map(\.y).min()!,
                          width: points.map(\.x).max()! - points.map(\.x).min()!,
                          height: points.map(\.y).max()! - points.map(\.y).min()!).insetBy(dx: -4, dy: -4)
        }
        for element in document.elements where showsSurfaceLabels {
            let a = layout.project(element.start), b = layout.project(element.end)
            let dx = b.x - a.x, dy = b.y - a.y, length = max(1, hypot(dx, dy))
            let midpoint = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            var nx = -dy / length, ny = dx / length
            // Wall labels face outward; opening labels face inward, away from wall dimensions.
            if nx * (midpoint.x - rect.midX) + ny * (midpoint.y - rect.midY) < 0 { nx = -nx; ny = -ny }
            if element.kind != .wall { nx = -nx; ny = -ny }
            let caption = String(format: "%@  %.2f m", element.label, element.length)
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11, weight: .medium)]
            let size = (caption as NSString).size(withAttributes: attributes)
            var labelRect = CGRect.zero
            // Include the caption's extent along the normal so horizontal text beside
            // a vertical wall never paints a white gap through the actual wall.
            let baseOffset = 18 + (abs(nx) * size.width + abs(ny) * size.height) / 2
            for offset in stride(from: baseOffset, through: baseOffset + 60, by: 15) {
                let center = CGPoint(x: midpoint.x + nx * offset, y: midpoint.y + ny * offset)
                labelRect = CGRect(x: center.x - size.width / 2 - 3, y: center.y - size.height / 2 - 3,
                                   width: size.width + 6, height: size.height + 6)
                labelRect.origin.x = min(max(labelRect.minX, rect.minX + 2), rect.maxX - labelRect.width - 2)
                labelRect.origin.y = min(max(labelRect.minY, rect.minY + 2), rect.maxY - labelRect.height - 2)
                if !occupied.contains(where: { $0.intersects(labelRect) }) { break }
            }
            occupied.append(labelRect)
            if element.kind == .wall {
                let p = CGPoint(x: a.x + nx * 13, y: a.y + ny * 13)
                let q = CGPoint(x: b.x + nx * 13, y: b.y + ny * 13)
                line(p, q, color: .gray, width: 0.6, context: context)
                for point in [p, q] {
                    line(CGPoint(x: point.x - nx * 3, y: point.y - ny * 3),
                         CGPoint(x: point.x + nx * 3, y: point.y + ny * 3), color: .gray, width: 0.6, context: context)
                }
            }
            context.setFillColor(UIColor.white.withAlphaComponent(0.95).cgColor)
            context.fill(labelRect)
            text(caption, center: CGPoint(x: labelRect.midX, y: labelRect.midY), size: 11, color: element.kind.color)
        }
        drawColumns(document: document, in: rect, context: context, selectedID: selectedID, occupiedLabels: occupied)
    }

    static func drawColumns(document: FloorPlanDocument, in rect: CGRect, context: CGContext, selectedID: UUID? = nil,
                            occupiedLabels: [CGRect] = []) {
        let layout = layout(document: document, rect: rect)
        context.saveGState()
        defer { context.restoreGState() }
        var occupied = occupiedLabels + document.columns.map { column in
            let points = column.corners.map { layout.project($0.cgPoint) }
            return CGRect(x: points.map(\.x).min()!, y: points.map(\.y).min()!,
                          width: points.map(\.x).max()! - points.map(\.x).min()!,
                          height: points.map(\.y).max()! - points.map(\.y).min()!).insetBy(dx: -4, dy: -4)
        }
        for column in document.columns where column.isValid {
            let corners = column.corners.map { layout.project($0.cgPoint) }
            guard let first = corners.first else { continue }
            let color: UIColor = column.isConfirmed ? .systemIndigo : .systemOrange
            context.beginPath(); context.move(to: first)
            for point in corners.dropFirst() { context.addLine(to: point) }
            context.closePath()
            context.setFillColor(color.withAlphaComponent(column.id == selectedID ? 0.35 : 0.16).cgColor)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(column.id == selectedID ? 3 : 1.8)
            context.setLineDash(phase: 0, lengths: column.isPartial || !column.isConfirmed ? [4, 3] : [])
            context.drawPath(using: .fillStroke)
            context.setLineDash(phase: 0, lengths: [])
            if column.isPartial {
                let observed = column.visibleOutline.map { layout.project($0.cgPoint) }
                context.setLineWidth(column.id == selectedID ? 4 : 3)
                context.beginPath(); context.move(to: observed[0])
                for point in observed.dropFirst() { context.addLine(to: point) }
                context.strokePath()
            }
            let center = layout.project(column.center.cgPoint)
            line(CGPoint(x: center.x - 4, y: center.y), CGPoint(x: center.x + 4, y: center.y), color: color, width: 1, context: context)
            line(CGPoint(x: center.x, y: center.y - 4), CGPoint(x: center.x, y: center.y + 4), color: color, width: 1, context: context)
            let caption = column.label + (column.isPartial ? " " + column.kindTitle : "") + (column.isConfirmed ? "" : " 待確認")
            let size = (caption as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 11, weight: .medium)])
            let radius = CGFloat(max(column.width, column.depth)) * layout.scale / 2
            let preferredAngle: CGFloat = column.isPartial ? atan2(rect.midY - center.y, rect.midX - center.x) : CGFloat.pi / 2
            let labelWidth: CGFloat = size.width + 6
            let labelHeight: CGFloat = size.height + 6
            let offsets: [CGFloat] = [radius + 17, radius + 34, radius + 52, radius + 72]
            let turns: [CGFloat] = [0, CGFloat.pi / 2, -CGFloat.pi / 2, CGFloat.pi, CGFloat.pi / 4, -CGFloat.pi / 4]
            var chosen = CGRect.zero, bestPenalty = CGFloat.greatestFiniteMagnitude
            for offset in offsets {
                for turn in turns {
                    let angle: CGFloat = preferredAngle + turn
                    let anchor = CGPoint(x: center.x + cos(angle) * offset, y: center.y + sin(angle) * offset)
                    let labelX: CGFloat = anchor.x - labelWidth / 2
                    let labelY: CGFloat = anchor.y - labelHeight / 2
                    var label = CGRect(x: labelX, y: labelY, width: labelWidth, height: labelHeight)
                    label.origin.x = min(max(rect.minX + 4, label.origin.x), rect.maxX - label.width - 4)
                    label.origin.y = min(max(rect.minY + 4, label.origin.y), rect.maxY - label.height - 4)
                    let overlap = occupied.reduce(CGFloat.zero) { total, other in
                        let intersection = label.intersection(other)
                        return total + (intersection.isNull ? 0 : intersection.width * intersection.height)
                    }
                    let penalty = overlap * 100 + offset + abs(turn) * 2
                    if penalty < bestPenalty { chosen = label; bestPenalty = penalty }
                }
            }
            occupied.append(chosen)
            if hypot(chosen.midX - center.x, chosen.midY - center.y) > radius + 28 {
                line(center, CGPoint(x: chosen.midX, y: chosen.midY), color: color.withAlphaComponent(0.5), width: 0.6, context: context)
            }
            context.setFillColor(UIColor.white.withAlphaComponent(0.92).cgColor)
            context.fill(chosen)
            text(caption, center: CGPoint(x: chosen.midX, y: chosen.midY), size: 11, color: color)
        }
    }

    static func nearestColumn(to point: CGPoint, document: FloorPlanDocument, rect: CGRect) -> RoomColumn? {
        let layout = layout(document: document, rect: rect)
        let world = ColumnPlanPoint(x: Double((point.x - layout.origin.x) / layout.scale),
                                    z: Double((point.y - layout.origin.y) / layout.scale))
        return document.columns.filter { column in
            let dx = world.x - column.center.x, dz = world.z - column.center.z
            let u = dx * cos(column.yaw) + dz * sin(column.yaw)
            let v = -dx * sin(column.yaw) + dz * cos(column.yaw)
            let tolerance = Double(12 / layout.scale)
            return abs(u) <= column.width / 2 + tolerance && abs(v) <= column.depth / 2 + tolerance
        }.min { hypot($0.center.x - world.x, $0.center.z - world.z) < hypot($1.center.x - world.x, $1.center.z - world.z) }
    }

    static func drawPage(document: FloorPlanDocument, size: CGSize, context: CGContext) {
        UIColor.white.setFill()
        context.fill(CGRect(origin: .zero, size: size))
        text("RoomPlan 房間平面圖", center: CGPoint(x: size.width / 2, y: 30), size: 22, color: .black)
        text(document.summary, center: CGPoint(x: size.width / 2, y: 58), size: 12, color: .darkGray)
        draw(document: document, in: CGRect(x: 20, y: 80, width: size.width - 40, height: size.height - 140), context: context)
        text("牆 W · 門 D · 窗 F · 開口 O · 柱 C     單位：公尺（m）", center: CGPoint(x: size.width / 2, y: size.height - 38), size: 11, color: .darkGray)
        text(document.drawingNote, center: CGPoint(x: size.width / 2, y: size.height - 20), size: 10, color: .darkGray)
    }

    static func nearestElement(to point: CGPoint, document: FloorPlanDocument, rect: CGRect, threshold: CGFloat = 24) -> FloorPlanDocument.Element? {
        let layout = layout(document: document, rect: rect)
        return document.elements.compactMap { element -> (FloorPlanDocument.Element, CGFloat)? in
            let a = layout.project(element.start), b = layout.project(element.end)
            let dx = b.x - a.x, dy = b.y - a.y
            let t = min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / max(0.001, dx * dx + dy * dy)))
            let distance = hypot(point.x - a.x - t * dx, point.y - a.y - t * dy)
            return distance <= threshold ? (element, distance) : nil
        }.min {
            // At the same location, select the door/window instead of its parent wall.
            abs($0.1 - $1.1) < 1 ? ($0.0.kind != .wall && $1.0.kind == .wall) : $0.1 < $1.1
        }?.0
    }

    private static func line(_ a: CGPoint, _ b: CGPoint, color: UIColor, width: CGFloat, context: CGContext) {
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(width)
        context.setLineCap(.butt)
        context.beginPath(); context.move(to: a); context.addLine(to: b); context.strokePath()
    }

    private static func text(_ value: String, center: CGPoint, size: CGFloat, color: UIColor) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: color
        ]
        let measured = (value as NSString).size(withAttributes: attributes)
        (value as NSString).draw(at: CGPoint(x: center.x - measured.width / 2, y: center.y - measured.height / 2), withAttributes: attributes)
    }
}

final class FloorPlanCanvasView: UIView {
    var document: FloorPlanDocument { didSet { setNeedsDisplay() } }
    var selectedID: UUID? { didSet { setNeedsDisplay() } }
    var onSelect: ((FloorPlanDocument.Element) -> Void)?
    var onSelectColumn: ((RoomColumn) -> Void)?

    init(document: FloorPlanDocument) {
        self.document = document
        super.init(frame: .zero)
        backgroundColor = .white
        isOpaque = true
        contentMode = .redraw
        accessibilityIdentifier = "roomplan.floorplan"
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(selectElement(_:))))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        FloorPlanRenderer.draw(document: document, in: bounds, context: context, selectedID: selectedID)
    }
    @objc private func selectElement(_ gesture: UITapGestureRecognizer) {
        if let column = FloorPlanRenderer.nearestColumn(to: gesture.location(in: self), document: document, rect: bounds) {
            selectedID = column.id
            onSelectColumn?(column)
            return
        }
        guard let element = FloorPlanRenderer.nearestElement(to: gesture.location(in: self), document: document, rect: bounds) else { return }
        selectedID = element.id
        onSelect?(element)
    }
}
