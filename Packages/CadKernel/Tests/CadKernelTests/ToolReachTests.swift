import XCTest
@testable import CadKernel

/// ROADMAP.md Phase U10: command search, hotkeys, selection filters, box select.
final class ToolReachTests: XCTestCase {
    private func ids(_ tools: [ToolSpec]) -> [ToolID] { tools.map(\.id) }

    func testSearchRanksPrefixThenWordThenContainsThenLetters() {
        XCTAssertEqual(ids(CommandSearch.results(for: "fil", context: .model)).first, .fillet)
        XCTAssertEqual(ids(CommandSearch.results(for: "pull", context: .model)).first, .pushPull, "a word in the title")
        XCTAssertTrue(ids(CommandSearch.results(for: "pp", context: .model)).contains(.pushPull), "letters in order")
        XCTAssertTrue(CommandSearch.results(for: "zzz", context: .model).isEmpty)
    }

    /// U13: the merged tools are still found by their old names.
    func testSearchFindsMergedToolsByTheirOldNames() {
        XCTAssertEqual(ids(CommandSearch.results(for: "chamfer", context: .model)).first, .fillet)
        XCTAssertEqual(ids(CommandSearch.results(for: "offset face", context: .model)).first, .pushPull)
        XCTAssertEqual(ids(CommandSearch.results(for: "union", context: .model)).first, .combine)
        XCTAssertEqual(ids(CommandSearch.results(for: "subtract", context: .model)).first, .combine)
        XCTAssertEqual(ids(CommandSearch.results(for: "centre arc", context: .sketch)).first, .arc)
        // A title match still beats an alias: "pattern" isn't an alias of anything.
        XCTAssertEqual(ids(CommandSearch.results(for: "pat", context: .model)).first, .pattern)
    }

    /// U13: a stored remap naming a tool that no longer exists is skipped,
    /// not a crash -- `HotkeyMap` reads UserDefaults written by older builds.
    func testHotkeyMapIgnoresRemovedTools() {
        var map = HotkeyMap()
        map.overrides["chamfer"] = "h"
        map.overrides["union"] = "j"
        XCTAssertNil(map.keys(in: .model)["h"])
        XCTAssertEqual(map.keys(in: .model)["u"], .combine)
    }

    func testSearchStaysInItsContext() {
        XCTAssertEqual(ids(CommandSearch.results(for: "line", context: .sketch)).first, .line)
        XCTAssertFalse(ids(CommandSearch.results(for: "line", context: .model)).contains(.line))
        XCTAssertEqual(CommandSearch.results(for: "", context: .model).count, ToolRegistry.all.filter { $0.context == .model }.count)
    }

    func testHotkeysAreUniquePerContextAndRoundTrip() {
        for table in [ToolHotkeys.model, ToolHotkeys.sketch] {
            XCTAssertEqual(Set(table.values).count, table.count, "one key per tool")
        }
        XCTAssertEqual(ToolHotkeys.tool(for: "L", context: .sketch), .line)
        XCTAssertEqual(ToolHotkeys.tool(for: "m", context: .model), .move)
        XCTAssertNil(ToolHotkeys.tool(for: "l", context: .model))
        XCTAssertEqual(ToolHotkeys.key(for: .fillet), "f")
        for (key, tool) in ToolHotkeys.model { XCTAssertEqual(ToolRegistry.spec(tool).context, .model, "\(key)") }
        for (key, tool) in ToolHotkeys.sketch { XCTAssertEqual(ToolRegistry.spec(tool).context, .sketch, "\(key)") }
    }

    func testSelectionFilter() {
        let b = NodeID()
        let face = SelectionItem.face(body: b, point: .zero, normal: nil)
        let edge = SelectionItem.edge(body: b, point: .zero)
        XCTAssertEqual(SelectionFilter.all.admit(face), face)
        let bodiesOnly = SelectionFilter(faces: false, edges: false, bodies: true)
        XCTAssertEqual(bodiesOnly.admit(face), .body(b), "a face hit picks its body")
        XCTAssertEqual(bodiesOnly.admit(edge), .body(b))
        let edgesOnly = SelectionFilter(faces: false, edges: true, bodies: false)
        XCTAssertNil(edgesOnly.admit(face))
        XCTAssertEqual(edgesOnly.admit(edge), edge)
        XCTAssertNil(edgesOnly.admit(.body(b)))
        XCTAssertEqual(edgesOnly.admit(.plane(BuiltInDatum.worldXY)), .plane(BuiltInDatum.worldXY), "planes aren't filtered")
    }

    func testBoxSelectTakesOnlyWhatsWhollyInside() {
        let picked = BoxSelect.inside((0, 0, 100, 100), candidates: [
            (item: "in", points: [(10, 10), (90, 90)]),
            (item: "across", points: [(10, 10), (120, 50)]),
            (item: "out", points: [(200, 200)]),
            (item: "hidden", points: []),
        ])
        XCTAssertEqual(picked, ["in"])
    }

    func testPencilDragOnEmptyCanvasBoxSelects() {
        XCTAssertEqual(IntentMapper.intent(for: .drag(.pencil, touches: 1), context: IntentContext(), preset: .touchAndPen), .boxSelect)
        XCTAssertEqual(IntentMapper.intent(for: .drag(.pencil, touches: 1), context: IntentContext(drawToolArmed: true), preset: .touchAndPen), .drawStroke)
        XCTAssertEqual(IntentMapper.intent(for: .longPressDrag(.finger), context: IntentContext(), preset: .fingerOnly), .boxSelect)
        XCTAssertEqual(IntentMapper.intent(for: .drag(.finger, touches: 1), context: IntentContext(), preset: .touchAndPen), .orbit)
    }
}
