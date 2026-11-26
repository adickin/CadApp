import Foundation

/// ROADMAP.md Phase U12 item 4 (UI design doc SS7: "handles snap to vertices,
/// edges, midpoints, centers and grid steps"): snapping for every drag glyph
/// -- extrude, push/pull, offset, sizes, radii -- where U8 only snapped the
/// Move arrows (`MoveSnap`).
///
/// A glyph sets one number. Its face (when it moves one) is the plane through
/// `anchor` square to `axis`, travelling `scale` mm along the axis per mm of
/// value (1, or 1/2 for a symmetric extrusion's far end). The value snaps
/// first to whatever lines that face up with other geometry -- a vertex or
/// edge midpoint's position along the axis -- and failing that to a round
/// number.
public enum GlyphSnap {
    public struct Result: Equatable, Sendable {
        public let value: Double
        /// The vertex or midpoint the face lined up with; nil for a round number or no snap.
        public let target: Point3?
    }

    /// The round-number step for a drag at `pointsPerMM`: the smallest of
    /// `unit`'s round steps (0.1 ... 100 mm, or 1/32 ... 12 in) that spans at
    /// least `minPoints` on screen. In millimetres either way.
    public static func step(pointsPerMM: Double, minPoints: Double = 18, unit: LengthUnit = .millimetres) -> Double {
        let steps = unit.roundSteps
        return steps.first { $0 * pointsPerMM >= minPoints } ?? steps.last!
    }

    /// `raw` snapped. `start` is the value when the drag began, `anchor` a
    /// point on the face then; `targets` empty (or `axis` nil) snaps to round
    /// numbers only. `threshold` is in value units (mm).
    public static func snap(raw: Double, start: Double, anchor: Point3?, axis: Vector3?, scale: Double = 1,
                            targets: [Point3], threshold: Double, step: Double?) -> Result {
        if let anchor, let axis, scale != 0 {
            let u = axis.normalized
            var best: (value: Double, distance: Double, target: Point3)?
            for target in targets {
                let dx: Double = (target.x - anchor.x) * u.x
                let dy: Double = (target.y - anchor.y) * u.y
                let dz: Double = (target.z - anchor.z) * u.z
                let along = dx + dy + dz
                let value = start + along / scale
                let distance = abs(value - raw)
                if distance <= threshold, best == nil || distance < best!.distance - 1e-12 {
                    best = (value, distance, target)
                }
            }
            if let best { return Result(value: best.value, target: best.target) }
        }
        if let step, step > 0 {
            let rounded = (raw / step).rounded() * step
            if abs(rounded - raw) <= threshold { return Result(value: rounded, target: nil) }
        }
        return Result(value: raw, target: nil)
    }
}
