import UIKit
import SceneKit
import simd

enum SavedScanSceneBuilder {
    static func mesh(_ geometry: SavedScanGeometry) -> SCNNode {
        guard !geometry.triangles.isEmpty else { return PointCloudRenderer.createPreviewNode(points: geometry.points, colors: geometry.colors, maxPointCount: 500_000) }
        let vertices = SCNGeometrySource(vertices: geometry.points)
        let indices = geometry.triangles.withUnsafeBytes { Data($0) }
        let element = SCNGeometryElement(data: indices, primitiveType: .triangles, primitiveCount: geometry.triangles.count / 3, bytesPerIndex: 4)
        let shape = SCNGeometry(sources: [vertices], elements: [element])
        let material = SCNMaterial()
        material.diffuse.contents = UIColor(red: 0.47, green: 0.86, blue: 0.63, alpha: 1)
        material.isDoubleSided = true
        shape.materials = [material]
        return SCNNode(geometry: shape)
    }

    static func cad(_ document: SavedCADDocument) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = UIColor.white
        if !document.is2D {
            let ambient = SCNNode()
            ambient.light = SCNLight(); ambient.light?.type = .ambient
            ambient.light?.color = UIColor.white; ambient.light?.intensity = 600
            scene.rootNode.addChildNode(ambient)
            for (angle, intensity) in [(Float(-0.7), CGFloat(700)), (Float(2.2), CGFloat(250))] {
                let light = SCNNode()
                light.light = SCNLight(); light.light?.type = .directional
                light.light?.color = UIColor.white; light.light?.intensity = intensity
                light.eulerAngles = SCNVector3(-Float.pi / 3, angle, 0)
                scene.rootNode.addChildNode(light)
            }
        }
        func color(_ layer: String) -> UIColor {
            switch layer.uppercased() {
            case "DOORS": return .systemOrange
            case "WINDOWS": return .systemBlue
            case "OPENINGS": return .systemTeal
            case "COLUMNS", "COLUMN_CENTERS": return .systemIndigo
            default: return UIColor(white: 0.15, alpha: 1)
            }
        }
        func add(_ vertices: [SCNVector3], type: SCNGeometryPrimitiveType, count: Int, layer: String) {
            let indices = (0..<UInt32(vertices.count)).map { $0 }
            let data = indices.withUnsafeBytes { Data($0) }
            let element = SCNGeometryElement(data: data, primitiveType: type, primitiveCount: count, bytesPerIndex: 4)
            var sources = [SCNGeometrySource(vertices: vertices)]
            if type == .triangles {
                var normals: [SCNVector3] = []
                normals.reserveCapacity(vertices.count)
                for index in stride(from: 0, to: vertices.count, by: 3) {
                    let a = SIMD3<Float>(vertices[index]), b = SIMD3<Float>(vertices[index + 1]), c = SIMD3<Float>(vertices[index + 2])
                    let cross = simd_cross(b - a, c - a)
                    let normal = simd_length_squared(cross) > 1e-16 ? simd_normalize(cross) : SIMD3<Float>(0, 1, 0)
                    normals.append(contentsOf: Array(repeating: SCNVector3(normal), count: 3))
                }
                sources.append(SCNGeometrySource(normals: normals))
            }
            let geometry = SCNGeometry(sources: sources, elements: [element])
            let material = SCNMaterial()
            let isSurface = type == .triangles
            material.diffuse.contents = isSurface && !["DOORS", "WINDOWS", "OPENINGS"].contains(layer.uppercased())
                ? UIColor(red: 0.84, green: 0.86, blue: 0.90, alpha: 1) : color(layer)
            material.isDoubleSided = true
            material.lightingModel = isSurface ? .lambert : .constant
            if isSurface {
                material.ambient.contents = material.diffuse.contents
                material.emission.contents = UIColor(white: 0.04, alpha: 1)
            }
            if layer.uppercased() == "WINDOWS" && isSurface {
                material.transparency = 0.35
                material.writesToDepthBuffer = false
            }
            geometry.materials = [material]
            let node = SCNNode(geometry: geometry)
            node.name = "cad.\(layer).\(isSurface ? "surfaces" : "lines")"
            if layer.uppercased() == "WINDOWS" && isSurface { node.renderingOrder = 5 }
            scene.rootNode.addChildNode(node)
        }
        for (layer, lines) in Dictionary(grouping: document.lines, by: \.layer) {
            add(lines.flatMap { [$0.start, $0.end] }, type: .line, count: lines.count, layer: layer)
        }
        for (layer, faces) in Dictionary(grouping: document.faces, by: \.layer) {
            add(faces.flatMap(\.vertices), type: .triangles, count: faces.count, layer: layer)
        }
        for text in document.texts {
            let shape = SCNText(string: text.value, extrusionDepth: 0)
            shape.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
            shape.flatness = 0.5
            shape.firstMaterial?.diffuse.contents = color(text.layer)
            shape.firstMaterial?.lightingModel = .constant
            shape.firstMaterial?.isDoubleSided = true
            let node = SCNNode(geometry: shape), bounds = shape.boundingBox
            let scale = text.height / max(0.001, bounds.max.y - bounds.min.y)
            node.scale = SCNVector3(scale, scale, scale)
            node.pivot = SCNMatrix4MakeTranslation(text.centered ? (bounds.min.x + bounds.max.x) / 2 : bounds.min.x,
                                                 text.verticallyCentered ? (bounds.min.y + bounds.max.y) / 2 : 0, 0)
            node.simdOrientation = simd_quatf(angle: text.angle, axis: SIMD3<Float>(0, 1, 0)) * simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
            node.position = SCNVector3(text.position.x, text.position.y + 0.002, text.position.z)
            scene.rootNode.addChildNode(node)
        }
        return scene
    }

    static func fitCamera(scene: SCNScene, view: SCNView, is2D: Bool = false,
                          bounds explicitBounds: (min: SCNVector3, max: SCNVector3)? = nil) {
        let bounds = explicitBounds ?? scene.rootNode.boundingBox
        let center = SCNVector3((bounds.min.x + bounds.max.x) / 2, (bounds.min.y + bounds.max.y) / 2, (bounds.min.z + bounds.max.z) / 2)
        let extent = max(0.2, max(bounds.max.x - bounds.min.x, max(bounds.max.y - bounds.min.y, bounds.max.z - bounds.min.z)))
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.zNear = 0.001
        camera.camera?.zFar = Double(max(100, extent * 30))
        camera.camera?.usesOrthographicProjection = is2D
        let aspect = Float(max(0.1, view.bounds.width / max(1, view.bounds.height)))
        camera.camera?.orthographicScale = Double(max((bounds.max.z - bounds.min.z) / 2,
                                                     (bounds.max.x - bounds.min.x) / (2 * aspect)) * 1.15)
        camera.position = is2D ? SCNVector3(center.x, center.y + extent * 2, center.z)
            : SCNVector3(center.x + extent, center.y + extent * 0.8, center.z + extent)
        camera.look(at: center, up: is2D ? SCNVector3(0, 0, -1) : SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        scene.rootNode.addChildNode(camera)
        view.scene = scene
        view.pointOfView = camera
        view.defaultCameraController.target = center
        if is2D { view.defaultCameraController.interactionMode = .pan }
    }
}
