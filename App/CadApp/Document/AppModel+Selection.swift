import Foundation
import simd
import CadKernel

/// What to draw as selected, in the merged mesh's numbering: face-id ranges
/// (a whole body is its face range, a face a range of one) and edge-index
/// ranges. `Renderer.selectionHighlight` packs it for the shaders.
struct SelectionHighlight: Equatable {
    var faceRanges: [Range<Int>] = []
    var edgeRanges: [Range<Int>] = []
}

/// A tap on the canvas, as `MetalView` reports it: what the pick buffer had
/// under it, where it lands on the open sketch's plane (if one is open), and
/// what the input preset says the tap means.
struct CanvasTap {
    let pick: PickResult?
    let sketchPoint: Point2?
    let intent: InputIntent
    /// The world-space ray under the tap -- construction planes aren't in the
    /// pick buffer, so a tap that misses the model is tested against them.
    var ray: (origin: SIMD3<Float>, direction: SIMD3<Float>)? = nil
    /// The edge nearest the tap within a finger's width, if any -- what an
    /// edges-only selection filter (U10) picks when the tap hit a face.
    var nearbyEdge: PickResult? = nil
    /// An edge within a fingertip of the tap (8 pt; 4 for the Pencil): it
    /// wins over the face it borders (U13).
    var touchedEdge: PickResult? = nil
}

/// ROADMAP.md Phase U1: selection, tools and input intents.
extension AppModel {
    static var storedPresetSetting: InputPresetSetting {
        UserDefaults.standard.string(forKey: "inputPreset").flatMap(InputPresetSetting.init(rawValue:)) ?? .automatic
    }

    static var storedToolUsage: [ToolID: Int] {
        let raw = UserDefaults.standard.dictionary(forKey: "toolUsage") as? [String: Int] ?? [:]
        var usage: [ToolID: Int] = [:]
        for (key, count) in raw { if let id = ToolID(rawValue: key) { usage[id] = count } }
        return usage
    }

    /// The first Pencil touch flips the automatic preset to Touch + Pen --
    /// and from then on a finger orbits instead of drawing. U13: that used to
    /// happen silently; now it says so, once.
    func notePencilSeen() {
        guard !pencilSeen else { return }
        pencilSeen = true
        UserDefaults.standard.set(true, forKey: "pencilSeen")
        if inputPresetSetting == .automatic {
            notice = "Apple Pencil found: the Pencil draws now, and fingers move the view. Change it in Settings."
        }
    }

    // MARK: - Tools

    /// Tools the app has built (all of them since U5). The rail and the
    /// Smart menu only offer these.
    static let implementedTools: Set<ToolID> = Set(ToolID.allCases)

    var activeTool: ToolID? { interaction.activeTool }
    var moveToolActive: Bool { activeTool == .move }
    var measureToolActive: Bool { activeTool == .measure }
    /// Sketch tool with nothing chosen to draw on yet: the surface chooser.
    var isChoosingSurface: Bool { activeTool == .sketch }
    var toolContext: ToolContext { activeSketchIsPresent ? .sketch : .model }

    /// Whether `tool` can act on the current selection -- what ghosts a rail
    /// button. Modal model tools that start from nothing (Box, Measure,
    /// Sketch) are always available outside a sketch.
    func canInvoke(_ tool: ToolID) -> Bool {
        let spec = ToolRegistry.spec(tool)
        guard spec.context == toolContext else { return false }
        if spec.accepts(selection) { return true }
        if spec.accepts.contains(.nothing) { return spec.isModal || selection.isEmpty }
        // A modal tool can also be started first and fed a selection after.
        switch tool {
        case .move, .fillet: return !bodies.isEmpty
        default: return false
        }
    }

    /// Ranked tools for the current selection (U3's Smart menu reads this).
    var suggestedTools: (shown: [ToolSpec], more: [ToolSpec]) {
        ToolRegistry.smartMenu(for: selection, context: toolContext, usage: toolUsage)
    }

    /// Runs a tool: a modal one becomes the active tool (its panel shows,
    /// taps feed it); an immediate one acts on the selection now.
    func invoke(_ tool: ToolID) {
        recordUsage(of: tool)
        if ToolRegistry.spec(tool).context == .sketch {
            invokeSketchTool(tool)
            return
        }
        guard !activeSketchIsPresent else { return }
        if selectedExtrudeID != nil { selectExtrude(nil) }
        switch tool {
        case .group: groupSelectedBodies()
        case .combine:
            interaction.send(.invoke(.combine))
            if activeTool == .combine { startCombineSession() }
        case .selectBody:
            for item in selection.items where item.kind == .face || item.kind == .edge { selection.promote(item) }
        case .hide:
            for body in selectedWholeBodies { doc.setHidden(true, ofBody: body.base) }
            selection.clear()
            reevaluate()
        case .delete:
            for body in selectedWholeBodies { doc.deleteBody(head: body.head) }
            selection.clear()
            reevaluate()
        case .sketch:
            if activeTool == .sketch {
                cancelChoosingSurface()
            } else {
                startSketchFlow()
            }
        case .move:
            interaction.send(.invoke(.move))
            // Move acts on a body: a face or edge stands for the body it's on.
            if moveToolActive, selection.bodies.count == 1, selection.wholeBodies.isEmpty {
                selection.set([.body(selection.bodies[0])])
            }
        case .measure:
            interaction.send(.invoke(.measure))
            if measureToolActive { measureSelectionIfComplete() }
        case .mirror:
            interaction.send(.invoke(.mirror))
            refreshMirrorSession()
        case .shell:
            // Faces already picked hollow the body at once (U13: live).
            interaction.send(.invoke(.shell))
            refreshShellSession()
        case .hole:
            interaction.send(.invoke(.hole))
            startHoleSession()
        case .pattern:
            // Live from the start (U13): the copies show as soon as there's a body.
            interaction.send(.invoke(.pattern))
            if activeTool == .pattern, modifyBody != nil, !hasPatternSession { applyPattern() }
        default:
            interaction.send(.invoke(tool))
        }
    }

    /// Puts the active modal tool down, keeping what it did.
    func endTool() {
        if measureToolActive { measureMessage = nil }
        interaction.send(.endTool)
        endPushPullSessionIfNeeded()
    }

    // MARK: - The panel's ✓ and ✕ (ROADMAP.md U13)
    //
    // Every tool panel -- and an extrusion's editor, and a History step's
    // settings -- finishes the same two ways. Before U13 there were six:
    // Done, Cancel + Add Box, Add Plane, Apply (then live), a one-shot
    // Mirror/Replace, and Finish on the top bar.

    /// ✓: whatever the panel shows becomes part of the model, and it closes.
    func confirmPanel() {
        if let tool = activeTool {
            switch tool {
            case .box: addPrimitive(.box)
            case .cylinder: addPrimitive(.cylinder)
            case .plane: addConstructionPlane()
            case .fillet where !hasFilletSession: applyFilletOrChamfer()
            case .shell where !hasShellSession && !selection.faces.isEmpty: applyShell()
            case .pattern where !hasPatternSession: applyPattern()
            case .mirror where mirrorSessionNode == nil: refreshMirrorSession()
            case .replaceFace where replaceFacePlan != nil: applyReplaceFace()
            case .hole: break // the session's step is the hole
            case .split:
                // Refused (the plane misses the body): the tool stays open to pick another.
                guard applySplit() else { return }
            case .sketch: cancelChoosingSurface()
            default: break
            }
            if activeTool != nil { endTool() }
        } else if selectedExtrudeID != nil {
            selectExtrude(nil)
        } else if editingStepID != nil {
            closeStep()
        }
        panelStartDoc = nil
    }

    /// ✕: back to the model as it was when the panel opened, and it closes.
    /// One undo step (undo brings the tool's work back).
    func cancelPanel() {
        let start = panelStartDoc
        panelStartDoc = nil
        if activeTool == .sketch {
            cancelChoosingSurface()
            return
        }
        if activeTool != nil {
            endTool() // drops a Box/Cylinder preview by itself
        } else if selectedExtrudeID != nil {
            selectExtrude(nil)
        } else if editingStepID != nil {
            closeStep()
        }
        guard let start, start != doc else { return }
        doc = start
        selection.remove { item in item.body.map { base in !doc.bodies.contains { $0.base == base } } ?? false }
        reevaluate()
    }

    /// The panel's subject changed: remember the model as it is, for ✕.
    func notePanelOpened() {
        panelStartDoc = doc
    }

    private func recordUsage(of tool: ToolID) {
        toolUsage[tool, default: 0] += 1
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: toolUsage.map { ($0.key.rawValue, $0.value) }),
                                  forKey: "toolUsage")
    }

    private var selectedWholeBodies: [BodySummary] {
        selection.wholeBodies.compactMap { base in bodies.first { $0.base == base } }
    }

    // MARK: - Combine (U13: Union / Subtract / Intersect as one tool)

    /// The first selected body is the target; each further one is merged in
    /// (or cut away) in selection order -- applied at once with the current
    /// choice, and re-made in place when the choice changes.
    private func startCombineSession() {
        let chosen = selectedWholeBodies
        guard let target = chosen.first, chosen.count >= 2 else { return }
        var head = target.head
        combineSessionNodes = []
        for tool in chosen.dropFirst() {
            if let combined = doc.combine(combineOp, target: head, tool: tool.head) {
                head = combined
                combineSessionNodes.append(combined)
            }
        }
        selection.set([.body(target.base)])
        reevaluate()
    }

    func refreshCombineSession() {
        guard activeTool == .combine, !combineSessionNodes.isEmpty else { return }
        for node in combineSessionNodes {
            guard case .boolean(_, let target, let tool)? = doc.nodes[node]?.operation else { continue }
            doc.replaceOperation(of: node, with: .boolean(op: combineOp, target: target, tool: tool))
        }
        reevaluate()
    }

    // MARK: - Taps

    /// A tap on the canvas (or a tap passed through a handle, Phase 6l).
    func handleTap(_ tap: CanvasTap) {
        smartMenuAnchor = nil // a plain tap: the menu goes back to its edge
        lastFaceTapPoint = Self.facePoint(of: tap, item: tap.pick.flatMap(selectionItem(for:)))
        if activeSketchIsPresent {
            if tap.intent == .select, let point = tap.sketchPoint { sketchTapped(point) }
            return
        }
        // ROADMAP.md Phase 6l: tapping anywhere else puts the extrude arrow
        // away -- it used to stay up until "Done", sitting on the face you'd
        // want to tap next.
        if selectedExtrudeID != nil { selectExtrude(nil) }
        // U13: a tap on a face right beside an edge picks the edge -- and so
        // does one just off the model beside it: a box's back edges are its
        // outline, with nothing behind them, and a tap a hair outside one was
        // a tap on empty space, which cleared every edge picked so far
        // (Adam: "say I wanted to pick all top 4 edges -- I cannot").
        var tap = tap
        let offModel = tap.pick == nil
        if offModel || { if case .face? = tap.pick { return true } else { return false } }(),
           selectionFilter.edges, let edge = tap.touchedEdge, selectionItem(for: edge) != nil {
            tap = CanvasTap(pick: edge, sketchPoint: tap.sketchPoint, intent: tap.intent, ray: tap.ray,
                            nearbyEdge: tap.nearbyEdge, touchedEdge: nil)
        }
        // ROADMAP.md Phase U10: the selection filter has its say first; a hit
        // it turns away does nothing (it isn't a tap on empty canvas).
        if let pick = tap.pick, let raw = selectionItem(for: pick),
           filtered(raw, nearbyEdge: tap.nearbyEdge.flatMap(selectionItem(for:))) == nil {
            return
        }
        guard let pick = tap.pick, let raw = selectionItem(for: pick),
              let item = filtered(raw, nearbyEdge: tap.nearbyEdge.flatMap(selectionItem(for:))) else {
            if let ray = tap.ray, let plane = plane(hitBy: ray.origin, direction: ray.direction) {
                switch tap.intent {
                case .select:
                    if activeTool == .sketch {
                        // Choosing where to draw: tapping the plane is the choice (U13).
                        beginSketchOnPlane(plane)
                    } else if activeTool == .mirror || activeTool == .pattern {
                        selectFromTap(.plane(plane))
                    } else {
                        tapSelect(.plane(plane))
                    }
                case .lookAt:
                    lookAt(.datum(plane))
                default:
                    break
                }
                return
            }
            if tap.intent == .select { selection.clear() }
            // Double-tapping the ground grid looks straight down on it.
            if tap.intent == .lookAt, let ray = tap.ray, groundGridHit(ray) {
                camera.perform?(.standard(.top, bounds: sceneBounds))
            }
            return
        }
        switch tap.intent {
        case .lookAt:
            // ROADMAP.md U13: a finger double-tap only looks -- square on at a
            // flat face, or framing the body for anything else. Before, on a
            // flat face it also opened a sketch, and on a curved face or edge
            // it changed the selection instead of looking at all.
            if case .face(let base, let point, let normal?) = item, let body = bodies.first(where: { $0.base == base }) {
                lookAt(.face(FaceRef(node: body.head, point: point, normal: normal)))
            } else if let base = item.body, let body = bodies.first(where: { $0.base == base }), let b = bounds(of: body) {
                camera.perform?(.fit(b))
            }
        case .selectUpward:
            selection.promote(item)
        case .select:
            selectFromTap(item)
        default:
            break
        }
    }

    private func selectFromTap(_ item: SelectionItem) {
        switch activeTool {
        case .move? where pickingMovePivot:
            pickMovePivot(item)
        case .move?:
            // Move acts on whole bodies.
            if let body = item.body { selection.set([.body(body)]) }
        case .sketch?:
            // Choosing where to draw: a flat face is the choice -- drawing
            // starts on it (U13; it used to wait for a second tap on "Draw on
            // Selected Face"). A curved one stays selected so the panel can say why not.
            selection.set([item])
            if selectedFace != nil { beginSketchOnSelectedFace() }
        case .measure?:
            measureTap(item)
        case .mirror?:
            mirrorTap(item)
        case .split?:
            splitTap(item)
        case .hole?:
            holeTap(item)
        case .pattern?:
            patternTap(item)
        case .fillet?:
            // A fillet is one step on one body: an edge of another body
            // starts over there.
            if let body = item.body, selection.bodies.contains(where: { $0 != body }) {
                selection.set([item])
            } else {
                selection.tap(item)
            }
        case .shell?, .replaceFace?:
            // These collect several faces, so a tap always adds.
            selection.tap(item)
        default:
            tapSelect(item)
        }
    }

    /// A plain tap adds what it's on to the selection, or takes it out if
    /// it's in (Adam: "right now I can only select one edge at a time -- I'd
    /// like to select multiple edges and then fillet them"). A tap on empty
    /// space clears. U13 had a tap replace the selection, with Select
    /// Multiple to add; that was for a face starting Push/Pull by itself,
    /// which it no longer does -- and the sketch's taps always added.
    ///
    /// A double-tap delivers two single taps first (`MetalView`): the
    /// second, on what the first just added, leaves it in, so a double-tap
    /// to look at a face doesn't deselect it.
    func tapSelect(_ item: SelectionItem) {
        let now = Date()
        defer { lastTapAdded = (item, now) }
        if selection.items.contains(where: { $0.matches(item) }), let last = lastTapAdded,
           last.item.matches(item), now.timeIntervalSince(last.time) < Self.doubleTapInterval {
            return
        }
        selection.tap(item)
    }

    /// Longer than UIKit's double-tap window, shorter than a deliberate second tap.
    static let doubleTapInterval: TimeInterval = 0.4

    /// The selection item a pick names: a face by its centroid (and normal,
    /// when flat), an edge by its midpoint, both on the body that owns them.
    func selectionItem(for pick: PickResult) -> SelectionItem? {
        switch pick {
        case .face(let index):
            guard let range = bodyRanges.first(where: { $0.faces.contains(index) }),
                  let body = bodies.first(where: { $0.head == range.nodeID }) else { return nil }
            let local = index - range.faces.lowerBound
            // Named by a point *on* the face (its centre of mass can be in a
            // hole through it -- then a pocket's floor was the face nearer to
            // that point, and the floor got highlighted, pushed, sketched on).
            guard let point = try? range.shape.pointInFace(at: local) else { return nil }
            if let plane = try? range.shape.planarFace(at: local) {
                return .face(body: body.base, point: point, normal: plane.normal)
            }
            return .face(body: body.base, point: point, normal: nil)
        case .edge(let index):
            guard let range = bodyRanges.first(where: { $0.edges.contains(index) }),
                  let body = bodies.first(where: { $0.head == range.nodeID }) else { return nil }
            let local = index - range.edges.lowerBound
            // Its exact middle (HANDOFF 6.1.2) -- the polyline's moved with
            // the mesh, so a curved edge tapped at two zooms was two edges.
            guard let point = (try? range.shape.edgeMidpoint(at: local))
                    ?? edges?.polylines.first(where: { $0.edgeIndex == index }).map(Self.midpoint(of:)) else { return nil }
            return .edge(body: body.base, point: edgeName(point, on: body))
        }
    }

    /// The shape a body's edges are named on: what's drawn -- except while
    /// Fillet's step is the body's head. Then what's drawn is already rounded
    /// (HANDOFF 6.1.1): the edge picked first is gone from it, its remembered
    /// middle sits between the two tangent edges that replaced it, and tapping
    /// the highlighted one named a new edge -- "2 edges", both the same input
    /// edge, and no way to deselect. Named on the step's input, every tap on
    /// what came of an edge names that edge.
    func edgeNamingShape(for body: BodySummary) -> Shape? {
        guard activeTool == .fillet, let node = filletSessionNode, body.head == node,
              let input = filletSessionInput else { return nil }
        return evaluatedShapes[input]
    }

    /// `point` on `body`'s drawn shape, as the name of the edge it's on --
    /// the edge's exact middle on `edgeNamingShape` when that differs.
    func edgeName(_ point: Point3, on body: BodySummary) -> Point3 {
        guard let shape = edgeNamingShape(for: body), let index = try? shape.nearestEdge(to: point),
              let middle = try? shape.edgeMidpoint(at: index) else { return point }
        return middle
    }

    /// Turns the camera to face `plane` square on (a finger double-tap, U13).
    func lookAt(_ plane: SketchPlaneRef) {
        guard let datum = resolveSketchDatum(for: plane) else { return }
        let radius: Double
        if case .face(let face) = plane, let body = doc.body(containing: face.node), let b = bounds(of: body) {
            radius = ViewMath.boundingSphere(min: b.min, max: b.max).radius
        } else {
            radius = sceneBounds.map { ViewMath.boundingSphere(min: $0.min, max: $0.max).radius } ?? 50
        }
        camera.perform?(.lookAt(point: datum.origin, normal: datum.normal, radius: radius,
                                azimuthIfVertical: ViewMath.azimuth(puttingOnScreenRight: datum.xAxis)))
    }

    /// Whether a ray meets the ground grid where it's drawn: in front of the
    /// camera, and not at a grazing angle (the grid fades out there, U13).
    private func groundGridHit(_ ray: (origin: SIMD3<Float>, direction: SIMD3<Float>)) -> Bool {
        let d = simd_normalize(ray.direction)
        guard abs(d.z) > 0.1 else { return false }
        return -ray.origin.z / d.z > 0
    }

    /// Selects a body from a list (Features tab now, U2's Outliner later).
    func toggleBodySelection(_ body: BodySummary) {
        guard !activeSketchIsPresent else { return }
        selection.tap(.body(body.base))
    }

    func isSelected(_ body: BodySummary) -> Bool { selection.wholeBodies.contains(body.base) }

    // MARK: - Reading the selection

    /// The one body the selection is about (selected whole, or through its
    /// faces/edges); with nothing selected and a single body, that one.
    var activeBody: BodySummary? {
        let touched = selection.bodies
        if touched.count == 1 { return bodies.first { $0.base == touched[0] } }
        return touched.isEmpty && bodies.count == 1 ? bodies.first : nil
    }

    /// One line describing the selection, for the Info page.
    var selectionLabel: String? {
        guard !selection.isEmpty else { return nil }
        if selection.hasSketchItems { return sketchSelectionDescription }
        func name(_ base: NodeID) -> String { bodies.first { $0.base == base }?.name ?? "body" }
        if selection.count == 1 {
            switch selection.items[0] {
            case .body(let b): return name(b)
            case .face(let b, _, let n): return (n == nil ? "Curved face of " : "Face of ") + name(b)
            case .edge(let b, _): return "Edge of \(name(b))"
            case .plane: return "Plane"
            default: return nil
            }
        }
        let sig = selection.signature
        return [(sig[.body], "body", "bodies"), (sig[.face], "face", "faces"), (sig[.edge], "edge", "edges")]
            .filter { $0.0 > 0 }
            .map { $0.0 == 1 ? "1 \($0.1)" : "\($0.0) \($0.2)" }
            .joined(separator: ", ")
    }

    // MARK: - Keeping the selection current

    /// After an evaluation: drop items whose body is gone, and re-find each
    /// face and edge on its body as it is now -- an edit elsewhere can move it,
    /// and a stale centroid would seat the next sketch where the user never
    /// pointed (the job `refreshFaceSelection` did for the single face slot).
    func refreshModelSelection() {
        // Mid-drag (round 5: results now land during one) the drag is
        // re-applied to the document as it was when it started, so its face
        // must stay where it was then -- moved onto the pushed face, the
        // next step found nothing there and the arrow vanished.
        // `endDragHandle` catches up.
        guard selection.hasModelItems, dragSnapshot == nil else { return }
        var updated = selection
        for item in selection.items {
            guard let base = item.body else { continue }
            guard let body = bodies.first(where: { $0.base == base }), !body.isHidden else {
                updated.remove { $0.matches(item) }
                continue
            }
            // Not evaluated yet (a step just added, its result still on the
            // way): keep it as it is -- the result will refresh it.
            guard let shape = evaluatedShapes[body.head] else { continue }
            let refreshed: SelectionItem?
            switch item {
            case .face(_, let point, let normal?):
                refreshed = (try? shape.planarFace(nearestTo: point, facing: normal)).map { plane in
                    .face(body: base, point: (try? shape.pointInFace(at: plane.faceIndex)) ?? plane.origin, normal: plane.normal)
                }
            case .face(_, let point, nil):
                // Curved faces and edges too (HANDOFF 6.1.4): they kept
                // their old points through an edit or undo, the highlight went
                // to whatever was nearest, and a re-tap added a duplicate.
                refreshed = (try? shape.faceIndex(nearestTo: point, normal: nil)).flatMap { index in
                    (try? shape.pointInFace(at: index)).map { .face(body: base, point: $0, normal: nil) }
                }
            case .edge(_, let point):
                let naming = edgeNamingShape(for: body) ?? shape
                refreshed = (try? naming.nearestEdge(to: point)).flatMap { index in
                    (try? naming.edgeMidpoint(at: index)).map { .edge(body: base, point: $0) }
                }
            default:
                continue
            }
            guard let refreshed else {
                updated.remove { $0.matches(item) }
                continue
            }
            // Two picks that now name one face or edge (an edit merged them) stay one.
            if updated.items.contains(where: { $0 != item && $0.matches(refreshed) }) {
                updated.remove { $0 == item }
            } else if refreshed != item {
                updated.replace(item, with: refreshed)
            }
        }
        if updated != selection { selection = updated }
    }

    /// Resolves the selection to merged-mesh face and edge numbers.
    func refreshSelectionHighlight() {
        var highlight = SelectionHighlight()
        for item in selection.items {
            guard let base = item.body, let body = bodies.first(where: { $0.base == base }),
                  let range = bodyRanges.first(where: { $0.nodeID == body.head }) else { continue }
            switch item {
            case .body:
                highlight.faceRanges.append(range.faces)
                highlight.edgeRanges.append(range.edges)
            case .face(_, let point, let normal):
                if let local = Self.faceIndex(in: range.shape, point: point, normal: normal) {
                    let index = range.faces.lowerBound + local
                    highlight.faceRanges.append(index..<(index + 1))
                }
            case .edge(_, let point):
                if let local = try? range.shape.nearestEdge(to: point) {
                    let index = range.edges.lowerBound + local
                    highlight.edgeRanges.append(index..<(index + 1))
                }
            default:
                break
            }
        }
        if highlight != selectionHighlight { selectionHighlight = highlight }
    }

    /// Which face of `shape` a face item names: a flat one by plane, a curved
    /// one by nearest centroid.
    private static func faceIndex(in shape: Shape, point: Point3, normal: Vector3?) -> Int? {
        try? shape.faceIndex(nearestTo: point, normal: normal)
    }

    /// Called by `selection`'s didSet.
    func selectionDidChange(from old: Selection) {
        interaction.send(.selectionChanged(isEmpty: selection.isEmpty))
        endPushPullSessionIfNeeded()
        if activeTool == .fillet { refreshFilletSession() }
        if activeTool == .shell { refreshShellSession() }
        endMoveCopySessionIfNeeded()
        endModifySessionsIfNeeded()
        refreshSelectionHighlight()
        if selection.hasSketchItems || old.hasSketchItems {
            refreshSketchSelectionOutlines()
            let selected = Set(selection.entities)
            let relabelled = sketchDimensionLabels.map { label -> SketchDimensionLabel in
                var label = label
                label.emphasized = label.driving || selected.contains(label.id)
                return label
            }
            if relabelled.map(\.emphasized) != sketchDimensionLabels.map(\.emphasized) { sketchDimensionLabels = relabelled }
            if selection != old { seedDimensionValue() }
        }
    }

    // MARK: - Measure from the selection (ROADMAP.md Phase 6j, on the U1 selection)

    private func measureTap(_ item: SelectionItem) {
        if case .face(_, _, nil) = item {
            measureMessage = "That face is curved -- pick a flat face or an edge."
            return
        }
        selection.tap(item)
        measureSelectionIfComplete()
        if measureMessage == nil || selection.count == 1 {
            measureMessage = selection.isEmpty ? "Tap a flat face or an edge." : "Now tap the second face or edge."
        }
    }

    /// Two measurable items selected: record the measurement between them.
    func measureSelectionIfComplete() {
        let refs = selection.items.compactMap(measureRef(for:))
        guard refs.count == 2, selection.count == 2 else {
            measureMessage = selection.isEmpty ? "Tap a flat face or an edge." : measureMessage
            return
        }
        let m = ModelMeasurement(a: refs[0], b: refs[1])
        doc.measurements[m.id] = m
        // Two bodies: their gap (or overlap) outlives the selection it came from.
        measuredBodiesReport = selection.wholeBodies.count == 2 ? liveBodyReport : []
        selection.clear()
        measureMessage = "Measurement added. Tap another face or edge to start the next."
        reevaluate()
    }

    private func measureRef(for item: SelectionItem) -> MeasureRef? {
        guard let base = item.body, let body = bodies.first(where: { $0.base == base }) else { return nil }
        switch item {
        case .face(_, let point, let normal?):
            return MeasureRef(node: body.head, kind: .face, point: point, normal: normal)
        case .edge(_, let point):
            return MeasureRef(node: body.head, kind: .point, point: point)
        case .body:
            guard let box = evaluatedBounds[body.head] else { return nil }
            return MeasureRef(node: body.head, kind: .point, point: Point3(
                x: (box.min.x + box.max.x) / 2, y: (box.min.y + box.max.y) / 2, z: (box.min.z + box.max.z) / 2))
        default:
            return nil
        }
    }

    /// Where on the model the selection is, in world space -- what the Smart
    /// menu and the floating tool panel sit next to (ROADMAP.md Phase U2/U3).
    var selectionAnchor: SIMD3<Float>? {
        func f(_ p: Point3) -> SIMD3<Float> { SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z)) }
        if activeSketchIsPresent {
            let points = sketchSelectionOutlines.flatMap { $0 }
            guard !points.isEmpty else { return nil }
            return points.reduce(SIMD3<Float>.zero, +) / Float(points.count)
        }
        if let handle = dragHandles.first, selection.isEmpty { return handle.anchor }
        guard let item = selection.items.last else { return nil }
        switch item {
        case .face(_, let p, _), .edge(_, let p): return f(p)
        case .body(let base):
            guard let body = bodies.first(where: { $0.base == base }), let b = bounds(of: body) else { return nil }
            return f(Point3(x: (b.min.x + b.max.x) / 2, y: (b.min.y + b.max.y) / 2, z: (b.min.z + b.max.z) / 2))
        case .plane(let id):
            return doc.datums[id].map { f($0.origin) }
        default:
            return nil
        }
    }

    // MARK: - Body properties (HANDOFF 6.6.4)

    /// What a body is made of, for its mass: the common printing plastics and
    /// two metals, g/cm³.
    enum Material: String, CaseIterable, Identifiable {
        case pla = "PLA", petg = "PETG", abs = "ABS", aluminium = "Aluminium", steel = "Steel"
        var id: String { rawValue }
        var density: Double {
            switch self {
            case .pla: return 1.24
            case .petg: return 1.27
            case .abs: return 1.04
            case .aluminium: return 2.70
            case .steel: return 7.85
            }
        }
    }

    /// Lines about the bodies the selection touches, for the Measure panel:
    /// one body's volume, surface and mass; two bodies' gap, or how much
    /// they overlap.
    var bodyReport: [String] {
        let live = liveBodyReport
        return live.isEmpty ? measuredBodiesReport : live
    }

    private var liveBodyReport: [String] {
        let touched = selection.bodies.compactMap { base in bodies.first { $0.base == base } }
        let shapes = touched.compactMap { evaluatedShapes[$0.head] }
        guard shapes.count == touched.count, !shapes.isEmpty else { return [] }
        let unit = LengthUnit.current
        if shapes.count == 1, let p = try? shapes[0].massProperties() {
            let cm3 = p.volume / 1000
            return [
                "Volume \(String(format: "%.2f", cm3)) cm³",
                "Surface \(String(format: "%.1f", p.area / 100)) cm²",
                "Mass \(String(format: "%.1f", cm3 * material.density)) g (\(material.rawValue))",
            ]
        }
        if shapes.count == 2, let gap = try? shapes[0].clearance(to: shapes[1]) {
            if gap.distance > 1e-9 { return ["Gap \(unit.formatFixed(gap.distance)) \(unit.symbol) between \(touched[0].name) and \(touched[1].name)"] }
            let overlap = (try? shapes[0].interferenceVolume(with: shapes[1])) ?? 0
            return [overlap > 1e-6 ? "\(touched[0].name) and \(touched[1].name) overlap by \(String(format: "%.2f", overlap / 1000)) cm³"
                                   : "\(touched[0].name) and \(touched[1].name) touch"]
        }
        return []
    }

    var material: Material {
        get { Material(rawValue: UserDefaults.standard.string(forKey: "material") ?? "") ?? .pla }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue.rawValue, forKey: "material") }
    }

    /// The first pick of a measurement in progress, drawn as a small cross.
    var measureFirst: MeasureRef? {
        guard measureToolActive, selection.count == 1 else { return nil }
        return measureRef(for: selection.items[0])
    }
}
