import Foundation
import simd
import CadKernel

/// An arc between strokes (ROADMAP.md Phase U9): the first stroke gave two
/// points -- start and end (three-point arc) or centre and start (centre
/// arc) -- and the next touch gives the third.
struct PendingArc {
    let first: Point2
    let second: Point2
    let firstSnap: SketchPointID?
    let secondSnap: SketchPointID?
}

/// An Offset just made, still adjustable: what it was offset from and what it
/// made, so a new distance replaces it.
struct OffsetSession {
    let source: [SketchGeometry.Piece]
    var created: [SketchEntityID]
}

/// ROADMAP.md Phase U9 (UI design doc SS5: "line, arc (several kinds),
/// circle, ... rectangle, polygon, ... point, offset and trim"; SS6 Sketch
/// group: "project"): the sketch tools beyond Line/Rect/Circle, construction
/// geometry, typing a length mid-stroke, and the Constraints panel.
extension AppModel {
    // MARK: - Arcs

    /// The preview while an arc waits for its third point.
    func pendingArcPreview(to current: Point2) -> [Point2] {
        guard let pending = pendingArc else { return [] }
        switch toolMode {
        case .arc:
            guard let a = SketchGeometry.arc(start: pending.first, through: current, end: pending.second) else {
                return [pending.first, pending.second]
            }
            return Self.arcPolyline(center: a.center, radius: a.radius, start: a.startAngle,
                                    end: a.startAngle + SketchGeometry.ccwSweep(from: a.startAngle, to: a.endAngle))
        case .arcCenter:
            guard let a = SketchGeometry.arc(center: pending.first, start: pending.second, towards: current) else {
                return [pending.first, pending.second]
            }
            return [pending.first] + Self.arcPolyline(center: pending.first, radius: a.radius, start: a.startAngle,
                                                      end: a.startAngle + SketchGeometry.ccwSweep(from: a.startAngle, to: a.endAngle))
        default:
            return []
        }
    }

    /// The arc from the pending two points and `third` (snapped onto `snap`).
    /// Returns whether one was added.
    @discardableResult
    func commitArc(into sketch: inout Sketch, third: Point2, snap: SketchPointID?) -> Bool {
        guard let pending = pendingArc else { return false }
        switch toolMode {
        case .arc:
            guard let a = SketchGeometry.arc(start: pending.first, through: third, end: pending.second) else { return false }
            let id = sketch.addEntity(.arc(center: sketch.addPoint(a.center), radius: a.radius,
                                           startAngle: a.startAngle, endAngle: a.endAngle))
            // Stored anticlockwise: a clockwise arc's start is its stored end.
            let (startRef, endRef): (SketchPointRef, SketchPointRef) = a.reversed ? (.arcEnd(id), .arcStart(id)) : (.arcStart(id), .arcEnd(id))
            if let s = pending.firstSnap { sketch.addConstraint(.coincident(startRef, .point(s))) }
            if let s = pending.secondSnap { sketch.addConstraint(.coincident(endRef, .point(s))) }
        case .arcCenter:
            guard let a = SketchGeometry.arc(center: pending.first, start: pending.second, towards: third) else { return false }
            let centre = pending.firstSnap ?? sketch.addPoint(pending.first)
            let id = sketch.addEntity(.arc(center: centre, radius: a.radius, startAngle: a.startAngle, endAngle: a.endAngle))
            if let s = pending.secondSnap { sketch.addConstraint(.coincident(.arcStart(id), .point(s))) }
            if let s = snap { sketch.addConstraint(.coincident(.arcEnd(id), .point(s))) }
        default:
            return false
        }
        return true
    }

    // MARK: - Polygon, point, trim

    func polygonPreview(center: Point2, corner: Point2) -> [Point2] {
        var preview = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let sides = SketchConstructionHelpers.polygon(in: &preview, center: center, corner: corner,
                                                     sides: polygonSides, circumscribed: polygonCircumscribed)
        let corners = sides.compactMap { id -> Point2? in
            guard case .line(let p1, _)? = preview.entities[id] else { return nil }
            return preview.points[p1]
        }
        return corners.isEmpty ? [] : corners + [corners[0]]
    }

    /// A point placed with the Point tool (onto an existing one, nothing).
    func placePoint(at point: Point2, snapped: SketchPointID?) {
        guard snapped == nil, var sketch = activeSketch else { return }
        let id = sketch.addPoint(point)
        activeSketch = sketch
        resolveActiveSketch()
        selection.set([.sketchPoint(id)])
    }

    /// A tap with Trim armed: cuts the piece of the line, circle or arc under it.
    func trim(at point: Point2) {
        guard var sketch = activeSketch, let solved = solvedSketch,
              let id = nearestSketchEntity(to: point), !sketch.textBoxLines.contains(id) else { return } // not a text's box
        guard SketchTrim.trim(id, at: point, in: &sketch, solved: solved) else { return }
        selection.clear()
        activeSketch = sketch
        if sketch.entities.isEmpty && sketch.points.isEmpty {
            updateSketchRenderGeometry()
        } else {
            resolveActiveSketch()
        }
    }

    /// A tap with Extend armed (ROADMAP.md U12): the line or arc under it
    /// grows from its nearer end to the next curve it meets.
    func extend(at point: Point2) {
        guard var sketch = activeSketch, let solved = solvedSketch,
              let id = nearestSketchEntity(to: point), !sketch.textBoxLines.contains(id) else { return } // not a text's box
        guard SketchTrim.extend(id, at: point, in: &sketch, solved: solved) else {
            sketchErrorMessage = "Nothing ahead to extend to -- or that end is joined to something else."
            return
        }
        sketchErrorMessage = nil
        selection.clear()
        applySketchEdit(sketch)
    }

    // MARK: - Offset

    /// The selection as one chain of pieces: a region's outline, a circle, or
    /// selected lines and arcs that join end to end.
    private var selectionChain: [SketchGeometry.Piece]? {
        guard let sketch = activeSketch, let solved = solvedSketch else { return nil }
        if selection.regions.count == 1, let region = resolvedRegionSegments.first {
            return region.map(Self.piece(from:))
        }
        var loose: [SketchGeometry.Piece] = selection.entities.compactMap { id in
            switch SketchTrim.curve(id, in: sketch, solved: solved) {
            case .segment(let a, let b)?: return .line(from: a, to: b)
            case .circle(let c, let r)?: return .circle(center: c, radius: r)
            case .arc(let c, let r, let s, let e)?:
                return .arc(center: c, radius: r, from: Point2(x: c.x + r * cos(s), y: c.y + r * sin(s)),
                            to: Point2(x: c.x + r * cos(e), y: c.y + r * sin(e)), ccw: true)
            case nil: return nil
            }
        }
        guard !loose.isEmpty else { return nil }
        if loose.count == 1 { return loose }
        guard !loose.contains(where: { if case .circle = $0 { return true } else { return false } }) else { return nil }
        // Chain end to end, turning pieces round as needed.
        var chain = [loose.removeFirst()]
        func reversed(_ p: SketchGeometry.Piece) -> SketchGeometry.Piece {
            switch p {
            case .line(let a, let b): return .line(from: b, to: a)
            case .arc(let c, let r, let a, let b, let ccw): return .arc(center: c, radius: r, from: b, to: a, ccw: !ccw)
            case .circle: return p
            }
        }
        while !loose.isEmpty {
            let end = chain.last!.end, start = chain.first!.start
            if let i = loose.firstIndex(where: { $0.start.distance(to: end) < 1e-6 }) {
                chain.append(loose.remove(at: i))
            } else if let i = loose.firstIndex(where: { $0.end.distance(to: end) < 1e-6 }) {
                chain.append(reversed(loose.remove(at: i)))
            } else if let i = loose.firstIndex(where: { $0.end.distance(to: start) < 1e-6 }) {
                chain.insert(loose.remove(at: i), at: 0)
            } else if let i = loose.firstIndex(where: { $0.start.distance(to: start) < 1e-6 }) {
                chain.insert(reversed(loose.remove(at: i)), at: 0)
            } else {
                return nil // not one connected chain
            }
        }
        return chain
    }

    static func piece(from segment: ProfileSegment) -> SketchGeometry.Piece {
        switch segment {
        case .line(let a, let b):
            return .line(from: a, to: b)
        case .arc(let c, let r, let s, let e, let reversed):
            let ps = Point2(x: c.x + r * cos(s), y: c.y + r * sin(s)), pe = Point2(x: c.x + r * cos(e), y: c.y + r * sin(e))
            return reversed ? .arc(center: c, radius: r, from: pe, to: ps, ccw: false) : .arc(center: c, radius: r, from: ps, to: pe, ccw: true)
        case .circle(let c, let r):
            return .circle(center: c, radius: r)
        }
    }

    /// Offsets the selection by `sketchOffsetDistance` (outward for a closed
    /// shape, left of the first line for an open chain) and selects the copy;
    /// while it stays selected, the panel's distance re-makes it.
    func offsetSelection() {
        if selection.regions.contains(where: { $0.text != nil }) {
            sketchErrorMessage = "Offset works on lines, arcs and shapes, not text."
            return
        }
        guard let chain = selectionChain else {
            sketchErrorMessage = "Offset needs a shape, a circle, or lines and arcs that join end to end."
            return
        }
        makeOffset(of: chain)
    }

    private func makeOffset(of chain: [SketchGeometry.Piece]) {
        guard var sketch = activeSketch else { return }
        do {
            let pieces = try SketchGeometry.offset(chain, by: sketchOffsetDistance)
            let created = SketchConstructionHelpers.add(pieces, to: &sketch)
            guard applySketchEdit(sketch) else { return }
            offsetSession = OffsetSession(source: chain, created: created)
            selection.set(created.compactMap { id in sketch.entities[id].map { .sketchEntity(id, $0.selectionShape) } })
        } catch {
            sketchErrorMessage = "That offset would turn the shape inside out -- try a smaller distance."
        }
    }

    /// Whether the last Offset is still what's selected (so its distance can change).
    var offsetIsAdjustable: Bool {
        guard let session = offsetSession else { return false }
        return Set(selection.entities) == Set(session.created)
    }

    /// A new distance for the Offset just made: it's re-made from its source.
    func setOffsetDistance(_ distance: Double) {
        guard distance.isFinite, distance != 0 else { return }
        sketchOffsetDistance = distance
        guard offsetIsAdjustable, let session = offsetSession, var sketch = activeSketch else { return }
        sketch.removeEntities(Set(session.created))
        activeSketch = sketch
        offsetSession = nil
        makeOffset(of: session.source)
    }

    // MARK: - Project

    /// Flattens body edges onto the sketch as fixed construction geometry: the
    /// body a face sketch sits on, or every visible body under a plane sketch.
    /// Since U12 the geometry stays linked to the body (`Sketch.projections`)
    /// and follows it when it changes -- except a body built from this very
    /// sketch, which would be a cycle and stays a snapshot.
    func projectEdges() {
        guard var sketch = activeSketch, let datum = activeSketchTrueDatum else { return }
        let heads: [NodeID]
        if case .face(let face) = sketch.plane, let body = doc.body(containing: face.node) {
            heads = [body.head]
        } else {
            heads = doc.visibleBodies.map(\.head)
        }
        var added = 0, snapshots = 0
        for head in heads where !sketch.projections.contains(where: { $0.source == head }) {
            guard let shape = evaluatedShapes[head],
                  let curves = try? SketchProjection.curves(of: shape, onto: datum), !curves.isEmpty else { continue }
            let ids = SketchProjection.add(curves, to: &sketch)
            added += ids.count
            if let editing = editingSketchID, doc.node(head, dependsOnSketch: editing) {
                snapshots += 1
            } else {
                sketch.projections.append(SketchProjectionLink(source: head, entities: ids))
            }
        }
        guard added > 0 else {
            sketchErrorMessage = heads.isEmpty ? "No edges to project." : "Those edges are already projected."
            return
        }
        applySketchEdit(sketch)
        if snapshots > 0 {
            sketchErrorMessage = "A body built from this sketch was projected as it is now -- it can't follow itself."
        }
    }

    // MARK: - Construction

    /// Turns the selected lines, circles and arcs into construction geometry,
    /// or back if they all are already.
    func toggleConstruction() {
        guard var sketch = activeSketch else { return }
        let ids = Set(selection.entities).subtracting(sketch.textBoxLines) // a text box stays construction
        guard !ids.isEmpty else { return }
        if ids.isSubset(of: sketch.construction) { sketch.construction.subtract(ids) } else { sketch.construction.formUnion(ids) }
        applySketchEdit(sketch)
    }

    // MARK: - Typing a length mid-stroke (⚠ prototype)

    /// A key typed while a line or circle is being drawn: digits build up its
    /// length (radius for a circle), which then holds whatever the finger does.
    /// Returns whether the key was taken.
    @discardableResult
    func typeDuringStroke(_ key: String) -> Bool {
        guard strokeInProgress, toolMode == .line || toolMode == .circle else { return false }
        var text = typedStrokeLength ?? ""
        switch key {
        case "delete": if !text.isEmpty { text.removeLast() }
        case ".": if !text.contains(".") { text += text.isEmpty ? "0." : "." }
        default:
            guard key.count == 1, key.first!.isNumber else { return false }
            text += key
        }
        typedStrokeLength = text.isEmpty ? nil : text
        refreshLivePreview()
        return true
    }

    /// The typed length, once it's a usable number.
    var typedLengthValue: Double? {
        // Typed in the app's unit (round 3), kept in millimetres.
        typedStrokeLength.flatMap(Double.init).flatMap { $0 > 0 ? LengthUnit.current.toMM($0) : nil }
    }

    // MARK: - Constraints panel

    struct ConstraintRow: Identifiable {
        let id: SketchConstraintID
        let symbol: String
        let title: String
        let suppressed: Bool
    }

    /// Every constraint in the open sketch, for the sidebar's Constraints page.
    var constraintRows: [ConstraintRow] {
        guard let sketch = activeSketch else { return [] }
        let boxOwn = sketch.textBoxConstraints // the text's, not the user's
        return sketch.constraints
            .filter { !boxOwn.contains($0.key) }
            .sorted { $0.key.uuid.isOrdered(before: $1.key.uuid) }
            .map { id, c in
                ConstraintRow(id: id, symbol: ConstraintGlyphs.symbol(for: c, in: sketch)?.rawValue ?? Self.dimensionSymbol(c),
                              title: Self.title(of: c), suppressed: sketch.suppressed.contains(id))
            }
    }

    private static func dimensionSymbol(_ c: SketchConstraint) -> String {
        switch c {
        case .angle: return "∠"
        case .radius: return "R"
        default: return "↔"
        }
    }

    static func title(of c: SketchConstraint) -> String {
        func mm(_ v: Double) -> String { LengthUnit.current.formatFixed(v) }
        switch c {
        case .coincident: return "Coincident"
        case .horizontal: return "Horizontal"
        case .vertical: return "Vertical"
        case .parallel: return "Parallel"
        case .perpendicular: return "Perpendicular"
        case .tangent: return "Tangent"
        case .equalLength: return "Equal length"
        case .equalRadius: return "Equal radius"
        case .distance(_, _, let v): return "Distance \(mm(v))"
        case .angle(_, _, let v): return "Angle \(String(format: "%.1f°", abs(v) * 180 / .pi))"
        case .radius(_, let v): return "Radius \(mm(v))"
        case .pointLineDistance(_, _, let v): return "Distance \(mm(v))"
        case .fixed: return "Fixed"
        case .pointOnEntity: return "On curve"
        case .symmetric: return "Centred"
        case .alignedVertically: return "Lined up vertically"
        case .alignedHorizontally: return "Lined up horizontally"
        case .collinear: return "Collinear"
        }
    }

    func toggleSuppressed(_ id: SketchConstraintID) {
        guard var sketch = activeSketch, sketch.constraints[id] != nil else { return }
        if sketch.suppressed.contains(id) { sketch.suppressed.remove(id) } else { sketch.suppressed.insert(id) }
        applySketchEdit(sketch)
    }

    func deleteConstraint(_ id: SketchConstraintID) {
        guard var sketch = activeSketch else { return }
        sketch.constraints[id] = nil
        sketch.suppressed.remove(id)
        selection.remove { $0 == .sketchConstraint(id) }
        applySketchEdit(sketch)
    }
}
