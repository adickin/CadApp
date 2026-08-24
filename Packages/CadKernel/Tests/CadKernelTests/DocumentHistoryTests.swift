import XCTest
@testable import CadKernel

final class DocumentHistoryTests: XCTestCase {
    // Fixed so two calls describing "the same" document are actually equal
    // -- Node.id is otherwise a fresh random UUID per call.
    private let boxNodeID = NodeID()

    private func documentWithBox(size: Double) -> Document {
        let node = Node(id: boxNodeID, operation: .box(origin: .zero, size: Vector3(x: size, y: size, z: size), datum: BuiltInDatum.worldXY))
        var document = Document()
        document.add(node)
        return document
    }

    func testCommitThenUndoRestoresPreviousValue() {
        let initial = documentWithBox(size: 10)
        let history = DocumentHistory(initial: initial)

        let edited = documentWithBox(size: 20)
        history.commit(edited)
        XCTAssertEqual(history.current, edited)
        XCTAssertTrue(history.canUndo)

        history.undo()
        XCTAssertEqual(history.current, initial)
        XCTAssertFalse(history.canUndo)
        XCTAssertTrue(history.canRedo)

        history.redo()
        XCTAssertEqual(history.current, edited)
    }

    func testCommitClearsRedoStack() {
        let history = DocumentHistory(initial: documentWithBox(size: 10))
        history.commit(documentWithBox(size: 20))
        history.undo()
        XCTAssertTrue(history.canRedo)

        history.commit(documentWithBox(size: 30))
        XCTAssertFalse(history.canRedo, "a new commit after undo should discard the old redo branch")
    }

    func testCoalescingRunProducesOneUndoEntry() {
        let initial = documentWithBox(size: 10)
        let history = DocumentHistory(initial: initial)

        history.beginCoalescing()
        for size in stride(from: 11.0, through: 20.0, by: 1.0) {
            history.update(documentWithBox(size: size))
        }
        history.endCoalescing()

        XCTAssertEqual(history.current, documentWithBox(size: 20))
        history.undo()
        XCTAssertEqual(history.current, initial, "the whole drag should collapse into a single undo step")
        XCTAssertFalse(history.canUndo)
    }

    func testCoalescingRunThatEndsUnchangedPushesNoEntry() {
        let initial = documentWithBox(size: 10)
        let history = DocumentHistory(initial: initial)

        history.beginCoalescing()
        history.update(documentWithBox(size: 15))
        history.update(initial) // dragged back to where it started
        history.endCoalescing()

        XCTAssertEqual(history.current, initial)
        XCTAssertFalse(history.canUndo, "a coalescing run that ends where it started shouldn't leave an undo entry")
    }
}
