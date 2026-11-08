import ARKit
import SceneKit
import QuartzCore

class LiDARScanner {
    var globalPoints: [SCNVector3] = []
    var globalColors: [SCNVector3] = []
    var cameraPoses: [simd_float4x4] = []
    
    var allMeshAnchors: [UUID: ARMeshAnchor] = [:]
    
    private var lastCaptureTransform: simd_float4x4?
    private var lastCaptureTime: TimeInterval?
    private let distanceThreshold: Float = 0.12
    private let angleThreshold: Float = 8.0 * (.pi / 180.0)
    private let minimumCaptureInterval: TimeInterval = 0.35
    public var isProcessing = false
    
    func reset() {
        globalPoints.removeAll()
        globalColors.removeAll()
        cameraPoses.removeAll()
        lastCaptureTransform = nil
        lastCaptureTime = nil
        isProcessing = false
    }
    
    func shouldAutoCapture(currentTransform: simd_float4x4) -> Bool {
        guard !isProcessing else { return false }
        let now = CACurrentMediaTime()
        if let lastCaptureTime, now - lastCaptureTime < minimumCaptureInterval {
            return false
        }

        if let last = lastCaptureTransform {
            let dx = currentTransform.columns.3.x - last.columns.3.x
            let dy = currentTransform.columns.3.y - last.columns.3.y
            let dz = currentTransform.columns.3.z - last.columns.3.z
            let dist = sqrt(dx*dx + dy*dy + dz*dz)
            
            let fA = simd_make_float3(-last.columns.2.x, -last.columns.2.y, -last.columns.2.z)
            let fB = simd_make_float3(-currentTransform.columns.2.x, -currentTransform.columns.2.y, -currentTransform.columns.2.z)
            let angle = acos(min(max(simd_dot(fA, fB), -1.0), 1.0))
            
            if dist < distanceThreshold && angle < angleThreshold { return false }
        }
        return true
    }
    
    func processFrame(frame: ARFrame, completion: @escaping ([SCNVector3], [SCNVector3]) -> Void) {
        guard let sceneDepth = frame.sceneDepth else { return }
        isProcessing = true
        lastCaptureTransform = frame.camera.transform
        lastCaptureTime = CACurrentMediaTime()
        cameraPoses.append(frame.camera.transform)
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let depthMap = sceneDepth.depthMap
            let colorImage = frame.capturedImage
            let depthW = CVPixelBufferGetWidth(depthMap)
            let depthH = CVPixelBufferGetHeight(depthMap)
            let colorW = CVPixelBufferGetWidth(colorImage)
            let colorH = CVPixelBufferGetHeight(colorImage)
            
            CVPixelBufferLockBaseAddress(depthMap, .readOnly)
            CVPixelBufferLockBaseAddress(colorImage, .readOnly)
            defer {
                CVPixelBufferUnlockBaseAddress(depthMap, .readOnly)
                CVPixelBufferUnlockBaseAddress(colorImage, .readOnly)
            }
            
            guard
                let depthBase = CVPixelBufferGetBaseAddress(depthMap),
                let yBase = CVPixelBufferGetBaseAddressOfPlane(colorImage, 0),
                let uvBase = CVPixelBufferGetBaseAddressOfPlane(colorImage, 1)
            else {
                DispatchQueue.main.async {
                    self.isProcessing = false
                    completion([], [])
                }
                return
            }

            let floatBuffer = depthBase.assumingMemoryBound(to: Float32.self)
            let depthStride = CVPixelBufferGetBytesPerRow(depthMap) / MemoryLayout<Float32>.stride
            let yStride = CVPixelBufferGetBytesPerRowOfPlane(colorImage, 0)
            let uvStride = CVPixelBufferGetBytesPerRowOfPlane(colorImage, 1)
            
            let intrinsics = frame.camera.intrinsics
            let scale = Float(colorW) / Float(depthW)
            let camTrans = frame.camera.transform
            
            var newPoints: [SCNVector3] = []
            var newColors: [SCNVector3] = []
            let step = 1
            newPoints.reserveCapacity((depthW / step) * (depthH / step))
            newColors.reserveCapacity((depthW / step) * (depthH / step))
            
            for y in stride(from: 0, to: depthH, by: step) {
                for x in stride(from: 0, to: depthW, by: step) {
                    let depth = floatBuffer[y * depthStride + x]
                    if depth > 0.1 && depth < 5.0 {
                        let cX = Float(x) * scale
                        let cY = Float(y) * scale
                        let xL = (cX - intrinsics[2][0]) * depth / intrinsics[0][0]
                        let yL = -(cY - intrinsics[2][1]) * depth / intrinsics[1][1]
                        let zL = -depth
                        let world = camTrans * SIMD4<Float>(xL, yL, zL, 1)
                        newPoints.append(SCNVector3(world.x, world.y, world.z))
                        
                        let ix = Int(cX); let iy = Int(cY)
                        var color = SCNVector3(0.5, 0.5, 0.5)
                        if ix >= 0 && ix < colorW && iy >= 0 && iy < colorH {
                            let yV = Float(yBase.load(fromByteOffset: iy*yStride+ix, as: UInt8.self))
                            let uvOff = (iy/2)*uvStride + (ix/2)*2
                            let cb = Float(uvBase.load(fromByteOffset: uvOff, as: UInt8.self))
                            let cr = Float(uvBase.load(fromByteOffset: uvOff+1, as: UInt8.self))
                            let r = yV + 1.402*(cr-128); let g = yV - 0.344*(cb-128) - 0.714*(cr-128); let b = yV + 1.772*(cb-128)
                            color = SCNVector3(max(0,min(255,r))/255.0, max(0,min(255,g))/255.0, max(0,min(255,b))/255.0)
                        }
                        newColors.append(color)
                    }
                }
            }
            // 在 LiDARScanner.swift 的 processFrame 結尾處修改：
            DispatchQueue.main.async {
                self.globalPoints.append(contentsOf: newPoints)
                self.globalColors.append(contentsOf: newColors)
                self.isProcessing = false
                completion(newPoints, newColors)
            }
        }
    }
}
