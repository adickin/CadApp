import XCTest
import CadKernel
@testable import CadApp

/// Picking on the model, in Adam's setup: a box from Create (40×30×20 at the
/// origin), the default Home view (angled), a finger. Places are world points
/// projected with the real camera; taps read the real pick buffer.
@MainActor
final class ModelSelectionTests: XCTestCase {
    /// The box's top face, and the middles of its four top edges.
    private let topCentre = Point3(x: 20, y: 15, z: 20)
    private let topEdges = [Point3(x: 20, y: 0, z: 20), Point3(x: 40, y: 15, z: 20),
                            Point3(x: 20, y: 30, z: 20), Point3(x: 0, y: 15, z: 20)]

    /// `d` points from `p`, away from `from` on screen.
    private func beyond(_ p: CGPoint, from: CGPoint, by d: CGFloat) -> CGPoint {
        let dx = p.x - from.x, dy = p.y - from.y, l = max(hypot(dx, dy), 1e-6)
        return CGPoint(x: p.x + dx / l * d, y: p.y + dy / l * d)
    }

    /// A tap adds to the selection and a tap on what's selected takes it out
    /// (Adam: "I can only select one edge at a time"); an empty tap clears;
    /// Select Body selects upward. Selecting never starts a tool.
    func testTapsAddAndTakeAway() async throws {
        let app = try await launchApp()
        try await app.addBox()
        XCTAssertEqual(app.selected, "Body 1", "a new body is selected")
        XCTAssertTrue(app.offered.contains(.move), "the Smart menu offers its tools")
        XCTAssertNil(app.model.activeTool, "and nothing has started by itself")
        try await app.tap(app.emptySpot())
        XCTAssertNil(app.selected)
        try await app.tap(app.screen(topCentre))
        XCTAssertEqual(app.selected, "Face of Body 1")
        XCTAssertNil(app.model.activeTool, "a face doesn't start Push/Pull either")
        try await app.pause()
        try await app.tap(app.screen(topCentre))
        XCTAssertNil(app.selected, "a second tap takes it out")
        try await app.pause()
        try await app.tap(app.screen(topCentre))
        try await app.use(.selectBody)
        XCTAssertEqual(app.selected, "Body 1", "Select Body selects the whole body")
    }

    /// U13 (Adam, on the phone: "it's hard to select an edge"): a tap within
    /// a fingertip of an edge picks the edge. Walking from the top face's
    /// middle out across its front edge, the taps that pick the edge must
    /// span at least 10 pt -- an edge is ~2 px, so only the reach makes a band.
    func testATapNearAnEdgePicksTheEdge() async throws {
        let app = try await launchApp()
        try await app.addBox()
        let from = app.screen(topCentre), edge = app.screen(topEdges[0])
        let end = beyond(edge, from: from, by: 30)
        let length = hypot(end.x - from.x, end.y - from.y)
        var band: [CGFloat] = []
        for t in stride(from: CGFloat(0), through: length, by: 1) {
            try await app.clear()
            try await app.tap(CGPoint(x: from.x + (end.x - from.x) * t / length, y: from.y + (end.y - from.y) * t / length))
            if app.selected == "Edge of Body 1" { band.append(t) }
        }
        let runs = band.reduce(into: [[CGFloat]]()) { runs, t in
            if let last = runs.last?.last, t - last == 1 { runs[runs.count - 1].append(t) } else { runs.append([t]) }
        }
        let widest = runs.map { ($0.last ?? 0) - ($0.first ?? 0) }.max() ?? -1
        XCTAssertGreaterThanOrEqual(widest, 10, "a band, not a pixel: \(runs)")
    }

    /// U13: a finger double-tap on a face only looks at it -- no sketch opens,
    /// and the face is still selected (its two taps don't cancel out).
    func testDoubleTapOnlyLooks() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.clear()
        try await app.doubleTap(app.screen(topCentre))
        XCTAssertFalse(app.model.activeSketchIsPresent, "no sketch")
        XCTAssertEqual(app.selected, "Face of Body 1")
    }

    /// Adam: "say I wanted to pick all top 4 edges -- I cannot." An edge was
    /// named by its end corner (shared by three edges), so a second edge ending
    /// there took the first out. Then several edges fillet in one step.
    func testAllFourTopEdgesThenOneFillet() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.clear()
        for edge in topEdges {
            try await app.tap(app.screen(edge))
            try await app.pause()
        }
        XCTAssertEqual(app.selected, "4 edges", "all four top edges selected")
        try await app.tap(app.screen(topEdges[1]))
        XCTAssertEqual(app.selected, "3 edges", "a tap on one takes just that one out")
        try await app.pause()
        try await app.tap(app.screen(topEdges[1]))
        XCTAssertTrue(app.offered.contains(.fillet), "edges offer Fillet")
        try await app.use(.fillet)
        try await app.done()
        XCTAssertEqual(app.history, ["Box 40×30×20", "Fillet r=3.0"], "one fillet step for all the edges")
        XCTAssertEqual(app.failures, [])
    }

    /// Quick taps a hair outside the top face's edges -- the back two are the
    /// box's outline, with nothing behind them: none clears the selection, and
    /// two quick taps on two edges aren't a double-tap (which framed the body,
    /// or picked it with the Pencil).
    func testQuickTapsJustOffTheEdgesStillAddThem() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.clear()
        let from = app.screen(topCentre)
        let spots = topEdges.map { beyond(app.screen($0), from: from, by: 4) }
        try await app.quickTaps(spots)
        XCTAssertEqual(app.selected, "4 edges", "all four, picked from just outside")
    }

    /// Faces add up with edges, and a tap on empty space clears everything.
    func testAnEmptyTapClears() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.clear()
        try await app.tap(app.screen(topCentre))
        try await app.tap(app.screen(topEdges[0]))
        XCTAssertEqual(app.selected, "1 face, 1 edge", "a face and an edge, together")
        try await app.tap(app.emptySpot())
        XCTAssertNil(app.selected)
    }

    /// Bodies only: tapping a face picks its body.
    func testSelectionFilterBodiesOnly() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.clear()
        app.model.selectionFilter = SelectionFilter(faces: false, edges: false, bodies: true)
        try await app.tap(app.screen(topCentre))
        XCTAssertEqual(app.selected, "Body 1", "the face's body, not the face")
    }

    /// A rectangle round the whole box, on screen.
    private func boxAround(_ app: AppHarness) -> (CGPoint, CGPoint) {
        let corners = [0.0, 40].flatMap { x in [0.0, 30].flatMap { y in [0.0, 20].map { z in app.screen(x, y, z) } } }
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return (CGPoint(x: xs.min()! - 20, y: ys.min()! - 20), CGPoint(x: xs.max()! + 20, y: ys.max()! + 20))
    }

    /// Box select round the box selects it; an empty box adds nothing and
    /// clears nothing.
    func testBoxSelect() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.clear()
        let (a, b) = boxAround(app)
        try await app.boxSelect(from: a, to: b)
        XCTAssertEqual(app.selected, "Body 1", "the box inside the rectangle is selected")
        let empty = app.emptySpot()
        try await app.boxSelect(from: empty, to: CGPoint(x: empty.x + 60, y: empty.y + 40))
        XCTAssertEqual(app.selected, "Body 1", "an empty box adds nothing and clears nothing")
    }

    /// With bodies and edges filtered out, a box picks faces.
    func testBoxSelectPicksFaces() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.clear()
        app.model.selectionFilter = SelectionFilter(faces: true, edges: false, bodies: false)
        let (a, b) = boxAround(app)
        try await app.boxSelect(from: a, to: b)
        XCTAssertEqual(app.selected, "6 faces")
        XCTAssertTrue(app.offered.contains(.shell), "faces are selected: Shell is offered")
    }

    // MARK: Selection identity (HANDOFF 6.1)

    /// Where on screen the edge the selection highlights is -- what Adam taps
    /// to take it out again.
    private func highlightedEdge(_ app: AppHarness) throws -> CGPoint {
        let ranges = app.model.selectionHighlight.edgeRanges
        let polyline = try XCTUnwrap(app.model.edges?.polylines.first { p in ranges.contains { $0.contains(p.edgeIndex) } },
                                     "an edge is highlighted")
        let m = polyline.midpoint
        return app.screen(m)
    }

    /// 6.1.1: Fillet's preview rounds the edge away; a tap on the highlighted
    /// edge (one of the two tangent edges that replaced it) used to add a
    /// second edge -- "2 edges", both the same one -- with no way to deselect.
    func testAnEdgeFilletPreviewedTapsOffAgain() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.clear()
        try await app.use(.fillet)
        try await app.tap(app.screen(topEdges[0]))
        XCTAssertEqual(app.selected, "Edge of Body 1")
        app.model.setDragHandleValue(.filletRadius, 3) // the preview: the drawn box is rounded
        try await app.settle()
        XCTAssertEqual(app.history.last, "Fillet r=3.0")
        try await app.pause()
        try await app.tap(try highlightedEdge(app))
        XCTAssertNotEqual(app.selected, "2 edges", "the same edge, not a second")
        XCTAssertNil(app.selected, "a tap on what's highlighted takes it out")
    }

    /// 6.1.1, the other way round: a second edge tapped on the preview is a
    /// second edge, and both round in one step.
    func testASecondEdgeOnTheFilletPreviewAdds() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.clear()
        try await app.use(.fillet)
        try await app.tap(app.screen(topEdges[0]))
        app.model.setDragHandleValue(.filletRadius, 3)
        try await app.settle()
        try await app.pause()
        try await app.tap(app.screen(topEdges[2]))
        XCTAssertEqual(app.selected, "2 edges")
        try await app.done()
        XCTAssertEqual(app.history, ["Box 40×30×20", "Fillet r=3.0"])
        XCTAssertEqual(app.failures, [])
    }

    /// 6.1.2: a curved edge selected, then the view zoomed in (the model
    /// re-meshes finer), then tapped again: taken out, not added twice.
    func testACurvedEdgeIsTheSameEdgeAtAnyZoom() async throws {
        let app = try await launchApp()
        try await app.use(.cylinder)
        app.model.setDragHandleValue(.cylinderDiameter, 400)
        try await app.done()
        try await app.clear()
        app.model.goHome() // the view framed the 10 mm preview
        try await app.settle()
        /// The top rim -- one edge all round -- where it's nearest the middle of the view.
        func rimSpot() -> CGPoint {
            (0..<72).map { a -> CGPoint in
                let t = Double(a) * .pi / 36
                return app.screen(200 * cos(t), 200 * sin(t), 20)
            }.min { hypot($0.x - app.centre.x, $0.y - app.centre.y) < hypot($1.x - app.centre.x, $1.y - app.centre.y) }!
        }
        try await app.tap(rimSpot())
        XCTAssertEqual(app.selected, "Edge of Body 1")
        let before = app.model.edges?.polylines.map(\.pointCount)
        // What a pinch in close reports (the renderer passes on the camera's
        // distance as it changes): a finer mesh.
        app.model.updateAdaptiveTessellation(cameraDistance: 13)
        try await app.settle()
        XCTAssertNotEqual(app.model.edges?.polylines.map(\.pointCount), before, "re-meshed for the zoom")
        try await app.pause()
        try await app.tap(rimSpot())
        XCTAssertNil(app.selected, "the same edge: taken out")
    }

    /// 6.1.4: a curved face and an edge stay the same picks through an edit
    /// of the step that made them (the cylinder's diameter), so a re-tap
    /// takes them out instead of adding duplicates.
    func testCurvedFacesAndEdgesFollowAnEdit() async throws {
        let app = try await launchApp()
        try await app.use(.cylinder)
        try await app.done()
        try await app.clear()
        try await app.tap(app.centre)
        XCTAssertEqual(app.selected, "Curved face of Body 1")
        app.model.openStep(app.model.doc.historySteps[0])
        app.model.setDragHandleValue(.cylinderDiameter, 16)
        app.model.closeStep()
        try await app.settle()
        XCTAssertEqual(app.history, ["Cylinder ⌀16.0 h=20.0"])
        let face = try XCTUnwrap(app.model.selection.faces.first)
        XCTAssertEqual(hypot(face.point.x, face.point.y), 8, accuracy: 1e-6, "re-found on the wider side")
        try await app.pause()
        try await app.tap(app.screen(face.point))
        XCTAssertNil(app.selected, "the same face: taken out")
    }

    /// 6.1.3: a box tests every point of a face or edge -- it sampled ~24 of
    /// a face's vertices and dropped an edge's last point, so a big face (or
    /// an arc) partly outside the box still counted as inside. A big round
    /// top face has hundreds of vertices; a box clipping a sliver off it
    /// leaves it out.
    func testBoxSelectTestsEveryPointOfAFace() async throws {
        let app = try await launchApp()
        try await app.use(.cylinder)
        app.model.setDragHandleValue(.cylinderDiameter, 400)
        try await app.done()
        try await app.clear()
        app.model.goHome()
        try await app.settle()
        app.model.selectionFilter = SelectionFilter(faces: true, edges: true, bodies: false)
        let mesh = try XCTUnwrap(app.model.mesh)
        var vertices: [UInt32: Int] = [:]
        for v in 0..<mesh.vertexCount { vertices[mesh.faceIds[v], default: 0] += 1 }
        for candidate in app.model.boxSelectCandidates {
            switch candidate.item {
            case .face:
                let id = try XCTUnwrap(vertices.first { app.model.selectionItem(for: .face(Int($0.key))) == candidate.item }?.key)
                XCTAssertEqual(candidate.points.count, vertices[id], "every vertex of face \(id)")
            case .edge:
                let polyline = try XCTUnwrap(app.model.edges?.polylines.first { app.model.selectionItem(for: .edge($0.edgeIndex)) == candidate.item })
                XCTAssertEqual(candidate.points.count, polyline.pointCount, "every point of edge \(polyline.edgeIndex)")
            default:
                break
            }
        }
        // And so: a sliver of the top face outside the box leaves it out;
        // the whole face inside picks it.
        let mesh2 = mesh
        let top = (0..<mesh2.vertexCount).filter { v in
            app.model.selectionItem(for: .face(Int(mesh2.faceIds[v]))).map { item in
                if case .face(_, _, let n?) = item { return abs(n.z - 1) < 1e-6 } else { return false }
            } ?? false
        }.map { v in app.screen(Double(mesh2.vertices[v * 3]), Double(mesh2.vertices[v * 3 + 1]), Double(mesh2.vertices[v * 3 + 2])) }
        let xs = top.map(\.x), ys = top.map(\.y)
        try await app.boxSelect(from: CGPoint(x: xs.min()! - 30, y: ys.min()! - 30), to: CGPoint(x: xs.max()! - 0.5, y: ys.max()! + 30))
        XCTAssertFalse(app.model.selection.faces.contains { $0.normal.map { abs($0.z - 1) < 1e-6 } == true }, "a sliver out: not selected")
        try await app.clear()
        try await app.boxSelect(from: CGPoint(x: xs.min()! - 30, y: ys.min()! - 30), to: CGPoint(x: xs.max()! + 30, y: ys.max()! + 30))
        XCTAssertTrue(app.model.selection.faces.contains { $0.normal.map { abs($0.z - 1) < 1e-6 } == true }, "all of it in: selected")
    }

    /// Mirror, then a flat face tapped for its plane: `referenceNode(of:)`
    /// called itself (dee741c) and this overflowed the stack. A face on the
    /// preview's reflected half isn't a face of the input, so its plane is
    /// kept as tapped, with no reference (HANDOFF 6.1.5).
    func testMirrorAboutAPickedFace() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.use(.mirror) // about YZ: the copy is at x -40...0
        try await app.tap(app.screen(-20, 15, 20)) // the copy's top face
        guard case .picked(let origin, let normal, let reference) = app.model.mirrorPlane else {
            return XCTFail("the face's plane is the mirror plane")
        }
        XCTAssertEqual(origin.z, 20, accuracy: 1e-6)
        XCTAssertEqual(normal.z, 1, accuracy: 1e-6)
        XCTAssertNil(reference, "not a face of the body being mirrored")
        try await app.tap(app.screen(40, 15, 10)) // the original's right face
        guard case .picked(_, _, let onInput) = app.model.mirrorPlane else { return XCTFail("picked") }
        XCTAssertNotNil(onInput, "a face of the body itself is followed")
        try await app.done()
        XCTAssertEqual(app.failures, [])
    }
}
