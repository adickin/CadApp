import XCTest
@testable import CadKernel

/// ROADMAP.md U13: the open sketch's own undo stack.
final class ValueHistoryTests: XCTestCase {
    func testUndoRedoWalkTheCommits() {
        var h = ValueHistory(initial: 0)
        XCTAssertFalse(h.canUndo)
        h.commit(1); h.commit(2)
        XCTAssertEqual(h.undo(), 1)
        XCTAssertEqual(h.undo(), 0)
        XCTAssertNil(h.undo(), "nothing before the start")
        XCTAssertEqual(h.redo(), 1)
        XCTAssertEqual(h.current, 1)
    }

    func testANewCommitDropsRedoAndRepeatsArentSteps() {
        var h = ValueHistory(initial: "a")
        h.commit("b")
        h.undo()
        h.commit("c")
        XCTAssertFalse(h.canRedo, "a new change forgets what was undone")
        h.commit("c")
        h.undo()
        XCTAssertEqual(h.current, "a", "committing the same value twice is one step")
    }

    /// The case Adam hit: a sketch's edits undo one at a time, back to the
    /// sketch as it opened -- never past it.
    func testSketchEditsUndoOneAtATime() {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        var h = ValueHistory(initial: sketch)
        let a = sketch.addPoint(Point2(x: 0, y: 0)), b = sketch.addPoint(Point2(x: 10, y: 0))
        _ = sketch.addEntity(.line(p1: a, p2: b))
        h.commit(sketch)
        let drawn = sketch
        _ = sketch.addConstraint(.horizontal(sketch.entities.keys.first!))
        h.commit(sketch)
        XCTAssertEqual(h.undo(), drawn, "the last change goes, the line stays")
        XCTAssertEqual(h.undo()?.entities.isEmpty, true, "then the line")
        XCTAssertNil(h.undo(), "and no further than the sketch as it opened")
    }
}
