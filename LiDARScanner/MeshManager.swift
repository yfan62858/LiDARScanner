import ARKit
import SceneKit
import Metal
import UIKit

class MeshManager {
    
    // MARK: - 1. 掃描時用：紅色網格預覽
    static func createGeometry(from geometry: ARMeshGeometry) -> SCNGeometry {
        let vertices = geometry.vertices
        let faces = geometry.faces
        
        // 🔥 關鍵修復：拿掉 bytesNoCopy，改成強拷貝，把資料真正複製到 SceneKit 裡！
        let vertexData = Data(bytes: vertices.buffer.contents(), count: vertices.buffer.length)
        let vertexSource = SCNGeometrySource(data: vertexData, semantic: .vertex, vectorCount: vertices.count, usesFloatComponents: true, componentsPerVector: vertices.componentsPerVector, bytesPerComponent: 4, dataOffset: vertices.offset, dataStride: vertices.stride)
        
        // 🔥 這裡也要改！
        let fData = Data(bytes: faces.buffer.contents(), count: faces.buffer.length)
        let element = SCNGeometryElement(data: fData, primitiveType: .triangles, primitiveCount: faces.count, bytesPerIndex: faces.bytesPerIndex)
        
        let meshGeometry = SCNGeometry(sources: [vertexSource], elements: [element])
        
        let material = SCNMaterial()
        material.fillMode = .lines
        material.isDoubleSided = true
        material.lightingModel = .constant
        material.diffuse.contents = UIColor.systemRed
        material.emission.contents = UIColor.systemRed
        
        let shader = """
        #pragma transparent
        _surface.diffuse = vec4(1.0, 0.0, 0.0, 0.85);
        """
        material.shaderModifiers = [.surface: shader]
        meshGeometry.materials = [material]
        
        return meshGeometry
    }
    
    // MARK: - 2. 建模結果用：貼上真實 RGB 顏色的彩色網格
    static func createColorizedGeometry(from anchor: ARMeshAnchor, frame: ARFrame) -> SCNGeometry {
        let geometry = anchor.geometry
        let vertices = geometry.vertices
        let faces = geometry.faces
        
        let anchorTransform = anchor.transform
        let camTrans = frame.camera.transform
        let intrinsics = frame.camera.intrinsics
        
        let colorImage = frame.capturedImage
        let colorW = CVPixelBufferGetWidth(colorImage)
        let colorH = CVPixelBufferGetHeight(colorImage)
        
        // 鎖定影像記憶體
        CVPixelBufferLockBaseAddress(colorImage, .readOnly)
        // 🔥 使用 defer，確保不管中間發生什麼事，結束時一定只會解鎖一次
        defer { CVPixelBufferUnlockBaseAddress(colorImage, .readOnly) }
        
        let yBase = CVPixelBufferGetBaseAddressOfPlane(colorImage, 0)
        let uvBase = CVPixelBufferGetBaseAddressOfPlane(colorImage, 1)
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(colorImage, 0)
        let uvStride = CVPixelBufferGetBytesPerRowOfPlane(colorImage, 1)
        
        var colorArray = [Float]()
        colorArray.reserveCapacity(vertices.count * 3)
        
        let vertexPointer = vertices.buffer.contents().assumingMemoryBound(to: Float.self)
        let stride = vertices.stride / MemoryLayout<Float>.stride
        
        for i in 0..<vertices.count {
            let offset = i * stride
            let lx = vertexPointer[offset]
            let ly = vertexPointer[offset + 1]
            let lz = vertexPointer[offset + 2]
            
            let worldPos = anchorTransform * simd_float4(lx, ly, lz, 1.0)
            let camPos = simd_inverse(camTrans) * worldPos
            
            var r: Float = 0.5, g: Float = 0.5, b: Float = 0.5
            
            if camPos.z < 0 {
                let u = (camPos.x / -camPos.z) * intrinsics[0][0] + intrinsics[2][0]
                let v = (camPos.y / -camPos.z) * intrinsics[1][1] + intrinsics[2][1]
                let ix = Int(u); let iy = Int(v)
                
                if ix >= 0 && ix < colorW && iy >= 0 && iy < colorH {
                    let yV = Float(yBase!.load(fromByteOffset: iy*yStride+ix, as: UInt8.self))
                    let uvOff = (iy/2)*uvStride + (ix/2)*2
                    let cb = Float(uvBase!.load(fromByteOffset: uvOff, as: UInt8.self))
                    let cr = Float(uvBase!.load(fromByteOffset: uvOff+1, as: UInt8.self))
                    
                    r = max(0, min(255, yV + 1.402*(cr-128))) / 255.0
                    g = max(0, min(255, yV - 0.344*(cb-128) - 0.714*(cr-128))) / 255.0
                    b = max(0, min(255, yV + 1.772*(cb-128))) / 255.0
                }
            }
            colorArray.append(r); colorArray.append(g); colorArray.append(b)
        }
        
        let colorData = colorArray.withUnsafeBufferPointer { Data(buffer: $0) }
        
        // 🔥 關鍵修正：這裡也必須強拷貝，拿掉 bytesNoCopy！
        let vertexData = Data(bytes: vertices.buffer.contents(), count: vertices.buffer.length)
        let fData = Data(bytes: faces.buffer.contents(), count: faces.buffer.length)
        
        let vertexSource = SCNGeometrySource(data: vertexData, semantic: .vertex, vectorCount: vertices.count, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: vertices.offset, dataStride: vertices.stride)
        let colorSource = SCNGeometrySource(data: colorData, semantic: .color, vectorCount: vertices.count, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
        let element = SCNGeometryElement(data: fData, primitiveType: .triangles, primitiveCount: faces.count, bytesPerIndex: faces.bytesPerIndex)
        
        let meshGeometry = SCNGeometry(sources: [vertexSource, colorSource], elements: [element])
        
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.isDoubleSided = true
        meshGeometry.materials = [material]
        
        return meshGeometry
    }
}
