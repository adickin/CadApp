import Foundation
import CoreText
import CoreGraphics
import COCCTBridge

/// ROADMAP.md U13: a `SketchText`'s letters as closed outlines in sketch
/// coordinates, from the font's own glyph shapes (CoreText -- on macOS for
/// the headless tests, iOS for the app). Curves are flattened to short
/// lines; each letter is one or more faces, each an outline with its holes
/// ("O" is one face with one hole, "i" two faces).
public enum TextOutline {
    /// A clean, heavy sans: letters wide enough to extrude well.
    public static let defaultFontName = "HelveticaNeue-Bold"

    public struct Face: Equatable, Sendable {
        public var outer: [Point2]
        public var holes: [[Point2]]
    }

    /// The circle a text along a circle sits on, from the solved sketch.
    public typealias Circle = (center: Point2, radius: Double)

    /// Every closed outline of `text`, in sketch coordinates; nil `circle`
    /// for a text set along one that's gone.
    public static func contours(of text: SketchText, circle: Circle?) -> [[Point2]] {
        guard !text.string.isEmpty, text.height > 0 else { return [] }
        let font = font(named: text.fontName, capHeight: text.height)
        let attributed = NSAttributedString(string: text.string,
                                            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(attributed)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        // Curves split into steps about a twentieth of the cap height long.
        let steps = 8

        var result: [[Point2]] = []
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
                let place = placement(for: text.placement, circle: circle, along: middle, height: text.height)
                guard let place else { return [] }
                for contour in flatten(path, steps: steps) {
                    result.append(contour.map { p in place(Point2(x: p.x - advance / 2, y: p.y)) })
                }
            }
        }
        return result
    }

    /// The letters as faces: each outline with the holes inside it, by
    /// nesting depth -- an outline inside an even number of others is a
    /// face's outer edge, inside an odd number a hole.
    public static func faces(of text: SketchText, circle: Circle?) -> [Face] {
        faces(from: contours(of: text, circle: circle))
    }

    static func faces(from contours: [[Point2]]) -> [Face] {
        let usable = contours.filter { $0.count >= 3 }
        func inside(_ a: Int, _ b: Int) -> Bool { contains(point: usable[a][0], polygon: usable[b]) }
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

    /// The circle or arc a text along one sits on, as solved now; nil for
    /// straight text, or when the entity is gone.
    public static func circle(for text: SketchText, in sketch: Sketch, solved: SolvedSketch) -> Circle? {
        guard case .alongCircle(let id, _, _) = text.placement else { return nil }
        switch sketch.entities[id] {
        case .circle(let center, _)?, .arc(let center, _, _, _)?:
            guard let c = solved.points[center], let r = solved.radii[id] else { return nil }
            return (c, r)
        default:
            return nil
        }
    }

    /// Whether any outline of `text` contains `point` -- a tap on it.
    public static func hit(_ point: Point2, text: SketchText, circle: Circle?) -> Bool {
        faces(of: text, circle: circle).contains { face in
            contains(point: point, polygon: face.outer) && !face.holes.contains { contains(point: point, polygon: $0) }
        }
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
    /// the line from the text's middle) lands in the sketch.
    private static func placement(for placement: SketchText.Placement, circle: Circle?, along: Double,
                                  height: Double) -> ((Point2) -> Point2)? {
        switch placement {
        case .straight(let origin, let angle):
            let c = cos(angle), s = sin(angle)
            return { p in
                let x = p.x + along
                return Point2(x: origin.x + x * c - p.y * s, y: origin.y + x * s + p.y * c)
            }
        case .alongCircle(_, let centerAngle, let outside):
            guard let circle, circle.radius > 0 else { return nil }
            // A little clear of the circle either way.
            let gap = height * 0.25
            let baseline = outside ? circle.radius + gap : max(circle.radius - gap - height, height * 0.1)
            // Clockwise along the baseline, so it reads left to right across the top.
            let theta = centerAngle - along / baseline
            let radial = Point2(x: cos(theta), y: sin(theta))
            let tangent = Point2(x: sin(theta), y: -cos(theta))
            return { p in
                let r = baseline + p.y
                // Turned with the glyph: its x runs along the tangent at its
                // own middle, its y out along the radius.
                return Point2(x: circle.center.x + radial.x * r + tangent.x * p.x,
                              y: circle.center.y + radial.y * r + tangent.y * p.x)
            }
        }
    }

    /// A glyph path's closed contours as points (font units are points here,
    /// the font being sized in mm).
    private static func flatten(_ path: CGPath, steps: Int) -> [[Point2]] {
        var contours: [[Point2]] = []
        var current: [Point2] = []
        var last = CGPoint.zero
        func add(_ p: CGPoint) { current.append(Point2(x: Double(p.x), y: Double(p.y))); last = p }
        func finish() {
            if current.count >= 3 { contours.append(current) }
            current = []
        }
        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint:
                finish()
                add(e.points[0])
            case .addLineToPoint:
                add(e.points[0])
            case .addQuadCurveToPoint:
                let p0 = last, c = e.points[0], p1 = e.points[1]
                for k in 1...steps {
                    let t = CGFloat(k) / CGFloat(steps), u = 1 - t
                    add(CGPoint(x: u * u * p0.x + 2 * u * t * c.x + t * t * p1.x,
                                y: u * u * p0.y + 2 * u * t * c.y + t * t * p1.y))
                }
            case .addCurveToPoint:
                let p0 = last, c1 = e.points[0], c2 = e.points[1], p1 = e.points[2]
                for k in 1...steps {
                    let t = CGFloat(k) / CGFloat(steps), u = 1 - t
                    let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                    add(CGPoint(x: a * p0.x + b * c1.x + c * c2.x + d * p1.x,
                                y: a * p0.y + b * c1.y + c * c2.y + d * p1.y))
                }
            case .closeSubpath:
                finish()
            @unknown default:
                break
            }
        }
        finish()
        // A closing point repeating the first is dropped: loops are implicit.
        return contours.map { c in
            guard let first = c.first, let lastPoint = c.last, c.count > 3,
                  abs(first.x - lastPoint.x) < 1e-9, abs(first.y - lastPoint.y) < 1e-9 else { return c }
            return Array(c.dropLast())
        }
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
    /// Planar faces (z = 0) from `TextOutline` faces -- holes and all -- as
    /// one shape: a face, or a compound of them (ROADMAP.md U13).
    public static func faces(from faces: [TextOutline.Face]) throws -> Shape {
        var xy: [Double] = []
        var loopCounts: [UInt32] = []
        var perFace: [UInt32] = []
        for face in faces {
            for loop in [face.outer] + face.holes {
                for p in loop { xy += [p.x, p.y] }
                loopCounts.append(UInt32(loop.count))
            }
            perFace.append(UInt32(1 + face.holes.count))
        }
        guard !perFace.isEmpty else { throw KernelError(message: "the text has no letters to make faces from") }
        var outHandle: OpaquePointer?
        let result = xy.withUnsafeBufferPointer { xyBuffer in
            loopCounts.withUnsafeBufferPointer { loops in
                perFace.withUnsafeBufferPointer { faceBuffer in
                    k_make_faces_from_polygons(xyBuffer.baseAddress, loops.baseAddress, UInt32(loops.count),
                                               faceBuffer.baseAddress, UInt32(faceBuffer.count), &outHandle)
                }
            }
        }
        try check(result)
        guard let outHandle else { throw KernelError(message: "k_make_faces_from_polygons returned no shape") }
        return Shape(handle: outHandle)
    }
}
