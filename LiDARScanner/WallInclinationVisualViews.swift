import UIKit

/// A deliberately exaggerated profile of the OBSERVED span, never a full-height
/// wall reconstruction. The adjacent plan supplies the actual lean direction.
final class WallInclinationProfileView: UIView {
    private var measurement: WallInclinationMeasurement?
    private var tint: UIColor = .systemBlue

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityIdentifier = "inclination.profile"
        accessibilityTraits = .image
        accessibilityLabel = "牆面側視示意"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ measurement: WallInclinationMeasurement?, color: UIColor) {
        self.measurement = measurement; tint = color
        if let value = measurement, let angle = value.tiltDegrees,
           let span = value.heightSpanMeters, let offset = value.horizontalOffset {
            accessibilityValue = String(format: "觀測高度 %.2f 公尺，上緣偏移約 %.1f 公分，偏離垂直 %.2f 度。傾斜放大示意，非比例。",
                span, hypot(offset.x, offset.z) * 100, angle)
        } else { accessibilityValue = "未量測；不提供牆面傾斜示意。" }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        let bottom = CGPoint(x: max(24, bounds.width * 0.25), y: bounds.height - 12)
        let topY: CGFloat = 30
        let reference = UIBezierPath()
        reference.move(to: CGPoint(x: bottom.x, y: topY)); reference.addLine(to: bottom)
        reference.setLineDash([4, 4], count: 2, phase: 0)
        reference.lineWidth = 1.5; UIColor.secondaryLabel.setStroke(); reference.stroke()
        guard let value = measurement, let angle = value.tiltDegrees else {
            InclinationDrawing.text("未量測", in: CGRect(x: bounds.width * 0.42, y: bounds.midY - 8,
                width: bounds.width * 0.58, height: 24), color: .secondaryLabel)
            return
        }
        // Readability only: true magnitude is stated in cm and degrees above.
        // Never imply a horizontal screen direction matches the room direction.
        let shift = angle >= 0.05 ? min(bounds.width * 0.46, max(28, 36 + CGFloat(angle) * 4)) : 0
        let top = CGPoint(x: bottom.x + shift, y: topY)
        let wall = UIBezierPath(); wall.move(to: bottom); wall.addLine(to: top)
        wall.lineWidth = 6; wall.lineCapStyle = .round; tint.setStroke(); wall.stroke()
        if shift > 0 {
            InclinationDrawing.arrow(from: CGPoint(x: bottom.x, y: 20),
                to: CGPoint(x: top.x, y: 20), color: tint, bothEnds: true)
            InclinationDrawing.text("上緣偏移", in: CGRect(x: (bottom.x + top.x) / 2 - 29,
                y: 0, width: 58, height: 17), color: .label)
        }
    }
}

/// RoomPlan supplies wall position only. The arrow uses the fitted plane's
/// horizontal displacement: world +X right and +Z down in the plan.
final class WallInclinationPlanView: UIView {
    private let walls: [FloorPlanDocument.Element]
    private let roomBounds: CGRect
    private var selectedID: UUID?
    private var measurement: WallInclinationMeasurement?
    private var tint: UIColor = .systemBlue

    init(document: FloorPlanDocument) {
        walls = document.elements.filter { $0.kind == .wall }; roomBounds = document.bounds
        super.init(frame: .zero)
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityIdentifier = "inclination.directionPlan"
        accessibilityTraits = .image
        accessibilityLabel = "平面圖牆面位置與上緣偏移方向"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(wallID: UUID?, measurement: WallInclinationMeasurement?, color: UIColor) {
        selectedID = wallID; self.measurement = measurement; tint = color
        let label = walls.first { $0.id == wallID }?.label ?? "尚未選牆"
        let direction = measurement.flatMap { $0.tiltDegrees == nil ? nil : $0.directionText } ?? "方向未量測"
        accessibilityValue = label + "，" + direction
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard roomBounds.width > 0.001, roomBounds.height > 0.001, !walls.isEmpty else { return }
        let drawing = bounds.insetBy(dx: 10, dy: 14)
        let scale = min(drawing.width / roomBounds.width, drawing.height / roomBounds.height)
        func point(_ x: Double, _ z: Double) -> CGPoint {
            CGPoint(x: drawing.midX + (CGFloat(x) - roomBounds.midX) * scale,
                    y: drawing.midY + (CGFloat(z) - roomBounds.midY) * scale)
        }
        for wall in walls {
            let line = UIBezierPath()
            line.move(to: point(wall.start.x, wall.start.y)); line.addLine(to: point(wall.end.x, wall.end.y))
            line.lineWidth = wall.id == selectedID ? 5 : 2
            line.lineCapStyle = .round
            (wall.id == selectedID ? tint : UIColor.tertiaryLabel).setStroke(); line.stroke()
        }
        guard let value = measurement, let angle = value.tiltDegrees, angle >= 0.05,
              let offset = value.horizontalOffset else { return }
        let length = hypot(offset.x, offset.z)
        guard length > 0 else { return }
        let arrowLength = min(28, min(drawing.width, drawing.height) * 0.28)
        let origin = CGPoint(x: drawing.midX, y: drawing.midY)
        let end = CGPoint(x: origin.x + CGFloat(offset.x / length) * arrowLength,
                          y: origin.y + CGFloat(offset.z / length) * arrowLength)
        InclinationDrawing.arrow(from: origin, to: end, color: tint)
        tint.setFill(); UIBezierPath(ovalIn: CGRect(x: origin.x - 2, y: origin.y - 2, width: 4, height: 4)).fill()
    }
}

private enum InclinationDrawing {
    static func arrow(from start: CGPoint, to end: CGPoint, color: UIColor, bothEnds: Bool = false) {
        let angle = atan2(end.y - start.y, end.x - start.x)
        let path = UIBezierPath(); path.move(to: start); path.addLine(to: end)
        func head(_ point: CGPoint, _ heading: CGFloat) {
            for side: CGFloat in [-1, 1] {
                path.move(to: point)
                path.addLine(to: CGPoint(x: point.x - 6 * cos(heading + side * .pi / 6),
                                        y: point.y - 6 * sin(heading + side * .pi / 6)))
            }
        }
        head(end, angle); if bothEnds { head(start, angle + .pi) }
        color.setStroke(); path.lineWidth = 1.7; path.lineCapStyle = .round; path.stroke()
    }
    static func text(_ text: String, in rect: CGRect, color: UIColor) {
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center
        (text as NSString).draw(in: rect, withAttributes: [.font: UIFont.systemFont(ofSize: 12),
            .foregroundColor: color, .paragraphStyle: paragraph])
    }
}
