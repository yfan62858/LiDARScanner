import ARKit
import SceneKit
import Metal

class ColorizedMeshManager {
    
    // MARK: - 掃描時：產生網格幾何
    static func createBaseGeometry(from anchor: ARMeshAnchor) -> SCNGeometry {
        let geometry = anchor.geometry
        let vertices = geometry.vertices
        let faces = geometry.faces
        
        // 🔥 關鍵修復 1：拿掉 bytesNoCopy，改成 Data(bytes:count:) 強制拷貝記憶體！
        let vertexData = Data(bytes: vertices.buffer.contents(), count: vertices.buffer.length)
        let fData = Data(bytes: faces.buffer.contents(), count: faces.buffer.length)
        
        let vertexSource = SCNGeometrySource(data: vertexData, semantic: .vertex, vectorCount: vertices.count, usesFloatComponents: true, componentsPerVector: vertices.componentsPerVector, bytesPerComponent: 4, dataOffset: vertices.offset, dataStride: vertices.stride)
        let element = SCNGeometryElement(data: fData, primitiveType: .triangles, primitiveCount: faces.count, bytesPerIndex: faces.bytesPerIndex)
        
        let meshGeometry = SCNGeometry(sources: [vertexSource], elements: [element])
        return meshGeometry
    }
    
    // MARK: - 建模完成時：從 ARFrame 抓照片上色
    static func applyColorFromFrame(to geometry: SCNGeometry, using anchor: ARMeshAnchor, and frame: ARFrame) -> SCNGeometry? {
        guard let vertexSource = geometry.sources(for: .vertex).first else { return nil }
        
        let colorImage = frame.capturedImage
        let colorW = CVPixelBufferGetWidth(colorImage)
        let colorH = CVPixelBufferGetHeight(colorImage)
        
        CVPixelBufferLockBaseAddress(colorImage, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(colorImage, .readOnly) }
        
        guard let yBase = CVPixelBufferGetBaseAddressOfPlane(colorImage, 0),
              let uvBase = CVPixelBufferGetBaseAddressOfPlane(colorImage, 1) else { return nil }
              
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(colorImage, 0)
        let uvStride = CVPixelBufferGetBytesPerRowOfPlane(colorImage, 1)
        
        let vertexCount = vertexSource.vectorCount
        var colors = [SCNVector3]()
        colors.reserveCapacity(vertexCount)
        
        // 解析頂點資料
        vertexSource.data.withUnsafeBytes { ptr in
            guard let baseAddress = ptr.baseAddress else { return }
            let floatPtr = baseAddress.assumingMemoryBound(to: Float.self)
            let stride = vertexSource.dataStride / MemoryLayout<Float>.stride
            
            for i in 0..<vertexCount {
                let offset = i * stride
                let lx = floatPtr[offset]
                let ly = floatPtr[offset + 1]
                let lz = floatPtr[offset + 2]
                
                let worldPos = anchor.transform * simd_float4(lx, ly, lz, 1.0)
                let camPos = simd_inverse(frame.camera.transform) * worldPos
                
                var color = SCNVector3(0.5, 0.5, 0.5)
                
                if camPos.z < 0 {
                    let intrinsics = frame.camera.intrinsics
                    let u = (camPos.x / -camPos.z) * intrinsics[0][0] + intrinsics[2][0]
                    let v = (camPos.y / -camPos.z) * intrinsics[1][1] + intrinsics[2][1]
                    
                    let ix = Int(u); let iy = Int(v)
                    
                    if ix >= 0 && ix < colorW && iy >= 0 && iy < colorH {
                        let yV = Float(yBase.load(fromByteOffset: iy*yStride+ix, as: UInt8.self))
                        let uvOff = (iy/2)*uvStride + (ix/2)*2
                        let cb = Float(uvBase.load(fromByteOffset: uvOff, as: UInt8.self))
                        let cr = Float(uvBase.load(fromByteOffset: uvOff+1, as: UInt8.self))
                        
                        let r = max(0, min(255, yV + 1.402*(cr-128))) / 255.0
                        let g = max(0, min(255, yV - 0.344*(cb-128) - 0.714*(cr-128))) / 255.0
                        let b = max(0, min(255, yV + 1.772*(cb-128))) / 255.0
                        
                        color = SCNVector3(r, g, b)
                    }
                }
                colors.append(color)
            }
        }
        
        var colorData = Data()
        for c in colors {
            var r = Float(c.x); var g = Float(c.y); var b = Float(c.z)
            colorData.append(Data(bytes: &r, count: 4))
            colorData.append(Data(bytes: &g, count: 4))
            colorData.append(Data(bytes: &b, count: 4))
        }
        
        let colorSource = SCNGeometrySource(data: colorData, semantic: .color, vectorCount: vertexCount, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
        
        // 🔥 關鍵修復 2：這裡也要使用強拷貝，避免跟著 ARKit 一起死掉
        let anchorFaces = anchor.geometry.faces
        let fData = Data(bytes: anchorFaces.buffer.contents(), count: anchorFaces.buffer.length)
        let element = SCNGeometryElement(data: fData, primitiveType: .triangles, primitiveCount: anchorFaces.count, bytesPerIndex: anchorFaces.bytesPerIndex)
        
        let coloredGeometry = SCNGeometry(sources: [vertexSource, colorSource], elements: [element])
        
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.isDoubleSided = true
        coloredGeometry.materials = [material]
        
        return coloredGeometry
    }
}
