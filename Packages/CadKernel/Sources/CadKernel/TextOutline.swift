import Foundation
import CoreText
import CoreGraphics
import COCCTBridge

/// ROADMAP.md U13: a `SketchText`'s letters as closed outlines in sketch
/// coordinates, from the font's own glyph shapes (CoreText -- on macOS for
/// the headless tests, iOS for the app). Each letter is one or more faces,
/// each an outline with its holes ("O" is one face with one hole, "i" two).
///
/// Round 3: the outlines keep the font's own lines and Bézier curves, and the
/// kernel builds them as exact curves -- round 2 flattened every curve into
/// eight lines, so a word was thousands of edges and every boolean on it
/// slow. Flattening is now only for drawing and hit testing. Each glyph's
/// placement is a rotation and a move (along a circle too: each glyph turns
/// about its own middle), so mapping the control points is exact.
public enum TextOutline {
    /// A clean, heavy sans: letters wide enough to extrude well.
    public static let defaultFontName = "HelveticaNeue-Bold"

    /// One piece of an outline, sketch coordinates.
    public enum Segment: Equatable, Sendable {
        case line(Point2, Point2)
        case quad(Point2, Point2, Point2)
        case cubic(Point2, Point2, Point2, Point2)

        var start: Point2 {
            switch self {
            case .line(let a, _), .quad(let a, _, _), .cubic(let a, _, _, _): return a
            }
        }

        func mapped(_ f: (Point2) -> Point2) -> Segment {
            switch self {
            case .line(let a, let b): return .line(f(a), f(b))
            case .quad(let a, let c, let b): return .quad(f(a), f(c), f(b))
            case .cubic(let a, let c1, let c2, let b): return .cubic(f(a), f(c1), f(c2), f(b))
            }
        }

        /// Points along it, start excluded, end included.
        func flattened(steps: Int) -> [Point2] {
            switch self {
            case .line(_, let b):
                return [b]
            case .quad(let a, let c, let b):
                return (1...steps).map { k in
                    let t = Double(k) / Double(steps), u = 1 - t
                    return Point2(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x,
                                  y: u * u * a.y + 2 * u * t * c.y + t * t * b.y)
                }
            case .cubic(let a, let c1, let c2, let b):
                return (1...steps).map { k in
                    let t = Double(k) / Double(steps), u = 1 - t
                    let w0 = u * u * u, w1 = 3 * u * u * t, w2 = 3 * u * t * t, w3 = t * t * t
                    return Point2(x: w0 * a.x + w1 * c1.x + w2 * c2.x + w3 * b.x,
                                  y: w0 * a.y + w1 * c1.y + w2 * c2.y + w3 * b.y)
                }
            }
        }
    }

    public typealias Loop = [Segment]

    public struct Face: Equatable, Sendable {
        public var outer: Loop
        public var holes: [Loop]

        public var outerPolygon: [Point2] { TextOutline.polygon(outer) }
        public var holePolygons: [[Point2]] { holes.map(TextOutline.polygon) }
    }

    /// Where a text sits, solved: along a line, or round a circle.
    public enum Frame: Equatable, Sendable {
        /// The baseline's middle at `origin`, turned `angle` radians.
        case line(origin: Point2, angle: Double)
        case circle(center: Point2, radius: Double, centerAngle: Double, outside: Bool)
    }

    /// The circle a text along a circle sits on, from the solved sketch.
    public typealias Circle = (center: Point2, radius: Double)

    /// `text`'s frame against the sketch as solved; nil when what it hangs
    /// off (its point, its circle) is gone.
    public static func frame(for text: SketchText, in sketch: Sketch, solved: SolvedSketch) -> Frame? {
        switch text.placement {
        case .straight(let origin, let angle):
            return .line(origin: origin, angle: angle)
        case .atPoint(let point, let angle):
            guard let p = solved.points[point] ?? sketch.points[point] else { return nil }
            // With a box, the text turns as its box does (a slant isn't
            // held, so the solver may turn it a little).
            if let box = text.box, let a = solved.points[box.corners[0]], let b = solved.points[box.corners[1]],
               a.distance(to: b) > 1e-9 {
                return .line(origin: p, angle: atan2(b.y - a.y, b.x - a.x))
            }
            return .line(origin: p, angle: angle)
        case .alongCircle(let id, let centerAngle, let outside):
            switch sketch.entities[id] {
            case .circle(let center, _)?, .arc(let center, _, _, _)?:
                guard let c = solved.points[center], let r = solved.radii[id] else { return nil }
                return .circle(center: c, radius: r, centerAngle: centerAngle, outside: outside)
            default:
                return nil
            }
        }
    }

    /// The circle or arc a text along one sits on, as solved now.
    public static func circle(for text: SketchText, in sketch: Sketch, solved: SolvedSketch) -> Circle? {
        if case .circle(let c, let r, _, _)? = frame(for: text, in: sketch, solved: solved) { return (c, r) }
        return nil
    }

    // MARK: - Outlines

    /// Every closed outline of `text` in `frame`, exact.
    public static func loops(of text: SketchText, frame: Frame?) -> [Loop] {
        guard let frame, !text.string.isEmpty, text.height > 0 else { return [] }
        let font = font(named: text.fontName, capHeight: text.height)
        let attributed = NSAttributedString(string: text.string,
                                            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(attributed)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)

        var result: [Loop] = []
        for run in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let runFont = runFont(run) ?? font
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var advances = [CGSize](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            CTRunGetAdvances(run, CFRange(location: 0, length: count), &advances)
            for i in 0..<count {
                guard let path = CTFontCreatePathForGlyph(runFont, glyphs[i], nil) else { continue } // a space
                let advance = Double(advances[i].width)
                // The glyph's own frame: x across from the middle of its
                // advance, y up from the baseline.
                let middle = Double(positions[i].x) + advance / 2 - width / 2
                let place = placement(frame, along: middle, height: text.height)
                for loop in segments(of: path) {
                    result.append(loop.map { $0.mapped { p in place(Point2(x: p.x - advance / 2, y: p.y)) } })
                }
            }
        }
        return result
    }

    /// Flattened outlines, for drawing and hit testing.
    public static func contours(of text: SketchText, frame: Frame?) -> [[Point2]] {
        loops(of: text, frame: frame).map(polygon)
    }

    /// Round 2's API, for straight text and text along a given circle.
    public static func contours(of text: SketchText, circle: Circle?) -> [[Point2]] {
        contours(of: text, frame: legacyFrame(text, circle: circle))
    }

    /// The letters as faces: each outline with the holes inside it, by
    /// nesting depth -- an outline inside an even number of others is a
    /// face's outer edge, inside an odd number a hole.
    public static func faces(of text: SketchText, frame: Frame?) -> [Face] {
        faces(from: loops(of: text, frame: frame))
    }

    public static func faces(of text: SketchText, circle: Circle?) -> [Face] {
        faces(of: text, frame: legacyFrame(text, circle: circle))
    }

    static func faces(from loops: [Loop]) -> [Face] {
        let usable = loops.filter { !$0.isEmpty }
        let polygons = usable.map(polygon)
        func inside(_ a: Int, _ b: Int) -> Bool { contains(point: polygons[a][0], polygon: polygons[b]) }
        let depth = usable.indices.map { i in usable.indices.filter { $0 != i && inside(i, $0) }.count }
        var faces: [Int: Face] = [:]
        for i in usable.indices where depth[i] % 2 == 0 {
            faces[i] = Face(outer: usable[i], holes: [])
        }
        for i in usable.indices where depth[i] % 2 == 1 {
            // The tightest outer edge around it: the one exactly one level up.
            if let owner = usable.indices.first(where: { depth[$0] == depth[i] - 1 && inside(i, $0) }) {
                faces[owner]?.holes.append(usable[i])
            }
        }
        return faces.keys.sorted().compactMap { faces[$0] }
    }

    /// Whether any outline of `text` contains `point` -- a tap on it.
    public static func hit(_ point: Point2, text: SketchText, frame: Frame?) -> Bool {
        faces(of: text, frame: frame).contains { face in
            contains(point: point, polygon: face.outerPolygon) && !face.holePolygons.contains { contains(point: point, polygon: $0) }
        }
    }

    public static func hit(_ point: Point2, text: SketchText, circle: Circle?) -> Bool {
        hit(point, text: text, frame: legacyFrame(text, circle: circle))
    }

    /// Fonts a text can use: one face per family, by PostScript name, sorted
    /// by family -- what the font picker lists.
    public static func availableFonts() -> [(family: String, postScriptName: String)] {
        let names = (CTFontManagerCopyAvailableFontFamilyNames() as? [String]) ?? []
        return names.compactMap { family -> (String, String)? in
            guard !family.hasPrefix(".") else { return nil }
            let font = CTFontCreateWithName(family as CFString, 12, nil)
            let name = CTFontCopyPostScriptName(font) as String
            return (family, name)
        }
        .sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
    }

    // MARK: - Internals

    private static func legacyFrame(_ text: SketchText, circle: Circle?) -> Frame? {
        switch text.placement {
        case .straight(let origin, let angle): return .line(origin: origin, angle: angle)
        case .atPoint: return nil
        case .alongCircle(_, let centerAngle, let outside):
            return circle.map { .circle(center: $0.center, radius: $0.radius, centerAngle: centerAngle, outside: outside) }
        }
    }

    /// A loop's points: curves in eight steps -- plenty to draw and to tap.
    static func polygon(_ loop: Loop) -> [Point2] {
        guard let first = loop.first?.start else { return [] }
        var points = [first]
        for segment in loop { points += segment.flattened(steps: 8) }
        if let last = points.last, points.count > 3, last.distance(to: first) < 1e-9 { points.removeLast() }
        return points
    }

    private static func font(named name: String, capHeight: Double) -> CTFont {
        let probe = CTFontCreateWithName(name as CFString, 100, nil)
        let cap = Double(CTFontGetCapHeight(probe))
        let size = cap > 0 ? 100 * capHeight / cap : capHeight * 1.4
        return CTFontCreateWithName(name as CFString, CGFloat(size), nil)
    }

    private static func runFont(_ run: CTRun) -> CTFont? {
        let attributes = CTRunGetAttributes(run) as NSDictionary
        guard let value = attributes[kCTFontAttributeName as String] else { return nil }
        return (value as! CTFont)
    }

    /// Where a point of the glyph whose advance middle is `along` (mm along
    /// the line from the text's middle) lands in the sketch. A rotation and
    /// a move -- so it maps Bézier control points exactly.
    private static func placement(_ frame: Frame, along: Double, height: Double) -> (Point2) -> Point2 {
        switch frame {
        case .line(let origin, let angle):
            let c = cos(angle), s = sin(angle)
            return { p in
                let x = p.x + along
                return Point2(x: origin.x + x * c - p.y * s, y: origin.y + x * s + p.y * c)
            }
        case .circle(let center, let radius, let centerAngle, let outside):
            // A little clear of the circle either way.
            let gap = height * 0.25
            let baseline = outside ? radius + gap : max(radius - gap - height, height * 0.1)
            // Clockwise along the baseline, so it reads left to right across the top.
            let theta = centerAngle - along / baseline
            let radial = Point2(x: cos(theta), y: sin(theta))
            let tangent = Point2(x: sin(theta), y: -cos(theta))
            return { p in
                let r = baseline + p.y
                return Point2(x: center.x + radial.x * r + tangent.x * p.x,
                              y: center.y + radial.y * r + tangent.y * p.x)
            }
        }
    }

    /// A glyph path's closed loops, exact (font units are points here, the
    /// font being sized in mm). Zero-length pieces are dropped; an open
    /// loop is closed with a line.
    private static func segments(of path: CGPath) -> [Loop] {
        var loops: [Loop] = []
        var current: Loop = []
        var start = Point2.zero, last = Point2.zero
        func p(_ c: CGPoint) -> Point2 { Point2(x: Double(c.x), y: Double(c.y)) }
        func finish() {
            if last.distance(to: start) > 1e-9, !current.isEmpty { current.append(.line(last, start)) }
            if !current.isEmpty { loops.append(current) }
            current = []
        }
        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint:
                finish()
                start = p(e.points[0]); last = start
            case .addLineToPoint:
                let b = p(e.points[0])
                if b.distance(to: last) > 1e-9 { current.append(.line(last, b)) }
                last = b
            case .addQuadCurveToPoint:
                let c = p(e.points[0]), b = p(e.points[1])
                current.append(.quad(last, c, b)); last = b
            case .addCurveToPoint:
                let c1 = p(e.points[0]), c2 = p(e.points[1]), b = p(e.points[2])
                current.append(.cubic(last, c1, c2, b)); last = b
            case .closeSubpath:
                finish()
                last = start
            @unknown default:
                break
            }
        }
        finish()
        return loops
    }

    static func contains(point: Point2, polygon: [Point2]) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > point.y) != (b.y > point.y),
               point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x {
                inside.toggle()
            }
            j = i
        }
        return inside
    }
}

extension Shape {
    /// Planar faces (z = 0) from `TextOutline` faces -- exact lines and
    /// Bézier curves, holes and all -- as one shape: a face, or a compound
    /// of them (ROADMAP.md U13).
    public static func faces(from faces: [TextOutline.Face]) throws -> Shape {
        var segments: [KCurveSegment] = []
        var perLoop: [UInt32] = []
        var perFace: [UInt32] = []
        func k(_ s: TextOutline.Segment) -> KCurveSegment {
            var out = KCurveSegment()
            let pts: [Point2]
            switch s {
            case .line(let a, let b): out.kind = K_CURVE_LINE; pts = [a, b]
            case .quad(let a, let c, let b): out.kind = K_CURVE_QUAD; pts = [a, c, b]
            case .cubic(let a, let c1, let c2, let b): out.kind = K_CURVE_CUBIC; pts = [a, c1, c2, b]
            }
            withUnsafeMutableBytes(of: &out.p) { raw in
                let buffer = raw.bindMemory(to: Double.self)
                for (i, q) in pts.enumerated() {
                    buffer[2 * i] = q.x
                    buffer[2 * i + 1] = q.y
                }
            }
            return out
        }
        for face in faces {
            for loop in [face.outer] + face.holes {
                segments += loop.map(k)
                perLoop.append(UInt32(loop.count))
            }
            perFace.append(UInt32(1 + face.holes.count))
        }
        guard !perFace.isEmpty else { throw KernelError(message: "the text has no letters to make faces from") }
        var outHandle: OpaquePointer?
        let result = segments.withUnsafeBufferPointer { segs in
            perLoop.withUnsafeBufferPointer { loops in
                perFace.withUnsafeBufferPointer { faceBuffer in
                    k_make_faces_from_curves(segs.baseAddress, loops.baseAddress, UInt32(loops.count),
                                             faceBuffer.baseAddress, UInt32(faceBuffer.count), &outHandle)
                }
            }
        }
        try check(result)
        guard let outHandle else { throw KernelError(message: "k_make_faces_from_curves returned no shape") }
        return Shape(handle: outHandle)
    }
}
