import XCTest
import CadKernel
@testable import CadApp

/// The model tools, run the way their buttons, fields and arrows run them
/// (`invoke`, ✓/✕, `setDragHandleValue` -- the arrow's readout and the
/// panel's field set the same value). Taps on the model go through the real
/// pick buffer.
@MainActor
final class ToolTests: XCTestCase {
    private let topCentre = Point3(x: 20, y: 15, z: 20)

    // MARK: Box, Cylinder, Plane (ROADMAP.md Phase U8)

    /// The Box tool shows the box before ✓, with an arrow per size; the
    /// arrow's value sets that size, and ✓ keeps it.
    func testBoxToolArrowsSizeThePreview() async throws {
        let app = try await launchApp()
        try await app.use(.box)
        for axis in 0..<3 { XCTAssertNotNil(app.model.dragHandle(.boxSize(axis: axis)), "arrow \(axis) on the preview") }
        app.model.setDragHandleValue(.boxSize(axis: 2), 35)
        XCTAssertEqual(app.model.newBoxSize.z, 35, "the arrow and the field are one value")
        try await app.done()
        XCTAssertEqual(app.history, ["Box 40×30×35"])
    }

    /// Adam: "change cylinders to define their diameter instead of radius".
    func testCylinderIsSizedByItsDiameter() async throws {
        let app = try await launchApp()
        try await app.use(.cylinder)
        XCTAssertEqual(app.model.newCylinderDiameter, 10)
        XCTAssertNotNil(app.model.dragHandle(.cylinderDiameter))
        app.model.setDragHandleValue(.cylinderDiameter, 30)
        XCTAssertEqual(app.model.newCylinderDiameter, 30, "the arrow and the field are one value")
        try await app.done()
        XCTAssertEqual(app.history, ["Cylinder ⌀30.0 h=20.0"])
    }

    /// ✕ drops the preview: nothing is added, and there's nothing to undo.
    func testCancellingTheBoxToolAddsNothing() async throws {
        let app = try await launchApp()
        try await app.use(.box)
        try await app.cancel()
        XCTAssertNil(app.model.dragHandle(.boxSize(axis: 0)))
        XCTAssertEqual(app.bodyNames, [])
        XCTAssertFalse(app.model.undoAvailable)
    }

    /// Moving on from the Box tool without ✓ -- picking the preview's top
    /// face and sketching on it -- keeps the box: it used to vanish.
    func testSketchingOnTheBoxPreviewKeepsTheBox() async throws {
        let app = try await launchApp()
        try await app.use(.box)
        try await app.tap(app.screen(topCentre))
        try await app.use(.sketch)
        XCTAssertTrue(app.model.activeSketchIsPresent, "a sketch should be open on the box's top face")
        XCTAssertEqual(app.bodyNames, ["Body 1"], "the box should still be there")
        app.model.cancelSketch()
        try await app.settle()
        XCTAssertTrue(app.model.undoAvailable, "the box is an undoable step")
    }

    /// A box step open in History has the same arrows, editing the step --
    /// and later steps are rebuilt on it.
    func testEditingAnEarlierBoxStep() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.clear()
        try await app.tap(app.screen(topCentre))
        try await app.use(.pushPull)
        app.model.setDragHandleValue(.pushPull, 5)
        try await app.done()
        XCTAssertEqual(app.history, ["Box 40×30×20", "Push face 5.0"])
        app.model.openStep(app.model.doc.historySteps[0])
        XCTAssertNotNil(app.model.dragHandle(.boxSize(axis: 0)), "the step's arrows")
        app.model.setDragHandleValue(.boxSize(axis: 2), 35)
        try await app.settle()
        XCTAssertEqual(app.history, ["Box 40×30×35", "Push face 5.0"], "changed in place; the push rebuilt on it")
        XCTAssertEqual(app.failures, [])
    }

    /// The Plane tool's offset, then ✓; a sketch then starts on the new plane.
    func testConstructionPlane() async throws {
        let app = try await launchApp()
        try await app.use(.plane)
        XCTAssertNotNil(app.model.dragHandle(.planeOffset))
        app.model.setDragHandleValue(.planeOffset, 25)
        XCTAssertEqual(app.model.newPlaneOffset, 25)
        try await app.done()
        XCTAssertTrue(app.model.planeRows.contains { $0.name == "Plane 1" })
        try await app.use(.sketch)
        XCTAssertTrue(app.model.activeSketchIsPresent, "the new plane is selected: Sketch starts on it")
    }

    // MARK: Fillet

    /// Fillet with no edges picked: the radius arrow fillets every edge --
    /// one step, changed by later values.
    func testFilletRadiusArrow() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.use(.fillet)
        XCTAssertNotNil(app.model.dragHandle(.filletRadius))
        app.model.setDragHandleValue(.filletRadius, 2)
        try await app.settle()
        XCTAssertEqual(app.history, ["Box 40×30×20", "Fillet r=2.0"])
        app.model.setDragHandleValue(.filletRadius, 4)
        try await app.settle()
        XCTAssertEqual(app.history, ["Box 40×30×20", "Fillet r=4.0"], "the same step, changed")
    }

    // MARK: Move (ROADMAP.md Phase U8, U12)

    /// A typed angle turns the body about its middle: rings on the gizmo,
    /// and the step reads as a turn.
    func testRotateByTypedAngle() async throws {
        let app = try await launchApp()
        try await app.addBox()
        XCTAssertTrue(app.model.rotateRingGeometries.isEmpty, "no gizmo until Move is picked")
        try await app.use(.move)
        XCTAssertEqual(app.model.rotateRingGeometries.count, 3, "a ring per axis")
        app.model.setMoveRotation(Vector3(x: 0, y: 0, z: 45))
        try await app.settle()
        XCTAssertEqual(app.model.moveRotation.z, 45)
        XCTAssertEqual(app.model.moveOffset.x, 0, "turned about its own middle, which stays put")
        XCTAssertEqual(app.history.last, "Move and turn")
    }

    /// Dragging a ring turns the body in 15 degree steps.
    func testRingDragSnapsTo15Degrees() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.use(.move)
        app.model.beginRotateDrag()
        let angle = app.model.updateRotateDrag(axis: 2, degrees: 37, holdOff: false)
        app.model.endRotateDrag()
        try await app.settle()
        XCTAssertNotEqual(angle, 0, "the drag turned the body")
        XCTAssertEqual(angle.truncatingRemainder(dividingBy: 15), 0, accuracy: 1e-9, "in 15 degree steps")
    }

    /// The pivot moves without moving the body.
    func testMovingThePivotLeavesTheBody() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.use(.move)
        let before = app.model.movePivotWorld
        app.model.setMovePivot(world: Point3(x: 60, y: 0, z: 0))
        try await app.settle()
        XCTAssertNotEqual(app.model.movePivotWorld, before, "the pivot moved")
        XCTAssertEqual(app.history, ["Box 40×30×20"], "the body didn't")
    }

    /// ✕ backs out of everything the tool did (U13).
    func testCancelUndoesTheToolsWork() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.use(.move)
        app.model.setMoveOffset(Vector3(x: 25, y: 0, z: 0))
        try await app.settle()
        try await app.cancel()
        XCTAssertNil(app.model.activeTool, "the tool closed")
        XCTAssertEqual(app.history, ["Box 40×30×20"], "only the box: the move is gone")
    }

    /// Copy mode: the move makes Body 2 and moves it; Body 1 stays, and a
    /// second move in the session moves the same copy.
    func testCopyMode() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.use(.move)
        app.model.moveCopyMode = true
        app.model.setMoveOffset(Vector3(x: 60, y: 0, z: 0))
        try await app.settle()
        XCTAssertEqual(app.bodyNames, ["Body 1", "Body 2"])
        XCTAssertEqual(app.selected, "Body 2", "the copy is what's selected and moving")
        app.model.setMoveOffset(Vector3(x: 60, y: 10, z: 0))
        try await app.settle()
        XCTAssertEqual(app.bodyNames, ["Body 1", "Body 2"], "no third body")
    }

    // MARK: Modify (ROADMAP.md Phase U11, U12)

    func testMirror() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.use(.mirror)
        try await app.done()
        XCTAssertEqual(app.history.last, "Mirror (joined)")
        XCTAssertEqual(app.failures, [])
    }

    /// Pattern: the step is there as the tool opens; the spacing changes it.
    func testPatternFollowsItsSettings() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.use(.pattern)
        XCTAssertNotNil(app.model.dragHandle(.patternSpacing), "a spacing arrow")
        app.model.patternSpacing = 50
        try await app.settle()
        XCTAssertEqual(app.history, ["Box 40×30×20", "Pattern 3 × 50.0"], "one pattern step, changed in place")
    }

    /// Shell: pick the top face, Shell -- hollowed at once.
    func testShell() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.clear()
        try await app.tap(app.screen(topCentre))
        try await app.use(.shell)
        try await app.done()
        XCTAssertEqual(app.history.last, "Shell 1.0")
        XCTAssertEqual(app.failures, [])
    }

    /// A curved face under Push/Pull is offset (U13: was Offset Face): the
    /// cylinder's side, framed at the centre.
    func testPushPullOffsetsACurvedFace() async throws {
        let app = try await launchApp()
        try await app.use(.cylinder)
        try await app.done()
        try await app.clear()
        try await app.tap(app.centre)
        XCTAssertEqual(app.selected, "Curved face of Body 1", "the side of the cylinder")
        try await app.use(.pushPull)
        XCTAssertNotNil(app.model.dragHandle(.offsetFace))
        app.model.setDragHandleValue(.offsetFace, 2)
        try await app.settle()
        XCTAssertEqual(app.history.last, "Offset face 2.0")
    }

    /// Push/Pull on a flat face: an arrow beside the face, not on it; a typed
    /// distance pushes, a negative pulls -- one step.
    func testPushAndPullAFace() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.clear()
        try await app.tap(app.screen(topCentre))
        XCTAssertNil(app.model.dragHandle(.pushPull), "selecting only selects")
        try await app.use(.pushPull)
        let arrow = try XCTUnwrap(app.model.dragHandle(.pushPull), "a selected flat face shows the arrow")
        // The arrow stands clear of the face's outline on screen (the
        // handle layer sets it off by this much from its anchor).
        let anchor = app.renderer.project(arrow.anchor, viewSize: app.size)!
        let clearance = arrow.outline.compactMap { app.renderer.project($0, viewSize: app.size) }
            .map { hypot($0.x - anchor.x, $0.y - anchor.y) }.max() ?? 0
        XCTAssertGreaterThan(clearance, 20, "the arrow sits off the face it drives")
        app.model.setDragHandleValue(.pushPull, 5)
        try await app.settle()
        XCTAssertEqual(app.model.pushPullDistance, 5)
        app.model.setDragHandleValue(.pushPull, -3)
        try await app.settle()
        XCTAssertEqual(app.history, ["Box 40×30×20", "Pull face 3.0"], "the same step, now a pull")
    }

    /// The box's top face moved up onto a plane: one Replace Face step.
    func testReplaceFaceOntoAPlane() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.clear()
        try await app.use(.plane)
        app.model.setDragHandleValue(.planeOffset, 30)
        try await app.done()
        try await app.tap(app.screen(topCentre)) // the top face joins the plane
        XCTAssertTrue(app.offered.contains(.replaceFace), "a face and a plane suggest Replace Face")
        try await app.use(.replaceFace)
        try await app.done()
        XCTAssertEqual(app.history.last, "Replace face")
        XCTAssertEqual(app.failures, [])
        XCTAssertEqual(Array(app.model.evaluationDiagnostics.values), [])
    }

    /// A circular pattern about a plane's normal, the plane picked in the Outliner.
    func testCircularPatternAboutAPickedPlane() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.use(.plane)
        app.model.setDragHandleValue(.planeOffset, 30)
        try await app.done()
        let plane = try XCTUnwrap(app.model.planeRows.first { $0.name == "Plane 1" }).id
        app.model.selection.set([.body(app.model.bodies[0].base)])
        try await app.use(.pattern)
        app.model.patternKind = .circular
        app.model.togglePlaneSelection(plane)
        try await app.settle()
        XCTAssertNotNil(app.model.patternAxisPick, "the plane is the axis")
        try await app.done()
        XCTAssertEqual(app.history.last, "Circular pattern 3 over 360.0\u{00B0}")
    }

    // MARK: Bodies and folders (ROADMAP.md Phase U6, U11, U12)

    /// Body 1 then Body 2 selected -- Body 1 is the target -- then Combine
    /// (Join by default): one body. Removing the boolean gives Body 2 back.
    func testCombineThenRemoveTheBoolean() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.addBox()
        app.model.selection.set(app.model.bodies.map { .body($0.base) })
        try await app.use(.combine)
        try await app.done()
        XCTAssertEqual(app.bodyNames, ["Body 1"], "Body 2 is now part of Body 1")
        XCTAssertEqual(app.history.last, "Boolean union")
        app.model.removeStep(app.model.doc.historySteps[2])
        try await app.settle()
        XCTAssertEqual(app.bodyNames, ["Body 1", "Body 2"], "the tool body comes back")
    }

    /// Group two bodies into a folder; hiding the folder hides both.
    func testGroupIntoAFolder() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.addBox()
        app.model.selection.set(app.model.bodies.map { .body($0.base) })
        try await app.use(.group)
        let folder = try XCTUnwrap(app.model.doc.orderedFolders.first)
        XCTAssertEqual(app.model.doc.folders[folder]?.name, "Folder 1")
        app.model.setFolderHidden(true, folder)
        try await app.settle()
        XCTAssertTrue(app.model.bodies.allSatisfy { app.model.doc.isHiddenByFolder($0) })
    }

    /// A folder inside a folder; hiding the outer one leaves the inner one's own eye open.
    func testNestedFolders() async throws {
        let app = try await launchApp()
        try await app.addBox()
        app.model.addFolder(in: nil)
        let outer = try XCTUnwrap(app.model.doc.orderedFolders.first)
        app.model.addFolder(in: outer)
        let inner = try XCTUnwrap(app.model.doc.childFolders(of: outer).first)
        XCTAssertEqual(app.model.doc.folders[inner]?.name, "Folder 2")
        app.model.move(app.model.bodies[0], toFolder: inner)
        app.model.setFolderHidden(true, outer)
        try await app.settle()
        XCTAssertTrue(app.model.doc.isHiddenByFolder(app.model.bodies[0]))
        XCTAssertEqual(app.model.doc.folders[inner]?.isHidden, false, "the inner folder's own eye is still open")
    }

    /// ⚠ prototype: with the filter on, steps that don't build the selected
    /// body fold away.
    func testHistoryRelevanceFilter() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.addBox() // Body 2, selected
        app.model.historyFilterOn = true
        let relevant = try XCTUnwrap(app.model.historyRelevance)
        XCTAssertEqual(app.model.historyRows.filter { relevant.contains($0.id) }.count, 1, "only Body 2's step")
    }

    // MARK: Section and saved views

    func testSectionAndSavedView() async throws {
        let app = try await launchApp()
        try await app.addBox()
        app.model.toggleSection()
        try await app.settle()
        XCTAssertNotNil(app.model.dragHandle(.sectionOffset))
        app.model.setSectionAxis(0)
        app.model.saveCurrentView()
        XCTAssertEqual(app.model.doc.savedViews.map(\.name), ["View 1"])
        app.model.toggleSection()
        try await app.settle()
        XCTAssertNil(app.model.section)
        app.model.restoreView(app.model.doc.savedViews[0].id)
        try await app.settle()
        XCTAssertNotNil(app.model.section, "the view brings its section back")
    }

    // MARK: Hole (HANDOFF 6.6.7)

    /// A tap on the box's top, Hole: an M3 clearance hole right where it was
    /// tapped; a counterbore; a second tap moves it -- one step throughout.
    func testAHoleWhereTheFaceWasTapped() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.clear()
        try await app.tap(app.screen(10, 10, 20))
        try await app.use(.hole)
        XCTAssertEqual(app.history.last, "Hole ⌀3.4 through")
        func holeAt() -> Point3? {
            guard case .hole(_, let p, _, _)? = app.model.holeSessionNode.flatMap({ app.model.doc.nodes[$0]?.operation }) else { return nil }
            return p
        }
        let first = try XCTUnwrap(holeAt())
        XCTAssertEqual(first.x, 10, accuracy: 0.5, "where it was tapped")
        XCTAssertEqual(first.y, 10, accuracy: 0.5)
        app.model.pickHoleHead(.counterbore)
        try await app.settle()
        XCTAssertEqual(app.history.last, "Counterbored hole ⌀3.4 through")
        try await app.pause()
        try await app.tap(app.screen(30, 20, 20))
        let moved = try XCTUnwrap(holeAt())
        XCTAssertEqual(moved.x, 30, accuracy: 0.5, "moved")
        try await app.done()
        XCTAssertEqual(app.history.count, 2, "the box and one hole")
        XCTAssertEqual(app.failures, [])
        let volume = try XCTUnwrap(app.model.evaluatedShapes[app.model.bodies[0].head]).volume
        XCTAssertEqual(volume, 24000 - Double.pi * 1.7 * 1.7 * 20 - Double.pi * (9 - 1.7 * 1.7) * 3.3, accuracy: 1e-2)
    }

    // MARK: Split (HANDOFF 6.6.5)

    /// A box split across Z through its middle: two bodies, ten high each.
    func testSplitABoxInHalf() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.use(.split)
        XCTAssertEqual(app.model.splitPlane?.origin.z, 10)
        try await app.done()
        XCTAssertEqual(app.bodyNames, ["Body 1", "Body 1 (other half)"])
        XCTAssertEqual(app.history.filter { $0 == "Split" }.count, 2)
        for body in app.model.bodies {
            XCTAssertEqual(try XCTUnwrap(app.model.evaluatedShapes[body.head]).volume, 40 * 30 * 10, accuracy: 1e-6)
        }
        XCTAssertEqual(app.selected, "2 bodies")
        XCTAssertEqual(app.failures, [])
    }

    /// A flat face tapped while Split is open is the plane it cuts along --
    /// one that doesn't cross the body (an outside face) isn't split along.
    func testSplitAlongATappedFace() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.use(.pattern) // a 3-long bar to split along a face of
        try await app.done()
        app.model.selection.set([.body(app.model.bodies[0].base)])
        try await app.use(.split)
        try await app.tap(app.screen(20, 15, 20)) // the top: no body above it
        XCTAssertNotNil(app.model.splitPickedPlane)
        try await app.done()
        XCTAssertEqual(app.bodyNames, ["Body 1"], "nothing above the top face: not split")
        XCTAssertEqual(app.model.notice, "That plane doesn't cut through the body -- pick one across it.")
        XCTAssertEqual(app.model.activeTool, .split, "still open, to pick another")
        XCTAssertEqual(app.failures, [])
    }

    // MARK: Measure: body properties (HANDOFF 6.6.4)

    func testMeasureReportsABodysVolumeAndMass() async throws {
        let app = try await launchApp()
        app.model.material = .pla
        try await app.addBox() // 40×30×20, selected
        try await app.use(.measure)
        XCTAssertEqual(app.model.bodyReport, ["Volume 24.00 cm³", "Surface 52.0 cm²", "Mass 29.8 g (PLA)"])
        app.model.material = .aluminium
        XCTAssertEqual(app.model.bodyReport.last, "Mass 64.8 g (Aluminium)")
        app.model.material = .pla
    }

    func testMeasureReportsTheGapBetweenTwoBodies() async throws {
        let app = try await launchApp()
        try await app.addBox()
        try await app.use(.move)
        app.model.moveCopyMode = true
        app.model.setMoveOffset(Vector3(x: 60, y: 0, z: 0))
        try await app.done()
        app.model.selection.set(app.model.bodies.map { .body($0.base) })
        try await app.use(.measure)
        XCTAssertEqual(app.model.bodyReport, ["Gap 20.0 mm between Body 1 and Body 2"])
    }

    // MARK: Export (HANDOFF 6.6.3)

    func testExport3MFAndOBJ() async throws {
        let app = try await launchApp()
        try await app.addBox()
        let threeMF = try app.model.export3MF()
        XCTAssertGreaterThan(try Data(contentsOf: threeMF).count, 500)
        let obj = try String(contentsOf: try app.model.exportOBJ(), encoding: .utf8)
        XCTAssertTrue(obj.contains("o Body 1"))
        let step = try String(contentsOf: try app.model.exportSTEP(), encoding: .utf8)
        XCTAssertTrue(step.contains("'Body 1'"), "STEP names the part (6.4.8)")
    }

    // MARK: Projects

    /// Adam: "a nice project list you can choose from".
    func testNewProjectThenBackToTheFirst() async throws {
        let app = try await launchApp()
        XCTAssertEqual(app.model.projectName, "Untitled")
        try await app.addBox()
        let first = app.model.projectURL
        app.model.newProject()
        try await app.settle()
        XCTAssertEqual(app.model.projectName, "Untitled 2", "a new project opens straight away")
        XCTAssertEqual(app.bodyNames, [], "and it's empty")
        app.model.loadProject(at: first)
        try await app.settle()
        XCTAssertEqual(app.bodyNames, ["Body 1"], "the first project's box is back")
        XCTAssertFalse(app.model.undoAvailable, "with its own, fresh undo history")
    }
}
