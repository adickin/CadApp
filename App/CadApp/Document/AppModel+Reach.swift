import Foundation
import simd
import CadKernel

/// ROADMAP.md Phase U10 (UI design doc SS4/SS12: "every tool reachable four
/// ways"): hotkeys and command search reach `ToolRegistry`'s tools; selection
/// filters and box select decide what a tap or a drag picks.
extension AppModel {
    // MARK: - Keys

    /// A letter key: its tool in the current context (`ToolHotkeys`), if that
    /// tool can run now; X opens command search.
    func hotkey(_ key: Character) {
        guard !commandSearchOpen else { return }
        if key == "x" {
            commandSearchOpen = true
            return
        }
        guard let tool = ToolHotkeys.tool(for: key, context: toolContext, map: hotkeyMap), canInvoke(tool) else { return }
        invoke(tool)
    }

    /// Esc: closes search, else drops an arc half-drawn, puts the pen down,
    /// backs out of the open panel (its ✕), and last clears the selection.
    /// It never closes a sketch (that's Finish / Cancel).
    func escapeKey() {
        if commandSearchOpen { commandSearchOpen = false; return }
        if activeSketchIsPresent {
            if pendingArc != nil { pendingArc = nil; return }
            if toolMode != .none { toolMode = .none; return }
            selection.clear()
            return
        }
        // The panel's ✕ (U13): Esc backs out of whatever the panel is for.
        if activeTool != nil || selectedExtrudeID != nil || editingStepID != nil { cancelPanel(); return }
        selection.clear()
    }

    /// Return: the panel's ✓ (U13). In a sketch it does nothing -- Finish is
    /// on the top bar, and a stray Return shouldn't close a sketch.
    func returnKey() {
        guard !commandSearchOpen, !activeSketchIsPresent else { return }
        if activeTool != nil || selectedExtrudeID != nil || editingStepID != nil { confirmPanel() }
    }

    /// Delete: a typed length's last digit mid-stroke, else the selection.
    func deleteKey() {
        if typeDuringStroke("delete") { return }
        if activeSketchIsPresent {
            deleteSketchSelection()
        } else if !selection.wholeBodies.isEmpty {
            invoke(.delete)
        }
    }

    // MARK: - Selection filters

    /// What a tap that hit `item` picks under the filter: the item, its body,
    /// an edge found close by when edges are wanted and a face was hit, or
    /// nothing.
    func filtered(_ item: SelectionItem, nearbyEdge: SelectionItem?) -> SelectionItem? {
        if case .face = item, !selectionFilter.faces, selectionFilter.edges, let nearbyEdge { return nearbyEdge }
        return selectionFilter.admit(item)
    }

    func setFilter(faces: Bool? = nil, edges: Bool? = nil, bodies: Bool? = nil) {
        var f = selectionFilter
        if let faces { f.faces = faces }
        if let edges { f.edges = edges }
        if let bodies { f.bodies = bodies }
        // Something always has to be pickable.
        guard f.faces || f.edges || f.bodies else { return }
        selectionFilter = f
    }

    // MARK: - Box select (⚠ prototype)

    /// Everything a box can pick, with the world points that must all fall
    /// inside it: sketch lines, circles, arcs and placed points while a
    /// sketch is open; else bodies by their bounding-box corners -- or, with
    /// bodies filtered out, faces by their mesh (U12) and edges along their
    /// length.
    var boxSelectCandidates: [(item: SelectionItem, points: [SIMD3<Float>])] {
        if activeSketchIsPresent {
            guard let sketch = activeSketch, let solved = solvedSketch, let datum = sketchDatum else { return [] }
            func w(_ p: Point2) -> SIMD3<Float> { f(datum.worldPoint(from: p)) }
            var result: [(item: SelectionItem, points: [SIMD3<Float>])] = sketch.entities.compactMap { id, entity in
                guard let curve = SketchTrim.curve(id, in: sketch, solved: solved) else { return nil }
                let samples: [Point2]
                switch curve {
                case .segment(let a, let b): samples = [a, b]
                case .circle(let c, let r):
                    samples = (0..<12).map { Point2(x: c.x + r * cos(Double($0) * .pi / 6), y: c.y + r * sin(Double($0) * .pi / 6)) }
                case .arc(let c, let r, let s, let e):
                    let sweep = SketchGeometry.ccwSweep(from: s, to: e)
                    samples = (0...8).map { Point2(x: c.x + r * cos(s + sweep * Double($0) / 8), y: c.y + r * sin(s + sweep * Double($0) / 8)) }
                }
                return (.sketchEntity(id, entity.selectionShape), samples.map(w))
            }
            for id in sketch.standalonePoints {
                if let p = solved.points[id] { result.append((.sketchPoint(id), [w(p)])) }
            }
            return result
        }
        if selectionFilter.bodies {
            return doc.visibleBodies.compactMap { body in
                guard let b = evaluatedBounds[body.head] else { return nil }
                let corners = [b.min.x, b.max.x].flatMap { x in [b.min.y, b.max.y].flatMap { y in
                    [b.min.z, b.max.z].map { z in SIMD3<Float>(Float(x), Float(y), Float(z)) } } }
                return (.body(body.base), corners)
            }
        }
        // U12: with bodies filtered out, faces (by their mesh) and edges.
        var result: [(item: SelectionItem, points: [SIMD3<Float>])] = []
        if selectionFilter.faces, let mesh {
            var byFace: [UInt32: [SIMD3<Float>]] = [:]
            for v in 0..<mesh.vertexCount {
                byFace[mesh.faceIds[v], default: []].append(
                    SIMD3<Float>(mesh.vertices[v * 3], mesh.vertices[v * 3 + 1], mesh.vertices[v * 3 + 2]))
            }
            // Every vertex (HANDOFF 6.1.3): ~24 samples let a big face
            // partly outside the box count as inside. The box is convex, so
            // a face is inside exactly when all its vertices are.
            for (id, points) in byFace {
                guard let item = selectionItem(for: .face(Int(id))) else { continue }
                result.append((item, points))
            }
        }
        guard selectionFilter.edges, let edges else { return result }
        return result + edges.polylines.compactMap { polyline in
            guard polyline.pointCount > 0, bodyRanges.contains(where: { $0.edges.contains(polyline.edgeIndex) }),
                  let item = selectionItem(for: .edge(polyline.edgeIndex)) else { return nil }
            // Every point: striding dropped the last, so an arc whose end
            // poked out of the box still counted as inside (HANDOFF 6.1.3).
            let points = (0..<polyline.pointCount).map {
                SIMD3<Float>(polyline.points[$0 * 3], polyline.points[$0 * 3 + 1], polyline.points[$0 * 3 + 2])
            }
            return (item, points)
        }
    }

    /// What a box drag picked joins the selection (U12: it used to replace it;
    /// a tap on empty canvas still clears).
    func applyBoxSelection(_ items: [SelectionItem]) {
        if !activeSketchIsPresent, selectedExtrudeID != nil { selectExtrude(nil) }
        selection.set(selection.items + items.filter { !selection.items.contains($0) })
        if activeSketchIsPresent { updateSketchRenderGeometry() }
    }
}
