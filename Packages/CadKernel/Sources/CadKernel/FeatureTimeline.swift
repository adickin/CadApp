/// ROADMAP.md Phase 5's "full feature timeline": a linear, user-appendable
/// view over a `Document`, replacing the fixed box+fillet(+one overlay
/// extrude) chain Phases 1-4 hardcoded into `AppModel`. `Document`/
/// `DocumentHistory` remain the sole source of truth (no new persisted
/// format) -- this is a pure, derived read of one, rebuilt after every
/// commit/undo/redo, never stored independently.
///
/// Lives in CadKernel (not the App target) despite being an app-facing
/// concept: it's pure `Document`/`Operation` logic with no UIKit/SwiftUI
/// dependency, and putting it here gets it the same headless `swift test`
/// coverage as `JunctionResolver` and friends -- there's no App-level test
/// target to put it in instead (ROADMAP.md's testing strategy: "pure-Swift
/// logic... full XCTest coverage, no device needed").
public struct FeatureStep: Identifiable, Equatable, Sendable {
    public let nodeID: NodeID
    public var operation: Operation
    public var id: NodeID { nodeID }

    public init(nodeID: NodeID, operation: Operation) {
        self.nodeID = nodeID
        self.operation = operation
    }
}

public enum FeatureTimeline {
    /// Walks `document` backward from its single tip (`document.roots.first`
    /// -- the timeline always collapses to exactly one displayed root, same
    /// as every phase before this one) via each operation's "primary" input,
    /// collecting the linear chain of features that produced it.
    ///
    /// A `.boolean`'s `tool` input (the staged secondary body merged in) is
    /// a side branch that terminates the walk at that point -- it isn't part
    /// of the *displayed* timeline once consumed, matching the "one
    /// freestanding staged body at a time, not nested staging" scope
    /// decision in ROADMAP.md's Phase 5 section.
    public static func linearize(_ document: Document) -> [FeatureStep] {
        guard let tip = document.roots.first else { return [] }

        var order: [NodeID] = []
        var current: NodeID? = tip
        var seen: Set<NodeID> = []
        while let id = current, let node = document.nodes[id], seen.insert(id).inserted {
            order.append(id)
            current = primaryInput(of: node.operation)
        }

        return order.reversed().compactMap { id in
            document.nodes[id].map { FeatureStep(nodeID: id, operation: $0.operation) }
        }
    }

    /// The one upstream node whose evaluation directly precedes this
    /// operation's own place in the *displayed* timeline -- distinct from
    /// `Operation.referencedNodeIDs` (every dependency, including a
    /// boolean's `tool` or a `.between` junction's second node).
    public static func primaryInput(of operation: Operation) -> NodeID? {
        switch operation {
        case .box, .cylinder, .extrude, .revolve:
            return nil
        case .boolean(_, let target, _):
            return target
        case .fillet(let junction, _), .chamfer(let junction, _, _):
            switch junction {
            case .between(let a, _): return a
            case .selection(let node, _): return node
            }
        case .transform(let node, _), .pushPull(let node, _, _, _), .mirror(let node, _, _, _, _), .pattern(let node, _),
             .shell(let node, _, _), .offsetFace(let node, _, _, _), .replaceFace(let node, _, _, _), .split(let node, _, _),
             .hole(let node, _, _, _):
            return node
        }
    }
}
