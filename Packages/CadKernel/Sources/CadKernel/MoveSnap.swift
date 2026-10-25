import Foundation

/// ROADMAP.md Phase U8 item 5 (UI design doc SS7: "handles snap to vertices,
/// edges, midpoints, centers and grid steps"): where a Move arrow drag along
/// one axis lands, given how far the finger has taken it.
public enum MoveSnap {
    public struct Result: Equatable, Sendable {
        /// The travel along the axis to apply.
        public let delta: Double
        /// The vertex or midpoint it lined up with; nil for a grid step or no snap.
        public let target: Point3?
        /// Which part of the moved body lined up: 0 its near side, 1 its
        /// middle, 2 its far side (along the axis).
        public let reference: Int?
    }

    /// The body (bounds `min`...`max` when the drag began) moved `raw` along
    /// `axis` (0/1/2): if its near side, middle or far side comes within
    /// `threshold` of a target's coordinate on that axis, the travel that
    /// lines them up exactly, nearest first; else, if its near side is within
    /// `threshold` of a multiple of `gridStep`, the travel that puts it there;
    /// else `raw`.
    public static func snap(raw: Double, axis: Int, min: Point3, max: Point3, targets: [Point3],
                            threshold: Double, gridStep: Double?) -> Result {
        func c(_ p: Point3) -> Double { [p.x, p.y, p.z][axis] }
        let refs = [c(min), (c(min) + c(max)) / 2, c(max)]
        var best: (delta: Double, distance: Double, target: Point3, reference: Int)?
        for target in targets {
            for (i, ref) in refs.enumerated() {
                let d = c(target) - ref
                let distance = abs(d - raw)
                if distance <= threshold, best == nil || distance < best!.distance - 1e-12 {
                    best = (d, distance, target, i)
                }
            }
        }
        if let best { return Result(delta: best.delta, target: best.target, reference: best.reference) }
        if let gridStep, gridStep > 0 {
            let grid = ((refs[0] + raw) / gridStep).rounded() * gridStep - refs[0]
            if abs(grid - raw) <= threshold { return Result(delta: grid, target: nil, reference: 0) }
        }
        return Result(delta: raw, target: nil, reference: nil)
    }
}
