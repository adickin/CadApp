import Foundation

/// ROADMAP.md U13 round 3: the unit lengths are shown and typed in -- one
/// setting for the whole app (Adam: "units should be a global setting"),
/// where U3's numpad took "cm" / "in" per number. The document always
/// stores millimetres; this only converts at the edges.
public enum LengthUnit: String, CaseIterable, Codable, Sendable {
    case millimetres = "mm"
    case inches = "in"

    /// The setting's UserDefaults key.
    public static let defaultsKey = "lengthUnit"

    /// The app's setting (millimetres until changed).
    public static var current: LengthUnit {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(LengthUnit.init(rawValue:)) ?? .millimetres
    }

    public var symbol: String { rawValue }

    public var title: String {
        switch self {
        case .millimetres: return "Millimetres"
        case .inches: return "Inches"
        }
    }

    /// Millimetres in one of this unit.
    public var millimetres: Double {
        switch self {
        case .millimetres: return 1
        case .inches: return 25.4
        }
    }

    public func fromMM(_ mm: Double) -> Double { mm / millimetres }
    public func toMM(_ value: Double) -> Double { value * millimetres }

    /// How many decimals a length reads well at: a tenth of a millimetre, a
    /// thousandth of an inch.
    public var displayDecimals: Int { self == .millimetres ? 1 : 3 }

    /// `mm` in this unit, trailing zeros dropped ("12.5", "0.492").
    public func format(_ mm: Double, decimals: Int? = nil) -> String {
        let value = fromMM(mm)
        guard value.isFinite else { return "--" }
        var s = String(format: "%.\(decimals ?? displayDecimals)f", value)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s == "-0" ? "0" : s
    }

    /// `mm` in this unit at the unit's fixed decimals ("12.5", "0.492") --
    /// for readouts, which shouldn't jump about as they change.
    public func formatFixed(_ mm: Double) -> String {
        let s = String(format: "%.\(displayDecimals)f", fromMM(mm))
        return s.hasPrefix("-") && Double(s) == 0 ? String(s.dropFirst()) : s
    }

    /// Round steps for snapping and the grid, in millimetres: 0.1 ... 100 mm,
    /// or 1/32 ... 12 inches.
    public var roundSteps: [Double] {
        switch self {
        case .millimetres: return [0.1, 0.5, 1, 5, 10, 50, 100]
        case .inches:
            let inches: [Double] = [0.03125, 0.0625, 0.125, 0.25, 0.5, 1, 2, 6, 12]
            return inches.map { $0 * 25.4 }
        }
    }

    /// The grid's major lines for a minor step, in millimetres.
    public func majorStep(forMinor minor: Double) -> Double {
        self == .millimetres ? minor * 10 : minor * 4
    }
}
