import XCTest
@testable import CadKernel

/// ROADMAP.md Phase U1: selection rules, tool ranking, the interaction state
/// machine, and the intent presets -- all pure, so all here.
final class SelectionTests: XCTestCase {
    private let bodyA = NodeID(), bodyB = NodeID()
    private func face(_ body: NodeID, z: Double = 10, planar: Bool = true) -> SelectionItem {
        .face(body: body, point: Point3(x: 5, y: 5, z: z), normal: planar ? Vector3(x: 0, y: 0, z: 1) : nil)
    }

    func testTapTogglesAndEmptyTapClears() {
        var s = Selection()
        s.tap(face(bodyA))
        s.tap(face(bodyA, z: 0))
        XCTAssertEqual(s.count, 2)
        s.tap(face(bodyA))
        XCTAssertEqual(s.items, [face(bodyA, z: 0)], "tapping a selected face takes it out")
        s.tap(nil)
        XCTAssertTrue(s.isEmpty)
    }

    func testFaceMatchingToleratesFloatingPointNoise() {
        var s = Selection([face(bodyA)])
        s.tap(.face(body: bodyA, point: Point3(x: 5 + 1e-9, y: 5, z: 10), normal: Vector3(x: 0, y: 0, z: 1)))
        XCTAssertTrue(s.isEmpty, "same face, re-resolved centroid")
    }

    func testDoubleTapPromotesFaceToBody() {
        var s = Selection([face(bodyA), .edge(body: bodyA, point: .zero), face(bodyB)])
        s.promote(face(bodyA))
        XCTAssertEqual(s.items, [.body(bodyA), face(bodyB)])
        XCTAssertEqual(s.signature, SelectionSignature([.body: 1, .face: 1]))
    }

    func testPickingAPartOfAWholeSelectedBodyRefinesIt() {
        var s = Selection([.body(bodyA), .body(bodyB)])
        s.tap(face(bodyA))
        XCTAssertEqual(s.items, [.body(bodyB), face(bodyA)])
        s.tap(.body(bodyA))
        XCTAssertEqual(s.items, [.body(bodyB), .body(bodyA)], "and selecting the body whole swallows its parts")
    }

    func testSketchAndModelItemsDontMix() {
        var s = Selection([face(bodyA)])
        let line = SketchEntityID()
        s.tap(.sketchEntity(line, .line))
        XCTAssertEqual(s.items, [.sketchEntity(line, .line)])
        s.tap(.body(bodyA))
        XCTAssertEqual(s.items, [.body(bodyA)])
    }

    func testBodiesListsEveryTouchedBodyOnce() {
        let s = Selection([face(bodyA), .edge(body: bodyA, point: .zero), .body(bodyB)])
        XCTAssertEqual(s.bodies, [bodyA, bodyB])
        XCTAssertEqual(s.wholeBodies, [bodyB])
    }

    func testCircleAndArcShareAKind() {
        let s = Selection([.sketchEntity(SketchEntityID(), .circle), .sketchEntity(SketchEntityID(), .arc)])
        XCTAssertEqual(s.signature, SelectionSignature([.circle: 2]))
    }
}

final class ToolRegistryTests: XCTestCase {
    private let a = NodeID(), b = NodeID()
    private let up = Vector3(x: 0, y: 0, z: 1)

    private func ids(_ tools: [ToolSpec]) -> [ToolID] { tools.map(\.id) }

    /// The UI doc's own examples (SS4, and ROADMAP.md U3's list).
    func testSuggestionsFollowTheSelection() {
        let oneBody = Selection([.body(a)])
        XCTAssertNil(ToolRegistry.defaultTool(for: oneBody, context: .model), "U13: selecting only selects")
        XCTAssertEqual(ids(ToolRegistry.ranked(for: oneBody, context: .model)).first, .move)

        let twoBodies = Selection([.body(a), .body(b)])
        XCTAssertEqual(Set(ids(ToolRegistry.ranked(for: twoBodies, context: .model))),
                       [.combine, .measure, .hide, .delete, .group])

        let flatFace = Selection([.face(body: a, point: .zero, normal: up)])
        let faceTools = ids(ToolRegistry.ranked(for: flatFace, context: .model))
        XCTAssertEqual(Array(faceTools.prefix(2)), [.sketch, .pushPull])
        XCTAssertNil(ToolRegistry.defaultTool(for: flatFace, context: .model), "U13: selecting only selects")

        let edges = Selection([.edge(body: a, point: .zero), .edge(body: a, point: Point3(x: 1, y: 0, z: 0))])
        XCTAssertEqual(ids(ToolRegistry.ranked(for: edges, context: .model)).first, .fillet)

        let twoFaces = Selection([.face(body: a, point: .zero, normal: up), .face(body: b, point: .zero, normal: up)])
        XCTAssertTrue(ids(ToolRegistry.ranked(for: twoFaces, context: .model)).contains(.measure))
    }

    /// A curved face can't be sketched on, but Push/Pull offsets it (U13:
    /// Push/Pull and Offset Face are one tool).
    func testCurvedFaceCantBeSketchedOnButCanBePushed() {
        let curved = Selection([.face(body: a, point: .zero, normal: nil)])
        let tools = ids(ToolRegistry.ranked(for: curved, context: .model))
        XCTAssertFalse(tools.contains(.sketch))
        XCTAssertTrue(tools.contains(.pushPull))
        XCTAssertTrue(tools.contains(.selectBody))
    }

    func testSketchSelectionSuggestsDimensionsAndConstraints() {
        let line = Selection([.sketchEntity(SketchEntityID(), .line)])
        XCTAssertEqual(ToolRegistry.defaultTool(for: line, context: .sketch), .dimension)
        XCTAssertTrue(ids(ToolRegistry.ranked(for: line, context: .sketch)).contains(.horizontal))

        let twoLines = Selection([.sketchEntity(SketchEntityID(), .line), .sketchEntity(SketchEntityID(), .line)])
        let lineTools = Set(ids(ToolRegistry.ranked(for: twoLines, context: .sketch)))
        XCTAssertTrue(lineTools.isSuperset(of: [.dimension, .parallel, .perpendicular, .equal]))

        let lineAndCircle = Selection([.sketchEntity(SketchEntityID(), .line), .sketchEntity(SketchEntityID(), .circle)])
        XCTAssertEqual(ids(ToolRegistry.ranked(for: lineAndCircle, context: .sketch)),
                       [.tangent, .offset, .centre, .lineUpVertical, .lineUpHorizontal, .mirrorSketch, .construction, .deleteSketchItems])

        // U13 round 4: a shape and a circle offer Centre first.
        let shapeAndCircle = Selection([.sketchRegion(SketchRegionRef(seedPoint: .zero)), .sketchEntity(SketchEntityID(), .circle)])
        XCTAssertEqual(ids(ToolRegistry.ranked(for: shapeAndCircle, context: .sketch)).first, .centre)

        let region = Selection([.sketchRegion(SketchRegionRef(seedPoint: .zero))])
        XCTAssertEqual(ToolRegistry.defaultTool(for: region, context: .sketch), .extrude)
    }

    func testModelToolsNeverShowInASketchAndViceVersa() {
        let line = Selection([.sketchEntity(SketchEntityID(), .line)])
        XCTAssertTrue(ToolRegistry.ranked(for: line, context: .model).isEmpty)
        XCTAssertTrue(ToolRegistry.ranked(for: Selection([.body(a)]), context: .sketch).isEmpty)
    }

    func testUsageLiftsATool() {
        let edges = Selection([.edge(body: a, point: .zero)])
        XCTAssertEqual(ids(ToolRegistry.ranked(for: edges, context: .model)).first, .fillet)
        let usage: [ToolID: Int] = [.selectBody: 40]
        XCTAssertEqual(ids(ToolRegistry.ranked(for: edges, context: .model, usage: usage)).first, .selectBody)
        XCTAssertNil(ToolRegistry.defaultTool(for: edges, context: .model), "usage never picks a default")
    }

    func testSmartMenuSplitsIntoShownAndMore() {
        let twoBodies = Selection([.body(a), .body(b)])
        let menu = ToolRegistry.smartMenu(for: twoBodies, context: .model, limit: 4)
        XCTAssertEqual(menu.shown.count, 4)
        XCTAssertEqual(menu.shown.count + menu.more.count, 5, "Combine, Measure, Hide, Delete, Group (U13)")
        XCTAssertTrue(ToolRegistry.smartMenu(for: Selection(), context: .model).shown.isEmpty)
    }

    func testEmptyPatternOnlyMatchesNothing() {
        XCTAssertTrue(SelectionPattern.nothing.matches(Selection()))
        XCTAssertFalse(SelectionPattern.nothing.matches(Selection([.body(a)])))
        XCTAssertFalse(SelectionPattern([.body: .any]).matches(Selection()))
    }

    func testEveryRailGroupHasTools() {
        for group in RailGroup.allCases {
            XCTAssertFalse(ToolRegistry.tools(in: group, context: .model).isEmpty, "\(group)")
        }
        XCTAssertEqual(ids(ToolRegistry.tools(in: .sketch, context: .sketch)),
                       [.line, .rectangle, .circle, .arc, .polygon, .slot, .point, .trim, .extend, .offset, .text, .project])
    }
}

final class InteractionMachineTests: XCTestCase {
    func testSelectionMovesBetweenIdleAndSelecting() {
        var m = InteractionMachine()
        m.send(.selectionChanged(isEmpty: false))
        XCTAssertEqual(m.state, .selecting)
        m.send(.selectionChanged(isEmpty: true))
        XCTAssertEqual(m.state, .idle)
    }

    func testModalToolToggles() {
        var m = InteractionMachine()
        m.send(.selectionChanged(isEmpty: false))
        m.send(.invoke(.move))
        XCTAssertEqual(m.state, .toolActive(.move))
        m.send(.invoke(.measure))
        XCTAssertEqual(m.state, .toolActive(.measure), "picking another tool switches")
        m.send(.invoke(.measure))
        XCTAssertEqual(m.state, .selecting, "picking the active tool again turns it off")
    }

    func testImmediateToolLeavesTheStateAlone() {
        var m = InteractionMachine()
        m.send(.selectionChanged(isEmpty: false))
        XCTAssertTrue(m.send(.invoke(.hide)))
        XCTAssertEqual(m.state, .selecting)
    }

    func testToolEndsBackToIdleWhenTheSelectionEmptied() {
        var m = InteractionMachine()
        m.send(.invoke(.measure))
        m.send(.selectionChanged(isEmpty: false))
        XCTAssertEqual(m.state, .toolActive(.measure), "selecting feeds the tool, it doesn't end it")
        m.send(.selectionChanged(isEmpty: true))
        m.send(.endTool)
        XCTAssertEqual(m.state, .idle)
    }

    func testSketchPenArmsAndToggles() {
        var m = InteractionMachine()
        m.send(.invoke(.move))
        m.send(.openSketch(drawTool: .line))
        XCTAssertEqual(m.state, .sketch(drawTool: .line), "opening a sketch ends the tool")
        m.send(.armSketchTool(.circle))
        XCTAssertEqual(m.drawTool, .circle)
        m.send(.armSketchTool(.circle))
        XCTAssertNil(m.drawTool, "the armed pen again puts it down")
        m.send(.invoke(.rectangle))
        XCTAssertEqual(m.drawTool, .rectangle)
        m.send(.endTool)
        XCTAssertEqual(m.state, .sketch(drawTool: nil), "cancel puts the pen down but keeps the sketch")
        XCTAssertTrue(m.isSketching)
    }

    func testModelToolsAreRefusedInASketch() {
        var m = InteractionMachine()
        m.send(.openSketch(drawTool: nil))
        XCTAssertFalse(m.send(.invoke(.move)))
        XCTAssertFalse(m.send(.openSketch(drawTool: .line)))
        XCTAssertTrue(m.send(.invoke(.extrude)))
        m.send(.closeSketch)
        XCTAssertEqual(m.state, .idle)
        XCTAssertFalse(m.send(.armSketchTool(.line)), "no pen outside a sketch")
    }

    func testHandleDragReturnsWhereItStarted() {
        var m = InteractionMachine()
        m.send(.selectionChanged(isEmpty: false))
        m.send(.invoke(.move))
        m.send(.beginHandleDrag(.move(axis: 2)))
        XCTAssertTrue(m.isDraggingHandle)
        XCTAssertEqual(m.activeTool, .move, "the tool is still the one in charge")
        XCTAssertFalse(m.send(.invoke(.measure)), "nothing else starts mid-drag")
        m.send(.endHandleDrag)
        XCTAssertEqual(m.state, .toolActive(.move))

        m.send(.closeSketch) // refused, not in a sketch
        m.send(.openSketch(drawTool: nil))
        m.send(.beginHandleDrag(.sketchPoint))
        m.send(.endHandleDrag)
        XCTAssertEqual(m.state, .sketch(drawTool: nil))
    }
}

final class IntentMapperTests: XCTestCase {
    private func intent(_ g: RawGesture, _ preset: InputPreset, armed: Bool = false, overHandle: Bool = false) -> InputIntent {
        IntentMapper.intent(for: g, context: IntentContext(drawToolArmed: armed, overHandle: overHandle),
                            preset: preset)
    }

    func testNavigationIsTheSameInBothPresets() {
        for preset in InputPreset.allCases {
            XCTAssertEqual(intent(.pinch, preset), .zoom)
            XCTAssertEqual(intent(.drag(.finger, touches: 2), preset), .pan)
            XCTAssertEqual(intent(.drag(.finger, touches: 1), preset), .orbit)
            XCTAssertEqual(intent(.tap(.finger), preset), .select)
            XCTAssertEqual(intent(.doubleTap(.finger), preset), .lookAt)
        }
    }

    /// Doc SS2: fingers navigate, the pen creates.
    func testTouchAndPenFingersNeverDraw() {
        XCTAssertEqual(intent(.drag(.finger, touches: 1), .touchAndPen, armed: true), .orbit)
        XCTAssertEqual(intent(.drag(.pencil, touches: 1), .touchAndPen, armed: true), .drawStroke)
        XCTAssertEqual(intent(.drag(.pencil, touches: 1), .touchAndPen), .boxSelect, "U10: an unarmed pen drag box-selects")
        XCTAssertEqual(intent(.doubleTap(.pencil), .touchAndPen), .selectUpward)
    }

    /// U13: a two-finger twist orbits, whatever the preset and whether or not
    /// a pen is armed -- it used to depend on both, and on a setting.
    func testTwistAlwaysOrbits() {
        for preset in InputPreset.allCases {
            XCTAssertEqual(intent(.twist, preset), .orbit)
            XCTAssertEqual(intent(.twist, preset, armed: true), .orbit)
        }
    }

    /// ROADMAP.md deviation 1: without a Pencil, one finger draws when a pen
    /// is armed and the twist takes over orbit.
    func testFingerOnlyOneFingerDrawsWhenArmed() {
        XCTAssertEqual(intent(.drag(.finger, touches: 1), .fingerOnly, armed: true), .drawStroke)
        XCTAssertEqual(intent(.twist, .fingerOnly, armed: true), .orbit)
        XCTAssertFalse(IntentMapper.oneFingerDragIsCamera(context: IntentContext(drawToolArmed: true), preset: .fingerOnly))
        XCTAssertTrue(IntentMapper.oneFingerDragIsCamera(context: IntentContext(drawToolArmed: true), preset: .touchAndPen))
    }

    func testHandlesWinOverOrbit() {
        for preset in InputPreset.allCases {
            XCTAssertEqual(intent(.drag(.finger, touches: 1), preset, overHandle: true), .dragHandle)
        }
        XCTAssertEqual(intent(.drag(.pencil, touches: 1), .touchAndPen, overHandle: true), .dragHandle)
        XCTAssertEqual(intent(.drag(.pencil, touches: 1), .touchAndPen, armed: true, overHandle: true), .drawStroke,
                       "an armed pen draws even starting on a point (it snaps there)")
    }

    func testAutomaticPresetFollowsThePencil() {
        XCTAssertEqual(InputPresetSetting.automatic.resolved(pencilSeen: false), .fingerOnly)
        XCTAssertEqual(InputPresetSetting.automatic.resolved(pencilSeen: true), .touchAndPen)
        XCTAssertEqual(InputPresetSetting.fingerOnly.resolved(pencilSeen: true), .fingerOnly)
    }
}
