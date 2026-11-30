import Foundation
import simd
import CadKernel

/// ROADMAP.md U13: text in a sketch, as real geometry. The Text tool places a
/// block where you tap -- or, with a circle or arc selected, sets it along
/// that. A tap on a letter selects the whole block as one region (Extrude,
/// Join and Cut take every letter at once); dragging it moves it (round the
/// circle, for text along one); its panel edits the words, font, size and
/// placement. The letters are `TextOutline`'s, cached here per text.
extension AppModel {
    // MARK: - Outlines

    /// `text`'s closed outlines, sketch coordinates, as solved now (cached:
    /// CoreText layout on every render would be wasted work).
    func textContours(_ id: SketchTextID) -> [[Point2]] { textContours(id, solved: solvedSketch) }

    /// The same against `solved` -- a drag's live solve (HANDOFF 6.3).
    func textContours(_ id: SketchTextID, solved: SolvedSketch?) -> [[Point2]] {
        guard let sketch = activeSketch, let text = sketch.texts[id] else { return [] }
        let frame = solved.flatMap { TextOutline.frame(for: text, in: sketch, solved: $0) }
            ?? textFrameUnsolved(text, in: sketch)
        let key = TextContourKey(text: text, frame: frame)
        if let cached = textContourCache[key] { return cached }
        let contours = TextOutline.contours(of: text, frame: frame)
        if textContourCache.count > 64 { textContourCache.removeAll() }
        textContourCache[key] = contours
        return contours
    }

    /// The text a tap at `point` is on: inside any letter's box, padded a
    /// little -- a letter's strokes are too thin to hit exactly.
    func text(at point: Point2) -> SketchTextID? {
        guard let sketch = activeSketch else { return nil }
        for (id, text) in sketch.texts {
            let pad = text.height * 0.15
            for contour in textContours(id) {
                guard let minX = contour.map(\.x).min(), let maxX = contour.map(\.x).max(),
                      let minY = contour.map(\.y).min(), let maxY = contour.map(\.y).max() else { continue }
                if point.x >= minX - pad, point.x <= maxX + pad, point.y >= minY - pad, point.y <= maxY + pad { return id }
            }
        }
        return nil
    }

    /// A text box's side a tap at `point` picks: within a fingertip of it
    /// outside the box, or -- inside -- close by it, the closer the smaller
    /// the box, so the letters' middle stays the text (Adam: "I can select
    /// the top line but not the bottom or sides": the text's own tap area,
    /// padded past its letters, covered them).
    func textBoxLine(at point: Point2) -> SketchEntityID? {
        guard let sketch = activeSketch else { return nil }
        func position(_ id: SketchPointID) -> Point2? { solvedSketch?.points[id] ?? sketch.points[id] }
        var best: (id: SketchEntityID, distance: Double)?
        for text in sketch.texts.values {
            guard let box = text.box else { continue }
            let corners = box.corners.compactMap(position)
            guard corners.count == 4 else { continue }
            // On screen, in points (`SketchScreenMetric`).
            let metric = screenMetric
            func side(_ a: Point2, _ b: Point2) -> Double { metric.length(Point2(x: b.x - a.x, y: b.y - a.y)) }
            let short = min(side(corners[0], corners[1]), side(corners[0], corners[3]))
            let reach = Self.isInside(point, quad: corners) ? min(Self.selectionRadiusPoints, short / 4) : Self.selectionRadiusPoints
            for (i, line) in box.lines.enumerated() {
                let d = metric.distance(from: point, toSegment: corners[i], corners[(i + 1) % 4])
                if d <= reach, best == nil || d < best!.distance { best = (line, d) }
            }
        }
        return best?.id
    }

    private static func isInside(_ p: Point2, quad: [Point2]) -> Bool {
        var sign = 0.0
        for i in 0..<4 {
            let a = quad[i], b = quad[(i + 1) % 4]
            let cross = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
            if cross != 0 {
                if sign == 0 { sign = cross } else if (cross > 0) != (sign > 0) { return false }
            }
        }
        return true
    }

    // MARK: - Placing

    /// The Text tool: along the one selected circle or arc, else armed to
    /// place where the next tap lands.
    func startText() {
        if let id = selectedSketchEntity, let sketch = activeSketch {
            switch sketch.entities[id] {
            case .circle?, .arc?:
                addText(SketchText(string: "Text", height: defaultTextHeight,
                                   placement: .alongCircle(id, centerAngle: .pi / 2, outside: true)))
                return
            default:
                break
            }
        }
        selectTool(.text)
    }

    /// A tap with the Text tool armed: the text hangs off a new point there
    /// (round 3) -- drag the point, or dimension it, to place the text.
    func placeText(at point: Point2) {
        guard var sketch = activeSketch else { return }
        let anchor = sketch.addPoint(point)
        activeSketch = sketch
        addText(SketchText(string: "Text", height: defaultTextHeight, placement: .atPoint(anchor, angle: 0)))
        toolMode = .none
    }

    /// Before the first solve (an empty sketch), the anchor's stored position.
    private func textFrameUnsolved(_ text: SketchText, in sketch: Sketch) -> TextOutline.Frame? {
        if case .atPoint(let p, let angle) = text.placement, let at = sketch.points[p] { return .line(origin: at, angle: angle) }
        return nil
    }

    /// The selected text's anchor point, if it hangs off one -- what a
    /// dimension to an edge uses ("10 mm from the top edge").
    var selectedTextAnchor: SketchPointID? {
        if case .atPoint(let p, _)? = selectedText?.placement { return p }
        return nil
    }

    /// Turns the selected straight text by `degrees` (the panel's ↺ / ↻).
    func turnSelectedText(by degrees: Double) {
        updateSelectedText {
            if case .atPoint(let p, let angle) = $0.placement {
                var a = angle + degrees * .pi / 180
                a = (a * 180 / .pi).truncatingRemainder(dividingBy: 360) * .pi / 180
                $0.placement = .atPoint(p, angle: a)
            }
        }
    }

    private func addText(_ text: SketchText) {
        guard var sketch = activeSketch else { return }
        var text = text
        text.fontName = lastTextFont
        let id = SketchTextID()
        sketch.texts[id] = text
        sketch.fitTextBox(id, solved: solvedSketch)
        activeSketch = sketch
        resolveActiveSketch()
        selection.set([.sketchRegion(SketchRegionRef(seedPoint: .zero, text: id))])
    }

    /// About a twentieth of what's on screen, rounded: big enough to see,
    /// small enough to sit on a face.
    private var defaultTextHeight: Double {
        let mm = 24 * sketchPlaneUnitsPerPoint
        return max(0.5, (mm * 2).rounded() / 2)
    }

    // MARK: - Editing the selected text

    /// The one selected text block, for its panel.
    var selectedTextID: SketchTextID? {
        guard selection.count == 1, let ref = selection.regions.first else { return nil }
        return ref.text
    }

    var selectedText: SketchText? { selectedTextID.flatMap { activeSketch?.texts[$0] } }

    /// Changes the selected text (one undo step in the sketch's own history).
    func updateSelectedText(_ change: (inout SketchText) -> Void) {
        guard let id = selectedTextID, var sketch = activeSketch, var text = sketch.texts[id] else { return }
        change(&text)
        guard text != sketch.texts[id] else { return }
        if !text.fontName.isEmpty { lastTextFont = text.fontName }
        sketch.texts[id] = text
        sketch.fitTextBox(id, solved: solvedSketch) // new words, size or turn: the box follows
        activeSketch = sketch
        resolveActiveSketch()
    }

    /// Whether `id` is text along a circle (its panel shows Outside / Inside
    /// and a position rather than an angle).
    var selectedTextIsAlongCircle: Bool {
        if case .alongCircle? = selectedText?.placement { return true }
        return false
    }

    /// Fonts for the picker, read once.
    var textFonts: [(family: String, postScriptName: String)] {
        if let cached = Self.fontListCache { return cached }
        let fonts = TextOutline.availableFonts()
        Self.fontListCache = fonts
        return fonts
    }

    nonisolated(unsafe) static var fontListCache: [(family: String, postScriptName: String)]?

    // MARK: - Moving by drag

    /// A drag of the selection carries its text: straight text moves by the
    /// drag; text along a circle turns round it by the angle swept.
    func movedText(_ text: SketchText, from start: Point2, by delta: Point2) -> SketchText {
        var text = text
        switch text.placement {
        case .atPoint:
            break // its point moves with the selection
        case .straight(let origin, let angle):
            text.placement = .straight(origin: Point2(x: origin.x + delta.x, y: origin.y + delta.y), angle: angle)
        case .alongCircle(let id, let centerAngle, let outside):
            guard let sketch = activeSketch, let solved = solvedSketch,
                  let circle = TextOutline.circle(for: text, in: sketch, solved: solved) else { return text }
            let end = Point2(x: start.x + delta.x, y: start.y + delta.y)
            let swept = atan2(end.y - circle.center.y, end.x - circle.center.x)
                - atan2(start.y - circle.center.y, start.x - circle.center.x)
            text.placement = .alongCircle(id, centerAngle: centerAngle + swept, outside: outside)
        }
        return text
    }
}

/// What a text's outlines depend on: the text, and the circle it's set along.
struct TextContourKey: Hashable {
    let text: SketchText
    let frame: [Double]

    init(text: SketchText, frame: TextOutline.Frame?) {
        self.text = text
        switch frame {
        case .line(let o, let a)?: self.frame = [0, o.x, o.y, a]
        case .circle(let c, let r, let a, let outside)?: self.frame = [1, c.x, c.y, r, a, outside ? 1 : 0]
        case nil: self.frame = []
        }
    }
}
