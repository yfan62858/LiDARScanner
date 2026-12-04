import Foundation
import simd

/// Recognizes geometric column candidates, including the visible portion of
/// wall-attached/ corner columns. It never asserts hidden dimensions or material.
enum AutomaticColumnDetector {
    static let currentVersion = 1
    private typealias P = SIMD2<Double>
    private static let jointTolerance = 0.08
    private static let mainLength = 1.2
    private static let cosine = cos(12.0 * .pi / 180)

    private struct Edge {
        var a: P, b: P
        var ids: [UUID]
        var bottom: Double, top: Double
        var length: Double { simd_distance(a, b) }
        var direction: P { (b - a) / max(length, 1e-10) }
        func reversed() -> Edge { Edge(a: b, b: a, ids: ids, bottom: bottom, top: top) }
    }
    private struct Node {
        var sum: P
        var count: Double
        var edges: [Int]
        var point: P { sum / count }
    }
    private struct Cell: Hashable { let x: Int; let z: Int }

    /// Called on the scan-processing queue. Existing edits, confirmations,
    /// numbers, and explicitly dismissed candidates survive repeated detection.
    static func detect(document: FloorPlanDocument, payload: ColumnScanPayload) -> ColumnScanPayload {
        var result = payload
        result.version = 2
        let raw = document.elements.filter { $0.kind == .wall }.compactMap(edge)
        let loops = closedLoops(raw).map(mergeCollinear)
        let outer = loops.max { abs(area($0.map(\.a))) < abs(area($1.map(\.a))) }
        let longHeights = raw.filter { $0.length >= mainLength }.map { $0.top - $0.bottom }.sorted()
        let referenceHeight = longHeights.isEmpty ? 2.5 : longHeights[longHeights.count / 2]
        let floor = document.suggestedColumnSectionY - 1
        var candidates: [RoomColumn] = []

        if let outer, abs(area(outer.map(\.a))) >= 2 {
            for index in outer.indices {
                for count in [2, 3] where outer.count >= count + 2 {
                    let chain = (0..<count).map { outer[(index + $0) % outer.count] }
                    let before = outer[(index + outer.count - 1) % outer.count]
                    let after = outer[(index + count) % outer.count]
                    if let column = attached(chain, before: before, after: after, floor: floor,
                                             referenceHeight: referenceHeight, openings: document.elements.filter { $0.kind != .wall },
                                             sectionY: payload.sectionY) {
                        candidates.append(column)
                    }
                }
            }
            // Some scans represent a free-standing column as a separate closed
            // four-wall component. Its four faces, not a room corner, are visible.
            for loop in loops where loop.count == 4 && abs(area(loop.map(\.a))) < 2.3
                && abs(area(loop.map(\.a))) < abs(area(outer.map(\.a))) * 0.5 {
                guard inside(loop[0].a, polygon: outer.map(\.a)),
                      tall(loop, floor: floor, referenceHeight: referenceHeight),
                      loop.indices.allSatisfy({ abs(simd_dot(loop[$0].direction, loop[($0 + 1) % 4].direction)) < 0.22 }),
                      let column = column(outline: loop.map(\.a) + [loop[0].a], axis: loop[0].direction,
                                          ids: loop.flatMap(\.ids), kind: .isolated, partial: false, sectionY: payload.sectionY)
                else { continue }
                candidates.append(column)
            }
        }

        candidates += meshColumns(payload: payload, walls: raw, outer: outer?.map(\.a))
        let suppressed = Set(payload.suppressedDetectionKeys ?? [])
        var nextNumber = (result.columns.map(\.number).max() ?? 0) + 1
        for var candidate in candidates.sorted(by: {
            abs($0.center.x - $1.center.x) > 0.001 ? $0.center.x < $1.center.x : $0.center.z < $1.center.z
        }) {
            guard let key = candidate.detection?.key, !suppressed.contains(key),
                  result.columns.count < ColumnScanPayload.maximumColumns,
                  !result.columns.contains(where: { existing in
                      existing.detection?.key == key || overlaps(existing, candidate)
                  }) else { continue }
            candidate.number = nextNumber; nextNumber += 1
            result.columns.append(candidate)
        }
        result.automaticDetectionVersion = currentVersion
        let automatic = result.columns.filter { $0.detection != nil }
        if automatic.isEmpty {
            result.automaticDetectionMessage = loops.isEmpty
                ? "未找到可辨識的柱。牆輪廓尚未閉合或連接不明；可補掃或手動新增。"
                : "自動辨識完成，未找到符合條件的柱；可補掃或手動新增。"
        } else {
            let counts: [(RoomColumn.Detection.Kind, String)] = [(.corner, "角柱"), (.wallAttached, "靠牆柱"), (.isolated, "獨立柱")]
            let description = counts.compactMap { kind, title -> String? in
                let count = automatic.filter { $0.detection?.kind == kind }.count
                return count > 0 ? "\(title) \(count)" : nil
            }.joined(separator: "、")
            result.automaticDetectionMessage = "自動辨識 \(automatic.count) 根柱（\(description)）。橘色待確認；虛線為外露範圍推定邊界。"
        }
        return result
    }

    private static func edge(_ element: FloorPlanDocument.Element) -> Edge? {
        let a = P(element.start.x, element.start.y), b = P(element.end.x, element.end.y)
        guard simd_distance(a, b) >= 0.08 else { return nil }
        let local = element.polygonCorners.count >= 3 ? element.polygonCorners : [
            SIMD3(-element.length / 2, -element.height / 2, 0), SIMD3(element.length / 2, -element.height / 2, 0),
            SIMD3(element.length / 2, element.height / 2, 0), SIMD3(-element.length / 2, element.height / 2, 0)
        ]
        let ys = local.map { Double((element.transform * SIMD4($0.x, $0.y, $0.z, 1)).y) }
        guard ys.allSatisfy(\.isFinite), let bottom = ys.min(), let top = ys.max() else { return nil }
        return Edge(a: a, b: b, ids: [element.id], bottom: bottom, top: top)
    }

    /// Ambiguous junctions, duplicate edges, open chains, and self intersections
    /// are excluded rather than guessing the room's interior from its centroid.
    private static func closedLoops(_ original: [Edge]) -> [[Edge]] {
        guard original.count <= 512 else { return [] }
        let edges = original.sorted {
            let p = minPoint($0.a, $0.b), q = minPoint($1.a, $1.b)
            return p.x == q.x ? (p.y == q.y ? $0.ids[0].uuidString < $1.ids[0].uuidString : p.y < q.y) : p.x < q.x
        }
        let ambiguous = ambiguousEdges(edges)
        var nodes: [Node] = [], endpoints: [(Int, Int)] = []
        for (index, edge) in edges.enumerated() {
            func node(_ p: P) -> Int {
                let nearby = nodes.indices.filter { !nodes[$0].edges.contains(index) && simd_distance(nodes[$0].point, p) <= jointTolerance }
                if nearby.count == 1, let found = nearby.first {
                    nodes[found].sum += p; nodes[found].count += 1; nodes[found].edges.append(index)
                    return found
                }
                nodes.append(Node(sum: p, count: 1, edges: [index]))
                return nodes.count - 1
            }
            let a = node(edge.a), b = node(edge.b)
            endpoints.append((a, b))
        }
        var visited = Set<Int>(), loops: [[Edge]] = []
        for start in nodes.indices where !visited.contains(start) {
            var component: [Int] = [], queue = [start], cursor = 0
            visited.insert(start)
            while cursor < queue.count {
                let current = queue[cursor]; cursor += 1; component.append(current)
                for edgeIndex in nodes[current].edges {
                    let pair = endpoints[edgeIndex], next = pair.0 == current ? pair.1 : pair.0
                    if visited.insert(next).inserted { queue.append(next) }
                }
            }
            guard component.count >= 4, component.allSatisfy({ nodes[$0].edges.count == 2 }) else { continue }
            var current = start, previousEdge = -1, loop: [Edge] = [], used = Set<Int>()
            repeat {
                guard let nextEdge = nodes[current].edges.first(where: { $0 != previousEdge }), used.insert(nextEdge).inserted else { break }
                let pair = endpoints[nextEdge], next = pair.0 == current ? pair.1 : pair.0
                var directed = edges[nextEdge]
                directed.a = nodes[current].point; directed.b = nodes[next].point
                loop.append(directed)
                previousEdge = nextEdge; current = next
            } while current != start && loop.count <= component.count
            guard current == start, loop.count == component.count,
                  loop.allSatisfy({ Set($0.ids).isDisjoint(with: ambiguous) }),
                  abs(area(loop.map(\.a))) > 0.01,
                  !selfIntersects(loop) else { continue }
            if area(loop.map(\.a)) < 0 { loop = loop.reversed().map { $0.reversed() } }
            loops.append(loop)
        }
        return loops
    }

    private static func mergeCollinear(_ input: [Edge]) -> [Edge] {
        var result = input, changed = true
        while changed && result.count > 3 {
            changed = false
            for i in result.indices {
                let j = (i + 1) % result.count, a = result[i], b = result[j]
                guard simd_dot(a.direction, b.direction) > cosine,
                      abs(a.bottom - b.bottom) < 0.15, abs(a.top - b.top) < 0.2 else { continue }
                let merged = Edge(a: a.a, b: b.b, ids: a.ids + b.ids,
                                  bottom: min(a.bottom, b.bottom), top: max(a.top, b.top))
                if j == 0 { result[0] = merged; result.removeLast() }
                else { result[i] = merged; result.remove(at: j) }
                changed = true; break
            }
        }
        return result
    }

    private static func attached(_ chain: [Edge], before: Edge, after: Edge, floor: Double,
                                 referenceHeight: Double, openings: [FloorPlanDocument.Element], sectionY: Double) -> RoomColumn? {
        guard before.length >= 0.6, after.length >= 0.6,
              chain.allSatisfy({ $0.length >= 0.08 && $0.length <= 1.5 }),
              tall(chain + [before, after], floor: floor, referenceHeight: referenceHeight),
              !hasOpening(chain, openings: openings),
              (0..<(chain.count - 1)).allSatisfy({ cross(chain[$0].direction, chain[$0 + 1].direction) < -cosine }) else { return nil }
        let points = chain.map(\.a) + [chain.last!.b]
        let kind: RoomColumn.Detection.Kind
        if chain.count == 3 {
            guard simd_dot(before.direction, after.direction) > cosine,
                  abs(cross(points.last! - points[0], before.direction)) <= jointTolerance,
                  simd_dot(chain[1].direction, before.direction) > cosine,
                  simd_dot(chain[0].direction, chain[2].direction) < -cosine,
                  points.allSatisfy({ cross(before.direction, $0 - before.b) >= -jointTolerance }),
                  area(points) < -0.008 else { return nil }
            kind = .wallAttached
        } else {
            guard abs(simd_dot(before.direction, after.direction)) < 0.22,
                  simd_dot(chain[0].direction, after.direction) > cosine,
                  simd_dot(chain[1].direction, before.direction) > cosine,
                  let originalCorner = intersection(before.a, before.direction, after.a, after.direction),
                  simd_dot(originalCorner - before.b, before.direction) > 0.06,
                  simd_dot(after.a - originalCorner, after.direction) > 0.06,
                  cross(before.direction, chain[0].b - before.b) > 0.04,
                  cross(after.direction, chain[0].b - after.a) > 0.04,
                  area(points + [originalCorner]) < -0.008 else { return nil }
            kind = .corner
        }
        return column(outline: points, axis: before.direction, ids: chain.flatMap(\.ids),
                      kind: kind, partial: true, sectionY: sectionY)
    }

    private static func column(outline: [P], axis: P, ids: [UUID], kind: RoomColumn.Detection.Kind,
                               partial: Bool, sectionY: Double) -> RoomColumn? {
        let normal = P(-axis.y, axis.x)
        let xs = outline.map { simd_dot($0, axis) }, zs = outline.map { simd_dot($0, normal) }
        let x0 = xs.min()!, x1 = xs.max()!, z0 = zs.min()!, z1 = zs.max()!
        let width = x1 - x0, depth = z1 - z0
        guard min(width, depth) >= 0.08, max(width, depth) <= 1.5,
              max(width, depth) / min(width, depth) <= 10 else { return nil }
        let wallIDs = Array(Set(ids)).sorted { $0.uuidString < $1.uuidString }.prefix(32)
        var result = RoomColumn(number: 1, center: ColumnPlanPoint(axis * ((x0 + x1) / 2) + normal * ((z0 + z1) / 2)),
                                width: width, depth: depth, yaw: atan2(axis.y, axis.x), sectionY: sectionY, source: .roomPlan)
        result.detection = RoomColumn.Detection(kind: kind, key: "walls:" + wallIDs.map(\.uuidString).joined(separator: ","),
                                               visibleOutline: outline.map(ColumnPlanPoint.init), supportingWallIDs: Array(wallIDs), isPartial: partial)
        return result.isValid ? result : nil
    }

    private static func tall(_ edges: [Edge], floor: Double, referenceHeight: Double) -> Bool {
        guard let low = edges.map(\.bottom).min(), let high = edges.map(\.top).max() else { return false }
        return edges.allSatisfy { $0.top - $0.bottom >= max(1.2, referenceHeight * 0.78)
            && abs($0.bottom - floor) <= 0.3 && abs($0.bottom - low) <= 0.2 && abs($0.top - high) <= 0.35 }
    }

    private static func hasOpening(_ edges: [Edge], openings: [FloorPlanDocument.Element]) -> Bool {
        edges.contains { edge in
            openings.contains { opening in
                let a = P(opening.start.x, opening.start.y), b = P(opening.end.x, opening.end.y)
                guard simd_distance(a, b) > 0.08, abs(simd_dot(simd_normalize(b - a), edge.direction)) > cosine,
                      abs(cross(edge.direction, (a + b) / 2 - edge.a)) < 0.12 else { return false }
                let lo = min(simd_dot(a - edge.a, edge.direction), simd_dot(b - edge.a, edge.direction))
                let hi = max(simd_dot(a - edge.a, edge.direction), simd_dot(b - edge.a, edge.direction))
                return min(edge.length, hi) - max(0, lo) > 0.08
            }
        }
    }

    private static func meshColumns(payload: ColumnScanPayload, walls: [Edge], outer: [P]?) -> [RoomColumn] {
        var grid: [Cell: [ColumnPlanPoint]] = [:]
        for point in payload.sectionPoints where point.isFinite && abs(point.x) < 1_000 && abs(point.z) < 1_000 {
            grid[Cell(x: Int(floor(point.x / 0.04)), z: Int(floor(point.z / 0.04))), default: []].append(point)
        }
        var components: [[ColumnPlanPoint]] = []
        let seeds = grid.keys.sorted { $0.x == $1.x ? $0.z < $1.z : $0.x < $1.x }
        for first in seeds where grid[first] != nil {
            var queue = [first], points = grid.removeValue(forKey: first) ?? [], cursor = 0
            while cursor < queue.count {
                let cell = queue[cursor]; cursor += 1
                for x in -1...1 { for z in -1...1 {
                    let next = Cell(x: cell.x + x, z: cell.z + z)
                    if let found = grid.removeValue(forKey: next) { queue.append(next); points += found }
                } }
            }
            if points.count >= 24 { components.append(points) }
        }
        var results: [RoomColumn] = []
        for points in components.sorted(by: { $0.count > $1.count }).prefix(64) {
            let xs = points.map(\.x), zs = points.map(\.z)
            let minX = xs.min()!, maxX = xs.max()!, minZ = zs.min()!, maxZ = zs.max()!
            guard min(maxX - minX, maxZ - minZ) >= 0.08, max(maxX - minX, maxZ - minZ) <= 2.2 else { continue }
            let seed = ColumnPlanPoint(x: (minX + maxX) / 2, z: (minZ + maxZ) / 2)
            if let outer, !inside(seed.vector, polygon: outer) { continue }
            guard !walls.contains(where: { wall in points.contains { distance($0.vector, wall.a, wall.b) < 0.05 } }),
                  var fitted = try? ColumnGeometry.fitRectangle(points: points, near: seed,
                    radius: min(2.3, hypot(maxX - minX, maxZ - minZ) * 0.6 + 0.1), sectionY: payload.sectionY, number: 1)
            else { continue }
            var upperSupported = false
            if let upper = payload.upperSectionPoints {
                guard let upperY = payload.upperSectionY,
                      upperY - payload.sectionY > 0.5,
                      let high = try? ColumnGeometry.fitRectangle(points: upper, near: fitted.center,
                        radius: max(fitted.width, fitted.depth) * 0.85 + 0.12, sectionY: upperY, number: 1),
                      ColumnGeometry.centerDistance(fitted, high) < 0.1,
                      zip([fitted.width, fitted.depth].sorted(), [high.width, high.depth].sorted())
                        .allSatisfy({ abs($0 - $1) <= max(0.06, $0 * 0.15) }),
                      sameFootprint(fitted, high) else { continue }
                upperSupported = true
            }
            fitted.detection = RoomColumn.Detection(kind: .isolated,
                key: String(format: "mesh:%.2f:%.2f", fitted.center.x, fitted.center.z),
                visibleOutline: fitted.corners + [fitted.corners[0]], supportingWallIDs: [],
                isPartial: false, hasUpperSectionSupport: upperSupported)
            results.append(fitted)
        }
        return results
    }

    private static func overlaps(_ a: RoomColumn, _ b: RoomColumn) -> Bool {
        simd_distance(a.center.vector, b.center.vector) < max(0.12, min(a.width, a.depth, b.width, b.depth) * 0.75)
    }
    private static func sameFootprint(_ a: RoomColumn, _ b: RoomColumn) -> Bool {
        let first = a.corners.map(\.vector), second = b.corners.map(\.vector)
        let tolerance = max(0.06, min(a.width, a.depth) * 0.15)
        return first.allSatisfy { p in second.map { simd_distance(p, $0) }.min()! <= tolerance }
            && second.allSatisfy { p in first.map { simd_distance(p, $0) }.min()! <= tolerance }
    }
    private static func minPoint(_ a: P, _ b: P) -> P { a.x == b.x ? (a.y < b.y ? a : b) : (a.x < b.x ? a : b) }
    private static func cross(_ a: P, _ b: P) -> Double { a.x * b.y - a.y * b.x }
    private static func area(_ polygon: [P]) -> Double {
        guard polygon.count >= 3 else { return 0 }
        return polygon.indices.reduce(0) { $0 + cross(polygon[$1], polygon[($1 + 1) % polygon.count]) } / 2
    }
    private static func intersection(_ a: P, _ u: P, _ b: P, _ v: P) -> P? {
        let denominator = cross(u, v)
        guard abs(denominator) > 1e-8 else { return nil }
        return a + u * (cross(b - a, v) / denominator)
    }
    private static func distance(_ p: P, _ a: P, _ b: P) -> Double {
        let ab = b - a, t = min(1, max(0, simd_dot(p - a, ab) / max(1e-12, simd_length_squared(ab))))
        return simd_distance(p, a + ab * t)
    }
    private static func inside(_ p: P, polygon: [P]) -> Bool {
        var result = false
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            if (a.y > p.y) != (b.y > p.y) && p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { result.toggle() }
        }
        return result
    }
    private static func selfIntersects(_ edges: [Edge]) -> Bool {
        for i in edges.indices { for j in edges.indices where j > i + 1 && !(i == 0 && j == edges.count - 1) {
            let a = edges[i], b = edges[j], u = a.b - a.a, v = b.b - b.a, denominator = cross(u, v)
            if abs(denominator) < 1e-10 {
                if min(distance(a.a, b.a, b.b), distance(a.b, b.a, b.b), distance(b.a, a.a, a.b), distance(b.b, a.a, a.b)) < 1e-6 { return true }
            } else {
                let t = cross(b.a - a.a, v) / denominator, s = cross(b.a - a.a, u) / denominator
                if t >= 0 && t <= 1 && s >= 0 && s <= 1 { return true }
            }
        } }
        return false
    }
    /// Endpoint graphs alone miss a partition whose endpoint touches the middle
    /// of another face, or overlapping duplicate surfaces in different components.
    private static func ambiguousEdges(_ edges: [Edge]) -> Set<UUID> {
        var result = Set<UUID>()
        for i in edges.indices { for j in edges.indices where j > i {
            let a = edges[i], b = edges[j]
            guard min(a.top, b.top) - max(a.bottom, b.bottom) > 0.5 else { continue }
            let u = a.b - a.a, v = b.b - b.a, denominator = cross(u, v)
            var ambiguous = false
            if abs(cross(a.direction, b.direction)) < 0.04 {
                if abs(cross(a.direction, b.a - a.a)) < 0.025 && abs(cross(a.direction, b.b - a.a)) < 0.025 {
                    let lo = min(simd_dot(b.a - a.a, a.direction), simd_dot(b.b - a.a, a.direction))
                    let hi = max(simd_dot(b.a - a.a, a.direction), simd_dot(b.b - a.a, a.direction))
                    ambiguous = min(a.length, hi) - max(0, lo) > 0.08
                }
            } else if abs(denominator) > 1e-10 {
                let t = cross(b.a - a.a, v) / denominator, s = cross(b.a - a.a, u) / denominator
                if t >= 0 && t <= 1 && s >= 0 && s <= 1 {
                    let atEndA = min(t, 1 - t) * a.length <= jointTolerance
                    let atEndB = min(s, 1 - s) * b.length <= jointTolerance
                    ambiguous = !(atEndA && atEndB)
                }
            }
            if ambiguous { result.formUnion(a.ids); result.formUnion(b.ids) }
        } }
        return result
    }
}
