#if DEBUG
import Foundation
import simd

/// Measured-looking values must always be identified as synthetic.
enum WallInclinationPreview {
    static let document: FloorPlanDocument = {
        let source = FloorPlanDocument.preview
        let elements = source.elements.enumerated().map { index, element in
            FloorPlanDocument.Element(id: UUID(uuidString: String(format: "1A100000-0000-0000-0000-%012d", index + 1))!,
                kind: element.kind, index: Int(element.label.split(separator: " ").last!.dropFirst())!,
                length: element.length, height: element.height, transform: element.transform,
                polygonCorners: element.polygonCorners)!
        }
        return FloorPlanDocument(elements: elements)
    }()
    static func triangles(tilt: Double = 1.5, floorSlope: Double = 0, includeFloor: Bool = true,
                          shortHeight: Bool = false, noise: Double = 0) -> [[SIMD3<Float>]] {
        var triangles: [[SIMD3<Float>]] = []
        func patch(_ uCount: Int, _ vCount: Int, point: (Double, Double) -> SIMD3<Float>) {
            for u in 0..<uCount { for v in 0..<vCount {
                let a = point(Double(u) / Double(uCount), Double(v) / Double(vCount))
                let b = point(Double(u + 1) / Double(uCount), Double(v) / Double(vCount))
                let c = point(Double(u + 1) / Double(uCount), Double(v + 1) / Double(vCount))
                let d = point(Double(u) / Double(uCount), Double(v + 1) / Double(vCount))
                triangles += [[a, b, c], [a, c, d]]
            } }
        }
        for wall in document.elements where wall.kind == .wall && wall.label != "牆 W3" {
            let a = SIMD3<Double>(wall.start.x, 0, wall.start.y), b = SIMD3<Double>(wall.end.x, 0, wall.end.y)
            let tangent = simd_normalize(b - a), normal = SIMD3<Double>(-tangent.z, 0, tangent.x)
            let degrees = wall.label == "牆 W2" ? tilt : 0
            patch(30, 24) { u, v in
                let y = shortHeight ? 1.1 + v * 0.3 : 0.05 + v * 2.6
                let deviation = noise * sin(u * 173 + v * 127)
                let p = a + (b - a) * (0.02 + u * 0.96) + SIMD3(0, y, 0)
                    + normal * (tan(degrees * .pi / 180) * y + deviation)
                return SIMD3<Float>(p)
            }
        }
        if includeFloor {
            patch(36, 30) { u, v in
                let x = -2.4 + u * 4.8, z = -1.9 + v * 3.8
                return SIMD3<Float>(Float(x), Float(tan(floorSlope * .pi / 180) * z), Float(z))
            }
        }
        return triangles
    }
    static let report = WallInclinationAnalyzer.analyze(document: document, triangles: triangles(), isSynthetic: true)
}
#endif
