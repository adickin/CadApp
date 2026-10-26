import CadKernel

/// One line naming a step, for the History list and the panels.
enum OperationLabel {
    static func text(for operation: CadKernel.Operation) -> String {
        switch operation {
        case .box(_, let size, _):
            return "Box \(Int(size.x))\u{00D7}\(Int(size.y))\u{00D7}\(Int(size.z))"
        case .cylinder(_, _, let radius, let height):
            return "Cylinder r=\(radius) h=\(height)"
        case .extrude(_, let region, let distance, _):
            return region == nil ? "Extrude \(distance)" : "Extrude face, \(distance)"
        case .revolve(_, _, _, let angle):
            return "Revolve \(angle)\u{00B0}"
        case .boolean(let op, _, _):
            return "Boolean \(op)"
        case .fillet(_, let radius):
            return "Fillet r=\(radius)"
        case .chamfer(_, let distance, _):
            return "Chamfer d=\(distance)"
        case .transform(_, let matrix):
            // A Move may turn the body too since U8.
            return matrix.pureTranslation != nil ? "Move" : matrix.isRigid ? "Move and turn" : "Transform"
        case .pushPull(_, _, _, let distance):
            return distance >= 0 ? "Push face \(distance)" : "Pull face \(-distance)"
        case .mirror(_, _, _, let keep, _):
            return keep ? "Mirror (joined)" : "Mirror"
        case .pattern(_, let spec):
            switch spec {
            case .linear(_, let spacing, let n): return "Pattern \(n) × \(spacing)"
            case .circular(_, _, let n, let angle, _): return "Circular pattern \(n) over \(angle)\u{00B0}"
            }
        case .shell(_, _, let t):
            return "Shell \(t)"
        case .offsetFace(_, _, _, let d):
            return "Offset face \(d)"
        case .replaceFace:
            return "Replace face"
        }
    }


    static func isSketchBased(_ operation: CadKernel.Operation) -> Bool {
        switch operation {
        case .extrude, .revolve: return true
        default: return false
        }
    }
}
