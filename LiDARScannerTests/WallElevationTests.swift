import Foundation
import Testing
import simd
@testable import LiDARScanner

struct WallElevationTests {
    private func element(_ kind: FloorPlanDocument.Kind = .wall, length: Float = 4, height: Float = 3,
                         transform: simd_float4x4 = matrix_identity_float4x4, parent: UUID? = nil,
                         polygon: [SIMD3<Float>] = []) throws -> FloorPlanDocument.Element {
        try #require(FloorPlanDocument.Element(id: UUID(), kind: kind, index: 1, length: length, height: height,
                                              transform: transform, parentIdentifier: parent, polygonCorners: polygon))
    }

    @Test func projectsDoorAndWindowHeightsInTheWallFrameAfterRotationAndTranslation() throws {
        for angle: Float in [0, .pi / 2, 0.72] {
            var transform = simd_float4x4(simd_quatf(angle: angle, axis: SIMD3<Float>(0, 1, 0)))
            transform.columns.3 = SIMD4<Float>(4, 8, -3, 1)
            let wall = try element(transform: transform)
            var relative = matrix_identity_float4x4
            relative.columns.3 = SIMD4<Float>(0.5, 0.25, 0, 1)
            let window = try element(.window, length: 1.2, height: 1, transform: transform * relative, parent: wall.id)
            relative.columns.3 = SIMD4<Float>(-1, -0.5, 0, 1)
            let door = try element(.door, length: 0.8, height: 2, transform: transform * relative, parent: wall.id)
            let document = WallElevationDocument(document: FloorPlanDocument(elements: [wall, door, window]))
            let elevation = try #require(document.walls.first)
            let projected = try #require(elevation.openings.first { $0.id == window.id })
            #expect(abs(elevation.width - 4) < 0.0001 && abs(elevation.height - 3) < 0.0001)
            #expect(abs(projected.bounds.minX - 1.9) < 0.0001)
            #expect(abs(projected.bottomHeight - 1.25) < 0.0001)
            #expect(abs(projected.topHeight - 2.25) < 0.0001)
            #expect(abs(try #require(elevation.openings.first { $0.id == door.id }).bottomHeight) < 0.0001)
            #expect(document.wall(containing: window.id)?.id == wall.id)
        }
    }

    @Test func parentRelationshipAndClosestWallAssignEachOpeningOnlyOnce() throws {
        let near = try element()
        var transform = matrix_identity_float4x4; transform.columns.3.z = 0.08
        let far = try element(transform: transform)
        for useParent in [true, false] {
            let window = try element(.window, length: 1, height: 1, parent: useParent ? far.id : nil)
            let document = WallElevationDocument(document: FloorPlanDocument(elements: [near, far, window]))
            #expect(document.walls.reduce(0) { $0 + $1.openings.count } == 1)
            #expect(document.wall(containing: window.id)?.id == (useParent ? far.id : near.id))
        }
    }

    @Test func preservesNonuniformWallContourAndUsesItsLowestPointAsZero() throws {
        let polygon: [SIMD3<Float>] = [SIMD3(-2, -1.5, 0), SIMD3(2, -1.5, 0), SIMD3(2, 0.5, 0),
                                      SIMD3(0, 0.5, 0), SIMD3(0, 1.5, 0), SIMD3(-2, 1.5, 0)]
        let wall = try element(polygon: polygon)
        let projected = try #require(WallElevationDocument(document: FloorPlanDocument(elements: [wall])).walls.first)
        #expect(projected.outline.count == 6)
        #expect(projected.outline[2].x == 4 && projected.outline[2].y == 2)
        #expect(projected.outline[4].x == 2 && projected.outline[4].y == 3)
        #expect(projected.outline.map(\.y).min() == 0)
    }

    @Test func doesNotAttachRemoteOrPerpendicularOpenings() throws {
        let wall = try element()
        var remote = matrix_identity_float4x4; remote.columns.3.z = 2
        let a = try element(.window, length: 1, height: 1, transform: remote)
        let rotated = simd_float4x4(simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 1, 0)))
        let b = try element(.opening, length: 1, height: 1, transform: rotated)
        let document = WallElevationDocument(document: FloorPlanDocument(elements: [wall, a, b]))
        #expect(document.unmatchedOpenings == 2)
        #expect(document.walls.first?.openings.isEmpty == true)
        #expect(WallElevationDocument(document: FloorPlanDocument(elements: [])).walls.isEmpty)
    }

    @Test func fourDirectionsFollowPlanAxesAndReverseTheBackHorizontalAxis() throws {
        let document = WallElevationDocument(document: .preview)
        #expect(document.elevations.map(\.direction.title) == ["前", "後", "左", "右"])
        #expect(document.elevations.map { $0.walls.map(\.element.label) } == [["牆 W1"], ["牆 W2"], ["牆 W3"], ["牆 W4"]])
        #expect(document.elevations.map { $0.openings.map(\.element.label) } == [["窗 F1"], ["門 D1"], [], ["開口 O1"]])
        let front = document.elevations[0], back = document.elevations[1]
        #expect(abs(try #require(front.openings.first).bounds.midX - 3) < 0.0001)
        #expect(abs(try #require(back.openings.first).bounds.midX - 3.5) < 0.0001)
        #expect(abs(try #require(front.openings.first).bottomHeight - 0.75) < 0.0001)
        #expect(abs(front.width - 5) < 0.0001 && abs(document.elevations[2].width - 4) < 0.0001)
    }

    @Test func combinesAnyNumberOfWallFragmentsIntoFourViewsAndKeepsTheirOffsets() throws {
        let preview = FloorPlanDocument.preview
        var elements = preview.elements.filter { $0.label != "牆 W1" && $0.kind != .window }
        for x: Float in [-2, -1, 0, 1, 2] {
            var transform = matrix_identity_float4x4
            transform.columns.3 = SIMD4(x, 1.35, -2, 1)
            let wall = try element(length: 1, height: 2.7, transform: transform)
            let window = try element(.window, length: 0.6, height: 1.2, transform: transform, parent: wall.id)
            elements += [wall, window]
        }
        let document = WallElevationDocument(document: FloorPlanDocument(elements: elements.reversed()))
        #expect(document.elevations.count == 4)
        #expect(document.elevations[0].walls.count == 5)
        #expect(document.elevations[0].openings.count == 5)
        #expect(document.unmatchedOpenings == 0)
        let centers = document.elevations[0].openings.map { $0.bounds.midX }.sorted()
        for (actual, expected) in zip(centers, [0.5, 1.5, 2.5, 3.5, 4.5]) { #expect(abs(actual - expected) < 0.0001) }
    }

    @Test func obliqueWallsProjectIntoAdjacentDirectionsWithOneWorldHeightReference() throws {
        let source = FloorPlanDocument.preview
        var rotation = simd_float4x4(simd_quatf(angle: .pi / 4, axis: SIMD3<Float>(0, 1, 0)))
        rotation.columns.3 = SIMD4(7, 8, -3, 1)
        let moved = try source.elements.map { source in
            try #require(FloorPlanDocument.Element(id: source.id, kind: source.kind, index: 1,
                                                   length: source.length, height: source.height,
                                                   transform: rotation * source.transform))
        }
        let document = WallElevationDocument(document: FloorPlanDocument(elements: moved))
        #expect(document.elevations.count == 4)
        #expect(document.elevations.allSatisfy { $0.walls.count == 2 })
        #expect(document.elevations.allSatisfy { abs($0.height - 2.7) < 0.0001 })
        let windows = document.elevations.flatMap(\.openings).filter { $0.element.kind == .window }
        #expect(windows.count == 2)
        for window in windows {
            #expect(abs(window.bottomHeight - 0.75) < 0.0001)
            #expect(abs(window.bounds.width - 1.5 / sqrt(2)) < 0.0001)
        }
        // A raised wall retains its elevation above the same room baseline.
        var raisedTransform = matrix_identity_float4x4; raisedTransform.columns.3 = SIMD4(0, 2, -3, 1)
        let raisedWall = try element(length: 1, height: 2, transform: raisedTransform)
        let raisedWindow = try element(.window, length: 0.5, height: 0.5, transform: raisedTransform, parent: raisedWall.id)
        let mixed = WallElevationDocument(document: FloorPlanDocument(elements: source.elements + [raisedWall, raisedWindow]))
        let projected = try #require(mixed.elevations[0].openings.first { $0.id == raisedWindow.id })
        #expect(abs(projected.bottomHeight - 1.75) < 0.0001)
        #expect(abs(projected.topHeight - 2.25) < 0.0001)
        #expect(projected.details.contains("全室最低牆底"))
    }

    @Test func pickingUsesProjectedDoorAndWindowPositionsInEveryDirection() throws {
        let document = WallElevationDocument(document: .preview)
        let rect = CGRect(x: 0, y: 0, width: 800, height: 500)
        for elevation in document.elevations {
            let layout = WallElevationRenderer.layout(elevation: elevation, rect: rect)
            for opening in elevation.openings {
                let center = layout.project(CGPoint(x: opening.bounds.midX, y: opening.bounds.midY))
                #expect(WallElevationRenderer.opening(at: center, elevation: elevation, rect: rect)?.id == opening.id)
            }
            #expect(layout.project(CGPoint(x: 0, y: elevation.height)).y < layout.project(.zero).y)
        }
    }

    @Test func emptyRoomStillProvidesFourDirectionsAndNoSelectableGeometry() {
        let document = WallElevationDocument(document: FloorPlanDocument(elements: []))
        #expect(document.elevations.count == 4)
        for elevation in document.elevations {
            #expect(elevation.walls.isEmpty && elevation.openings.isEmpty)
            #expect(elevation.details.contains("此方向尚無"))
            #expect(WallElevationRenderer.opening(at: .zero, elevation: elevation,
                                                  rect: CGRect(x: 0, y: 0, width: 800, height: 500)) == nil)
        }
    }
}
