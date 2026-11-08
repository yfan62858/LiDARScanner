import SceneKit
import UIKit

class PointCloudRenderer {
    // 建立點雲節點
    static func createNode(points: [SCNVector3], colors: [SCNVector3]) -> SCNNode {
        let vertexSource = SCNGeometrySource(vertices: points)
        
        var colorData = Data()
        colorData.reserveCapacity(points.count * 12)
        for index in points.indices {
            let c = index < colors.count ? colors[index] : SCNVector3(0.75, 0.75, 0.75)
            // 🔥 修正：必須先宣告為變數 var 才能使用 & 取地址
            var r = Float(c.x); var g = Float(c.y); var b = Float(c.z)
            colorData.append(Data(bytes: &r, count: 4))
            colorData.append(Data(bytes: &g, count: 4))
            colorData.append(Data(bytes: &b, count: 4))
        }
        
        let colorSource = SCNGeometrySource(data: colorData, semantic: .color, vectorCount: points.count, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
        let element = SCNGeometryElement(data: nil, primitiveType: .point, primitiveCount: points.count, bytesPerIndex: 0)
        let geometry = SCNGeometry(sources: [vertexSource, colorSource], elements: [element])
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = UIColor.white
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }

    static func createPreviewNode(points: [SCNVector3], colors: [SCNVector3], maxPointCount: Int, origin: SCNVector3? = nil) -> SCNNode {
        var previewPoints: [SCNVector3] = []
        var previewColors: [SCNVector3] = []
        let pointLimit = maxPointCount > 0 ? min(points.count, maxPointCount) : points.count
        previewPoints.reserveCapacity(pointLimit)
        previewColors.reserveCapacity(pointLimit)

        for sampleIndex in 0..<pointLimit {
            let index = pointLimit == points.count ? sampleIndex : (sampleIndex * points.count) / pointLimit
            let point = points[index]
            if let origin {
                previewPoints.append(SCNVector3(point.x - origin.x, point.y - origin.y, point.z - origin.z))
            } else {
                previewPoints.append(point)
            }
            if index < colors.count {
                previewColors.append(colors[index])
            } else {
                previewColors.append(SCNVector3(0.75, 0.75, 0.75))
            }
        }

        return createNode(points: previewPoints, colors: previewColors)
    }
    
    static func createCameraVisual(transform: simd_float4x4) -> SCNNode {
        let box = SCNBox(width: 0.03, height: 0.02, length: 0.05, chamferRadius: 0)
        box.firstMaterial?.diffuse.contents = UIColor.yellow
        let node = SCNNode(geometry: box); node.simdTransform = transform; node.name = "camera_pose"
        return node
    }
    
    static func createSphere(at pos: SCNVector3, color: UIColor) -> SCNNode {
        let sphere = SCNSphere(radius: 0.012)
        sphere.firstMaterial?.diffuse.contents = color
        let node = SCNNode(geometry: sphere); node.position = pos; node.name = "measurement"
        return node
    }
    
    static func createLine(from: SCNVector3, to: SCNVector3, dist: Float) -> SCNNode {
        let line = SCNCylinder(radius: 0.003, height: CGFloat(dist))
        line.firstMaterial?.diffuse.contents = UIColor.white
        let node = SCNNode(geometry: line)
        node.position = SCNVector3((from.x+to.x)/2, (from.y+to.y)/2, (from.z+to.z)/2)
        node.look(at: to, up: SCNVector3(0,1,0), localFront: node.worldUp)
        node.name = "measurement"
        return node
    }
    
    static func createText(dist: Float, at pos: SCNVector3) -> SCNNode {
        let text = SCNText(string: String(format: "%.1fcm", dist * 100), extrusionDepth: 0)
        text.font = UIFont.systemFont(ofSize: 14); text.firstMaterial?.diffuse.contents = UIColor.white
        let node = SCNNode(geometry: text); node.scale = SCNVector3(0.004, 0.004, 0.004)
        let (min, max) = text.boundingBox
        node.pivot = SCNMatrix4MakeTranslation(min.x + (max.x-min.x)/2, min.y + (max.y-min.y)/2, 0)
        node.position = SCNVector3(pos.x, pos.y + 0.04, pos.z)
        node.constraints = [SCNBillboardConstraint()]; node.name = "measurement"
        return node
    }
}
