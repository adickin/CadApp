import Foundation

/// ROADMAP.md Phase U10 (UI design doc SS4/SS12: "the More list, the tool
/// rail, hotkeys and command search (X) all reach the same tools"): the
/// keyboard and search routes to `ToolRegistry`'s tools, and the selection
/// filters and box select that decide what a tap or a drag picks.

// MARK: - Command search

public enum CommandSearch {
    /// The tools matching `query` in `context`, best first: a title that
    /// starts with it, then a word in it that does, then one containing it,
    /// then its letters in order ("ext" or "pp" for Push/Pull). An empty
    /// query lists every tool by priority.
    public static func results(for query: String, context: ToolContext, among tools: [ToolSpec] = ToolRegistry.all) -> [ToolSpec] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let candidates = tools.filter { $0.context == context }
        guard !q.isEmpty else { return candidates.sorted { $0.priority > $1.priority } }
        return candidates
            .compactMap { tool -> (ToolSpec, Int)? in
                // The title first; an alias ("chamfer" for Fillet, U13) one
                // rank lower, so a tool named that still wins.
                let byTitle = score(tool.title.lowercased(), q)
                let byAlias = tool.aliases.compactMap { score($0, q) }.max().map { max($0 - 1, 1) }
                return [byTitle, byAlias].compactMap { $0 }.max().map { (tool, $0) }
            }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.priority > $1.0.priority }
            .map(\.0)
    }

    static func score(_ title: String, _ q: String) -> Int? {
        if title.hasPrefix(q) { return 4 }
        let words = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        if words.contains(where: { $0.hasPrefix(q) }) { return 3 }
        if title.contains(q) { return 2 }
        var rest = Substring(title)
        for ch in q {
            guard let i = rest.firstIndex(of: ch) else { return nil }
            rest = rest[rest.index(after: i)...]
        }
        return 1
    }
}

// MARK: - Hotkeys

public enum ToolHotkeys {
    /// Single keys per tool on an iPad keyboard (UI design doc SS12: "L line,
    /// R rect, C circle, E extrude, F fillet, M move ..."). The same key can
    /// mean a model tool and a sketch tool -- context picks.
    public static let model: [Character: ToolID] = [
        "b": .box, "y": .cylinder, "p": .plane, "s": .sketch, "q": .pushPull, "f": .fillet,
        "u": .combine, "m": .move, "i": .measure, "r": .replaceFace,
    ]
    public static let sketch: [Character: ToolID] = [
        "l": .line, "r": .rectangle, "c": .circle, "a": .arc, "g": .polygon, "o": .point,
        "t": .trim, "w": .extend, "e": .extrude, "d": .dimension, "k": .construction, "p": .project,
    ]

    public static func tool(for key: Character, context: ToolContext, map: HotkeyMap = .defaults) -> ToolID? {
        map.keys(in: context)[Character(key.lowercased())]
    }

    /// The key shown beside a tool (in search results and the rail).
    public static func key(for tool: ToolID, map: HotkeyMap = .defaults) -> Character? {
        map.key(for: tool)
    }

    /// Keys a tool can't take: X opens command search.
    public static let reserved: Set<Character> = ["x"]
}

/// ROADMAP.md Phase U12 item 10 (UI design doc SS12: hotkeys "remappable
/// later"): the user's own keys, as changes on top of `ToolHotkeys`'
/// defaults. A key is one letter a-z; each context (model, sketch) keeps
/// every key on at most one tool.
public struct HotkeyMap: Codable, Hashable, Sendable {
    /// Tools whose key the user changed: the letter, or "" for none.
    public var overrides: [String: String] = [:]

    public init() {}

    public static let defaults = HotkeyMap()

    private static func defaultKeys(_ context: ToolContext) -> [Character: ToolID] {
        context == .sketch ? ToolHotkeys.sketch : ToolHotkeys.model
    }

    /// Every key in `context` and its tool.
    public func keys(in context: ToolContext) -> [Character: ToolID] {
        var map = Self.defaultKeys(context).filter { overrides[$0.value.rawValue] == nil }
        for (raw, key) in overrides {
            guard let tool = ToolID(rawValue: raw), ToolRegistry.spec(tool).context == context, let c = key.first else { continue }
            map[c] = tool
        }
        return map
    }

    public func key(for tool: ToolID) -> Character? {
        if let key = overrides[tool.rawValue] { return key.first }
        return Self.defaultKeys(ToolRegistry.spec(tool).context).first { $0.value == tool }?.key
    }

    /// Gives `tool` the key `key` (nil: none). The tool that had that key in
    /// the same context takes `tool`'s old key instead, so nothing is lost.
    /// A reserved or non-letter key changes nothing.
    public mutating func assign(_ key: Character?, to tool: ToolID) {
        let key = key.map { Character($0.lowercased()) }
        if let key {
            guard key.isLetter, key.isASCII, !ToolHotkeys.reserved.contains(key) else { return }
        }
        let context = ToolRegistry.spec(tool).context
        let old = self.key(for: tool)
        if let key, let other = keys(in: context)[key], other != tool {
            overrides[other.rawValue] = old.map(String.init) ?? ""
        }
        overrides[tool.rawValue] = key.map(String.init) ?? ""
        // Changes that put a key back where it started aren't changes.
        for (raw, value) in overrides {
            guard let t = ToolID(rawValue: raw) else { overrides[raw] = nil; continue }
            let original = Self.defaultKeys(ToolRegistry.spec(t).context).first { $0.value == t }?.key
            if original.map(String.init) ?? "" == value { overrides[raw] = nil }
        }
    }

    /// Every key some tool uses in either context.
    public var allKeys: Set<Character> {
        Set(keys(in: .model).keys).union(keys(in: .sketch).keys)
    }
}

// MARK: - Selection filters

/// Which kinds of model item a tap may pick (UI design doc SS4: "Selection
/// filters (faces / edges / bodies / sketches) help when geometry is dense").
public struct SelectionFilter: Hashable, Codable, Sendable {
    public var faces: Bool
    public var edges: Bool
    public var bodies: Bool

    public init(faces: Bool = true, edges: Bool = true, bodies: Bool = true) {
        self.faces = faces
        self.edges = edges
        self.bodies = bodies
    }

    public static let all = SelectionFilter()
    public var isAll: Bool { faces && edges && bodies }

    /// What a tap that hit `item` picks under this filter: the item, its body
    /// when only bodies are allowed, or nothing. (An edge wanted where a face
    /// was hit is found nearby by the caller, from the pick buffer.)
    public func admit(_ item: SelectionItem) -> SelectionItem? {
        switch item {
        case .face:
            if faces { return item }
        case .edge:
            if edges { return item }
        case .body:
            return bodies ? item : nil
        default:
            return item
        }
        guard bodies, let body = item.body else { return nil }
        return .body(body)
    }
}

// MARK: - Box select

public enum BoxSelect {
    /// The candidates whose every screen point is inside `rect` (min x, min
    /// y, max x, max y) -- a body by its projected bounding-box corners, a
    /// sketch entity by points along it. Candidates with no points (behind
    /// the camera) are never selected.
    public static func inside<Item>(_ rect: (minX: Double, minY: Double, maxX: Double, maxY: Double),
                                    candidates: [(item: Item, points: [(x: Double, y: Double)])]) -> [Item] {
        candidates.compactMap { candidate in
            guard !candidate.points.isEmpty, candidate.points.allSatisfy({
                $0.x >= rect.minX && $0.x <= rect.maxX && $0.y >= rect.minY && $0.y <= rect.maxY
            }) else { return nil }
            return candidate.item
        }
    }
}
