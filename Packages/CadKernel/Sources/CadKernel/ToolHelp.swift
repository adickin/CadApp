import Foundation

/// ROADMAP.md U13 round 3 (Adam: "if I click and hold a tool it should pop
/// up what it does and maybe how to use it"): every tool's one-line purpose
/// and its steps, shown on a long press. A switch, not a table, so a new
/// tool can't ship without help.
public enum ToolHelp {
    public struct Entry: Sendable {
        public let summary: String
        public let steps: [String]
    }

    public static func entry(for tool: ToolID) -> Entry {
        switch tool {
        case .box:
            return Entry(summary: "A new box, sitting on the ground.",
                         steps: ["Drag its arrows, or type the sizes.", "✓ keeps it, ✕ drops it."])
        case .cylinder:
            return Entry(summary: "A new cylinder, standing on the ground.",
                         steps: ["Drag its arrows, or type the radius and height.", "✓ keeps it."])
        case .plane:
            return Entry(summary: "A construction plane to sketch on or mirror in.",
                         steps: ["Select a flat face or plane first to start from it.", "Drag the arrow to offset it.", "✓ adds it."])
        case .sketch:
            return Entry(summary: "Draw a 2D profile on a flat face or plane.",
                         steps: ["Select a flat face first, or tap one, or pick Top / Front / Right.",
                                 "Draw with the tools on the left; the face's edges are there to line up with.",
                                 "Finish when done."])
        case .pushPull:
            return Entry(summary: "Move a face in or out -- adding or cutting material.",
                         steps: ["Select a face (flat or curved).", "Drag its arrow, or type a distance. Negative cuts in."])
        case .fillet:
            return Entry(summary: "Round (fillet) or bevel (chamfer) edges.",
                         steps: ["Select a body for every edge, or tap the edges you want.",
                                 "Choose Fillet or Chamfer, then drag the arrow or type the size."])
        case .combine:
            return Entry(summary: "Join bodies, cut one from another, or keep only their overlap.",
                         steps: ["Select two or more bodies (Select Multiple, or the Outliner) -- the first is kept.",
                                 "Pick Join, Cut or Intersect."])
        case .mirror:
            return Entry(summary: "Reflect a body in a plane.",
                         steps: ["Select a body.", "Pick a world plane, or tap a flat face or plane to mirror in.",
                                 "Join both, or keep only the reflection."])
        case .pattern:
            return Entry(summary: "Copies of a body in a row or round a circle.",
                         steps: ["Select a body.", "Linear: set the count and spacing. Circular: the count and angle; tap an edge or round face to turn about it."])
        case .shell:
            return Entry(summary: "Hollow a body out, leaving walls.",
                         steps: ["Tap the faces to leave open.", "Set the wall thickness."])
        case .group:
            return Entry(summary: "Put the selected bodies in a folder.", steps: ["Select the bodies, then Group."])
        case .hole:
            return Entry(summary: "A screw hole in a flat face -- plain, counterbored or countersunk.",
                         steps: ["Tap a flat face where the hole goes (tap again to move it).", "Pick a screw size and head, or set the sizes.", "✓ keeps it."])
        case .split:
            return Entry(summary: "Cut a body in two along a plane -- to print it in halves.",
                         steps: ["Select a body.", "Pick X, Y or Z and slide the plane, or tap a flat face to split along it.", "✓ makes two bodies."])
        case .replaceFace:
            return Entry(summary: "Move one face onto another face or a plane.",
                         steps: ["Select the flat face to move, then the face or plane to move it onto.", "Swap if it's the wrong way round; ✓ applies."])
        case .move:
            return Entry(summary: "Move, turn or copy a body.",
                         steps: ["Select a body.", "Drag an arrow to slide it, a ring's knob to turn it.", "Copy moves a copy instead."])
        case .measure:
            return Entry(summary: "Measure between two faces or edges.",
                         steps: ["Tap a flat face or an edge, then another.", "Between two bodies, tap the number to move one."])
        case .selectBody:
            return Entry(summary: "Select the whole body the face or edge belongs to.", steps: ["Select a face or edge, then this."])
        case .hide:
            return Entry(summary: "Hide the selected bodies.", steps: ["The Outliner's eye shows them again."])
        case .delete:
            return Entry(summary: "Delete the selected bodies.", steps: ["Undo brings them back."])
        case .line:
            return Entry(summary: "Straight lines.", steps: ["Drag from start to end.", "Ends snap to nearby points; type a length while drawing."])
        case .rectangle:
            return Entry(summary: "A rectangle, corner to corner.", steps: ["Drag from one corner to the opposite one."])
        case .circle:
            return Entry(summary: "A circle, drawn from its centre.", steps: ["Drag from the centre out.", "Type a radius while drawing."])
        case .arc:
            return Entry(summary: "An arc: through three points, or from a centre.",
                         steps: ["3 points: drag start to end, then touch a point on the arc.",
                                 "Centre: drag centre to start, then touch where it ends."])
        case .slot:
            return Entry(summary: "A slot with round ends -- for a screw to slide along.",
                         steps: ["Drag from one end's centre to the other's.", "Set its width in the panel."])
        case .polygon:
            return Entry(summary: "A regular polygon.", steps: ["Drag from the centre out.", "Set the sides in the panel."])
        case .point:
            return Entry(summary: "A single point, to line things up with.", steps: ["Tap to place it."])
        case .trim:
            return Entry(summary: "Cut away a piece of a line or curve.", steps: ["Tap the piece between two crossings."])
        case .extend:
            return Entry(summary: "Lengthen a line or arc to the next curve.", steps: ["Tap near the end to grow."])
        case .text:
            return Entry(summary: "Text you can extrude, join or cut -- letters are real shapes.",
                         steps: ["Tap where it goes; or select a circle first to set it round the circle.",
                                 "Type the words, set the size, font and angle in the panel.",
                                 "Select it and an edge to set its distance from the edge."])
        case .offset:
            return Entry(summary: "A copy of a shape or chain, a set distance out or in.",
                         steps: ["Select a shape, a circle, or joined lines.", "Set the distance; negative goes in."])
        case .project:
            return Entry(summary: "Bring a body's edges into the sketch to line up with.",
                         steps: ["They follow the body when it changes. (A sketch on a face brings that face's body in by itself.)"])
        case .construction:
            return Entry(summary: "Turn lines into construction: guides that never become part of a shape.",
                         steps: ["Select lines or circles, then this. Again turns them back."])
        case .mirrorSketch:
            return Entry(summary: "Mirror sketch geometry about a line.",
                         steps: ["Select what to mirror, then the line to mirror it in -- last."])
        case .extrude:
            return Entry(summary: "Make a solid from a closed shape or text.",
                         steps: ["Tap inside a shape, or on text.", "Drag the arrow or type the distance; on a face, out joins and in cuts.",
                                 "Cut Through makes a hole right through the body under the sketch."])
        case .revolve:
            return Entry(summary: "Spin a closed shape round an axis into a solid.",
                         steps: ["Tap inside a shape.", "Set the angle."])
        case .dimension:
            return Entry(summary: "Fix a size: a length, radius, distance or angle.",
                         steps: ["Select a line, a circle, two points, two lines, or a point (or text) and a line.", "Type the value."])
        case .horizontal:
            return Entry(summary: "Make lines horizontal.", steps: ["Select the lines, then this."])
        case .vertical:
            return Entry(summary: "Make lines vertical.", steps: ["Select the lines, then this."])
        case .parallel:
            return Entry(summary: "Make two lines parallel.", steps: ["Select two lines, then this."])
        case .perpendicular:
            return Entry(summary: "Make two lines square to each other.", steps: ["Select two lines, then this."])
        case .equal:
            return Entry(summary: "Make lines the same length, or circles the same size.", steps: ["Select two or more, then this."])
        case .tangent:
            return Entry(summary: "Make a line or circle just touch a circle.", steps: ["Select the two, then this."])
        case .coincident:
            return Entry(summary: "Join two points, or put a point on a line or circle.",
                         steps: ["Select two points, or a point and a line or circle (a face's edges are there on a face sketch), then this."])
        case .collinear:
            return Entry(summary: "Put a line on another line -- say, exactly on a face's edge.",
                         steps: ["Tap the line to move, then the line to put it on (a face's edges are there on a face sketch).",
                                 "Tap Collinear in the menu. A rectangle's side brings the rectangle with it."])
        case .centre:
            return Entry(summary: "Centre one thing on another -- and keep it there.",
                         steps: ["Tap the thing to move: inside a shape, a line, a circle, text or a point.",
                                 "Tap what to centre it on last: a circle (the part's own edges are there on a face sketch), a shape or a point.",
                                 "Tap Centre in the menu."])
        case .lineUpVertical:
            return Entry(summary: "Put one thing's middle straight above or below another's, keeping the gap between them.",
                         steps: ["Tap the thing to move, then what to line it up with.",
                                 "Tap Line Up Vertically. A shape's middle becomes a point you can line more things up with."])
        case .lineUpHorizontal:
            return Entry(summary: "Put one thing's middle level with another's, side by side.",
                         steps: ["Tap the thing to move, then what to line it up with.",
                                 "Tap Line Up Horizontally. A shape's middle becomes a point you can line more things up with."])
        case .concentric:
            return Entry(summary: "Give two circles the same centre.", steps: ["Select two circles, then this."])
        case .deleteSketchItems:
            return Entry(summary: "Delete what's selected in the sketch.", steps: ["Undo brings it back."])
        }
    }
}
