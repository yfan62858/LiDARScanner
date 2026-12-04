import Testing
import UIKit
import SceneKit
@testable import LiDARScanner

struct CADRenderingTests {
    @Test @MainActor func wallFacesRenderAsLightSurfacesInsteadOfBlackBlocks() throws {
        let folder = try RoomPlanExportManager.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try RoomPlanCADExporter.write(document: .preview, drawing: .model, folder: folder)
        let data = try Data(contentsOf: url)
        #expect(try #require(String(data: data, encoding: .utf8)).contains("420\n\(0xD6DBE6)\n"))
        let document = try SavedCADDocument(data: data), scene = SavedScanSceneBuilder.cad(document)
        let view = SCNView(frame: CGRect(x: 0, y: 0, width: 480, height: 480))
        SavedScanSceneBuilder.fitCamera(scene: scene, view: view, bounds: document.bounds)
        let renderer = SCNRenderer(device: nil, options: nil)
        renderer.scene = scene; renderer.pointOfView = view.pointOfView
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: 480, height: 480), antialiasingMode: .multisampling4X)
        let cgImage = try #require(image.cgImage)
        var pixels = [UInt8](repeating: 0, count: 480 * 480 * 4)
        try pixels.withUnsafeMutableBytes { bytes in
            let context = try #require(CGContext(data: bytes.baseAddress, width: 480, height: 480, bitsPerComponent: 8,
                                               bytesPerRow: 480 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 480, height: 480))
        }
        var light = 0, dark = 0
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let colors = [Int(pixels[offset]), Int(pixels[offset + 1]), Int(pixels[offset + 2])]
            let minimum = colors.min()!, maximum = colors.max()!
            if maximum - minimum < 30 {
                if minimum > 100 && maximum < 245 { light += 1 }
                if maximum < 80 { dark += 1 }
            }
        }
        print("CAD render pixels: light=\(light), dark=\(dark)")
        #expect(light > 2000)
        #expect(dark < light / 3)
        let preview = FileManager.default.temporaryDirectory.appendingPathComponent("roomplan-cad-lit-preview.png")
        try image.pngData()?.write(to: preview)
        print("Lit CAD render: \(preview.path)")
    }
}
