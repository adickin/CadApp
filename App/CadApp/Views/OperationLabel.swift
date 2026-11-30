import CadKernel

/// One line naming a step, for the History list and the panels.
enum OperationLabel {
    /// A length as History shows it: millimetres as they always read
    /// ("5.0"), inches converted (round 3's unit setting).
    private static func len(_ mm: Double) -> String {
        let unit = LengthUnit.current
        return unit == .millimetres ? "\(mm)" : unit.format(mm) + " in"
    }

    private static func whole(_ mm: Double) -> String {
        let unit = LengthUnit.current
        return unit == .millimetres ? "\(Int(mm))" : unit.format(mm, decimals: 2)
    }

    static func text(for operation: CadKernel.Operation) -> String {
        switch operation {
        case .box(_, let size, _):
            return "Box \(whole(size.x))\u{00D7}\(whole(size.y))\u{00D7}\(whole(size.z))"
        case .cylinder(_, _, let radius, let height):
            return "Cylinder ⌀\(len(radius * 2)) h=\(len(height))"
        case .extrude(_, let region, let distance, _):
            return region == nil ? "Extrude \(len(distance))" : "Extrude face, \(len(distance))"
        case .revolve(_, _, _, let angle):
            return "Revolve \(angle)\u{00B0}"
        case .boolean(let op, _, _):
            return "Boolean \(op)"
        case .fillet(_, let radius):
            return "Fillet r=\(len(radius))"
        case .chamfer(_, let distance, _):
            return "Chamfer d=\(len(distance))"
        case .transform(_, let matrix):
            // A Move may turn the body too since U8.
            return matrix.pureTranslation != nil ? "Move" : matrix.isRigid ? "Move and turn" : "Transform"
        case .pushPull(_, _, _, let distance):
            return distance >= 0 ? "Push face \(len(distance))" : "Pull face \(len(-distance))"
        case .mirror(_, _, _, let keep, _):
            return keep ? "Mirror (joined)" : "Mirror"
        case .pattern(_, let spec):
            switch spec {
            case .linear(_, let spacing, let n): return "Pattern \(n) × \(len(spacing))"
            case .circular(_, _, let n, let angle, _): return "Circular pattern \(n) over \(angle)\u{00B0}"
            }
        case .shell(_, _, let t):
            return "Shell \(len(t))"
        case .offsetFace(_, _, _, let d):
            return "Offset face \(len(d))"
        case .replaceFace:
            return "Replace face"
        case .split:
            return "Split"
        case .hole(_, _, _, let spec):
            let kind = spec.head == .plain ? "Hole" : spec.head == .counterbore ? "Counterbored hole" : "Countersunk hole"
            return "\(kind) ⌀\(len(spec.diameter))" + (spec.depth > 0 ? " × \(len(spec.depth))" : " through")
        }
    }


    static func isSketchBased(_ operation: CadKernel.Operation) -> Bool {
        switch operation {
        case .extrude, .revolve: return true
        default: return false
        }
    }
}
