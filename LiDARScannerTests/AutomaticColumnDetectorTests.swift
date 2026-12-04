import Foundation
import Testing
import simd
@testable import LiDARScanner

struct AutomaticColumnDetectorTests {
    /// A room with one three-face projection into its left side. Long host
    /// walls are deliberately much longer than the candidate faces.
    private let attachedRoom: [SIMD2<Double>] = [
        SIMD2(0, 0), SIMD2(8, 0), SIMD2(8, 6), SIMD2(0, 6),
        SIMD2(0, 3.8), SIMD2(0.4, 3.8), SIMD2(0.4, 3.2), SIMD2(0, 3.2)
    ]
    private let plainRoom: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(8, 0), SIMD2(8, 6), SIMD2(0, 6)]

    private func surface(start: SIMD2<Double>, end: SIMD2<Double>, index: Int,
                         kind: FloorPlanDocument.Kind = .wall, height: Double = 3.03,
                         baseY: Double = 0, id: UUID = UUID(), parent: UUID? = nil) throws -> FloorPlanDocument.Element {
        let delta = end - start, length = simd_length(delta), direction = delta / length
        var transform = matrix_identity_float4x4
        transform.columns.0 = SIMD4(Float(direction.x), 0, Float(direction.y), 0)
        transform.columns.2 = SIMD4(Float(-direction.y), 0, Float(direction.x), 0)
        transform.columns.3 = SIMD4(Float((start.x + end.x) / 2), Float(baseY + height / 2),
                                   Float((start.y + end.y) / 2), 1)
        return try #require(FloorPlanDocument.Element(id: id, kind: kind, index: index, length: Float(length),
                                                      height: Float(height), transform: transform, parentIdentifier: parent))
    }

    private func document(_ outline: [SIMD2<Double>], height: Double = 3.03) throws -> FloorPlanDocument {
        let walls = try outline.indices.map { index in
            try surface(start: outline[index], end: outline[(index + 1) % outline.count], index: index + 1, height: height)
        }
        return FloorPlanDocument(elements: walls)
    }

    private func detect(_ document: FloorPlanDocument, payload: ColumnScanPayload = ColumnScanPayload(sectionY: 1)) -> ColumnScanPayload {
        AutomaticColumnDetector.detect(document: document, payload: payload)
    }

    private func roomPlanCandidates(_ payload: ColumnScanPayload) -> [RoomColumn] {
        payload.columns.filter { $0.source == .roomPlan }
    }

    private func perimeter(_ column: RoomColumn, sides: [Int] = [0, 1, 2, 3]) -> [ColumnPlanPoint] {
        let corners = column.corners
        return sides.flatMap { edge in
            (0...40).map { step in
                let a = corners[edge], b = corners[(edge + 1) % 4], t = Double(step) / 40
                return ColumnPlanPoint(x: a.x + (b.x - a.x) * t, z: a.z + (b.z - a.z) * t)
            }
        }
    }

    @Test func syntheticRoomProducesTwoCornerAndOneWallAttachedCandidatesWithoutHiddenFaces() throws {
        let document = AutomaticColumnPreview.document
        let result = detect(document)
        let candidates = roomPlanCandidates(result)
        #expect(candidates.count == 3)
        #expect(candidates.filter { $0.detection?.kind == .corner }.count == 2)
        #expect(candidates.filter { $0.detection?.kind == .wallAttached }.count == 1)
        #expect(result.automaticDetectionVersion == AutomaticColumnDetector.currentVersion)
        #expect(result.automaticDetectionMessage?.isEmpty == false)
        let wallIDs = Set(document.elements.map(\.id))
        for candidate in candidates {
            let detection = try #require(candidate.detection)
            #expect(candidate.isValid && candidate.isPartial && !candidate.isConfirmed)
            #expect(candidate.height == nil)
            #expect(detection.visibleOutline.first != detection.visibleOutline.last)
            #expect(detection.visibleOutline.count == (detection.kind == .corner ? 3 : 4))
            #expect(!detection.supportingWallIDs.isEmpty)
            #expect(Set(detection.supportingWallIDs).isSubset(of: wallIDs))
            #expect(candidate.centerTitle == "外露框參考中心")
        }
        let attached = try #require(candidates.first { $0.detection?.kind == .wallAttached })
        let attachedSizes = [attached.width, attached.depth].sorted()
        #expect(abs(attachedSizes[0] - 0.45) < 0.025)
        #expect(abs(attachedSizes[1] - 0.60) < 0.025)
        let cornerAreas = candidates.filter { $0.detection?.kind == .corner }.map { $0.width * $0.depth }.sorted()
        #expect(abs(cornerAreas[0] - 0.60 * 0.15) < 0.02)
        #expect(abs(cornerAreas[1] - 0.69 * 0.45) < 0.02)
    }

    @Test func wallOrderEndpointDirectionAndPolygonWindingDoNotChangeAttachedRecognition() throws {
        let original = try document(attachedRoom)
        let reversedEndpoints = try original.elements.enumerated().map { index, wall in
            var transform = wall.transform
            transform.columns.0 = -transform.columns.0
            transform.columns.2 = -transform.columns.2
            return try #require(FloorPlanDocument.Element(id: wall.id, kind: .wall, index: index + 1,
                                                          length: wall.length, height: wall.height, transform: transform))
        }
        let shuffled = original.elements.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
            + original.elements.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        let variants = [original, FloorPlanDocument(elements: Array(original.elements.reversed())),
                        FloorPlanDocument(elements: reversedEndpoints), FloorPlanDocument(elements: shuffled),
                        try document(Array(attachedRoom.reversed()))]
        for variant in variants {
            let candidates = roomPlanCandidates(detect(variant))
            #expect(candidates.count == 1)
            let column = try #require(candidates.first)
            #expect(column.detection?.kind == .wallAttached)
            #expect(simd_distance(column.center.vector, SIMD2(0.2, 3.5)) < 0.025)
            let sizes = [column.width, column.depth].sorted()
            #expect(abs(sizes[0] - 0.4) < 0.025 && abs(sizes[1] - 0.6) < 0.025)
        }
    }

    @Test func rotationAndTranslationPreserveObservedGeometryAndType() throws {
        let angle = 37.0 * Double.pi / 180, offset = SIMD2<Double>(12.7, -8.4)
        func moved(_ p: SIMD2<Double>) -> SIMD2<Double> {
            SIMD2(cos(angle) * p.x - sin(angle) * p.y, sin(angle) * p.x + cos(angle) * p.y) + offset
        }
        let transformed = try document(attachedRoom.map(moved))
        let candidates = roomPlanCandidates(detect(transformed))
        #expect(candidates.count == 1)
        let column = try #require(candidates.first)
        #expect(column.detection?.kind == .wallAttached)
        #expect(simd_distance(column.center.vector, moved(SIMD2(0.2, 3.5))) < 0.025)
        let outline = try #require(column.detection).visibleOutline
        let chainLength = zip(outline, outline.dropFirst()).reduce(0.0) { result, pair in
            result + simd_distance(pair.0.vector, pair.1.vector)
        }
        #expect(abs(chainLength - 1.4) < 0.025)
        #expect(abs(column.width * column.depth - 0.24) < 0.02)
    }

    @Test func outwardWallNicheAndOrdinaryRoomCornersAreNotColumns() throws {
        let niche = attachedRoom.map { point in point.x == 0.4 ? SIMD2(-0.4, point.y) : point }
        let lShapedRoom: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(8, 0), SIMD2(8, 3),
                                           SIMD2(4, 3), SIMD2(4, 6), SIMD2(0, 6)]
        #expect(roomPlanCandidates(detect(try document(attachedRoom))).count == 1)
        for outline in [niche, plainRoom, lShapedRoom] {
            #expect(roomPlanCandidates(detect(try document(outline))).isEmpty)
        }
    }

    @Test func doorElsewhereOnSupportingWallDoesNotDiscardNearbyColumn() throws {
        let room = try document(attachedRoom)
        let host = room.elements[3] // Left main wall, z = 6 to 3.8.
        let door = try surface(start: SIMD2(0, 4.5), end: SIMD2(0, 5.4), index: 1, kind: .door,
                               height: 2.1, parent: host.id)
        let candidates = roomPlanCandidates(detect(FloorPlanDocument(elements: room.elements + [door])))
        #expect(candidates.count == 1)
        #expect(candidates.first?.detection?.kind == .wallAttached)
    }

    @Test func openingAcrossObservedCandidateFacePreventsColumnRecognition() throws {
        let room = try document(attachedRoom)
        let host = room.elements[5] // Candidate front face at x = 0.4.
        for kind in [FloorPlanDocument.Kind.door, .window, .opening] {
            let opening = try surface(start: SIMD2(0.4, 3.35), end: SIMD2(0.4, 3.65), index: 1,
                                      kind: kind, height: 2.1, parent: host.id)
            #expect(roomPlanCandidates(detect(FloorPlanDocument(elements: room.elements + [opening]))).isEmpty)
        }
    }

    @Test func lowProjectionsAndDisconnectedRoomBoundaryAreRejected() throws {
        let original = try document(attachedRoom)
        let lowFaces = try original.elements.enumerated().map { index, wall in
            guard (4...6).contains(index) else { return wall }
            return try surface(start: SIMD2(wall.start.x, wall.start.y), end: SIMD2(wall.end.x, wall.end.y),
                               index: index + 1, height: 0.8, id: wall.id)
        }
        #expect(roomPlanCandidates(detect(FloorPlanDocument(elements: lowFaces))).isEmpty)
        #expect(roomPlanCandidates(detect(try document(attachedRoom, height: 0.8))).isEmpty)
        let broken = FloorPlanDocument(elements: original.elements.enumerated().filter { $0.offset != 1 }.map(\.element))
        #expect(roomPlanCandidates(detect(broken)).isEmpty)
    }

    @Test func rerunsPreserveExistingColumnsAndDeletedCandidatesStaySuppressed() throws {
        let document = AutomaticColumnPreview.document
        let manual = RoomColumn(number: 99, center: ColumnPlanPoint(x: 5, z: 5), width: 0.4, depth: 0.5,
                                sectionY: 1, source: .manual, isConfirmed: true)
        let initial = ColumnScanPayload(sectionY: 1, columns: [manual])
        let first = detect(document, payload: initial)
        #expect(roomPlanCandidates(first).count == 3)
        #expect(first.columns.first(where: { $0.id == manual.id }) == manual)
        var staleVersion = first
        staleVersion.automaticDetectionVersion = nil
        let second = detect(document, payload: staleVersion)
        #expect(second.columns.count == first.columns.count)
        #expect(Set(second.columns.map(\.id)) == Set(first.columns.map(\.id)))
        #expect(Set(second.columns.map(\.number)).count == second.columns.count)
        let removed = try #require(roomPlanCandidates(second).first)
        let removedKey = try #require(removed.detection?.key)
        var deleted = second
        deleted.columns.removeAll { $0.id == removed.id }
        deleted.suppressedDetectionKeys = [removedKey]
        deleted.automaticDetectionVersion = nil
        let reloaded = detect(document, payload: deleted)
        #expect(reloaded.columns.count == second.columns.count - 1)
        #expect(!reloaded.columns.contains { $0.detection?.key == removedKey })
        #expect(reloaded.suppressedDetectionKeys?.contains(removedKey) == true)
        #expect(reloaded.columns.first(where: { $0.id == manual.id }) == manual)
    }

    @Test func completeIsolatedMeshSectionIsDetectedWithoutClosingPartialSections() throws {
        let room = try document(plainRoom)
        let source = RoomColumn(number: 1, center: ColumnPlanPoint(x: 4, z: 3), width: 0.55, depth: 0.65,
                                yaw: 0.22, sectionY: 1)
        let full = detect(room, payload: ColumnScanPayload(sectionY: 1, sectionPoints: perimeter(source)))
        let fitted = full.columns.filter { $0.source == .mesh && $0.detection?.kind == .isolated }
        #expect(fitted.count == 1)
        let column = try #require(fitted.first)
        #expect(!column.isPartial && !column.isConfirmed && column.height == nil)
        #expect(simd_distance(column.center.vector, source.center.vector) < 0.025)
        #expect(abs(column.width * column.depth - source.width * source.depth) < 0.025)
        let partial = detect(room, payload: ColumnScanPayload(sectionY: 1, sectionPoints: perimeter(source, sides: [0, 1])))
        let partialIsolated = partial.columns.filter { $0.detection?.kind == .isolated }
        #expect(partialIsolated.isEmpty)
    }

    @Test func matchingUpperAndLowerMeshSectionsSupportAnUnconfirmedIsolatedColumn() throws {
        let room = try document(plainRoom)
        let source = RoomColumn(number: 1, center: ColumnPlanPoint(x: 4, z: 3), width: 0.55, depth: 0.65,
                                yaw: 0.22, sectionY: 1)
        var payload = ColumnScanPayload(sectionY: 1, sectionPoints: perimeter(source))
        payload.upperSectionY = 2.7
        payload.upperSectionPoints = perimeter(source)
        let candidates = detect(room, payload: payload).columns.filter { $0.detection?.kind == .isolated }
        #expect(candidates.count == 1)
        let candidate = try #require(candidates.first)
        #expect(candidate.detection?.hasUpperSectionSupport == true)
        #expect(!candidate.isConfirmed && candidate.height == nil)
        #expect(simd_distance(candidate.center.vector, source.center.vector) < 0.025)
    }

    @Test func measuredEmptyOrIncompatibleUpperSectionPreventsLowFurnitureBeingClassifiedAsColumn() throws {
        let room = try document(plainRoom)
        let lower = RoomColumn(number: 1, center: ColumnPlanPoint(x: 4, z: 3), width: 0.55, depth: 0.65,
                               yaw: 0.22, sectionY: 1)
        let unrelatedUpper = RoomColumn(number: 2, center: ColumnPlanPoint(x: 5.5, z: 3), width: 0.55, depth: 0.65,
                                        yaw: 0.22, sectionY: 2.7)
        let widerUpper = RoomColumn(number: 3, center: lower.center, width: 1.2, depth: 1.1, yaw: 0.22, sectionY: 2.7)
        let upperInputs = [[], perimeter(unrelatedUpper), perimeter(widerUpper), perimeter(lower, sides: [0, 1])]
        for upperPoints in upperInputs {
            var payload = ColumnScanPayload(sectionY: 1, sectionPoints: perimeter(lower))
            payload.upperSectionY = 2.7
            payload.upperSectionPoints = upperPoints
            let result = detect(room, payload: payload)
            let isolatedCandidates = result.columns.filter { $0.detection?.kind == .isolated }
            #expect(isolatedCandidates.isEmpty)
        }
    }
}
