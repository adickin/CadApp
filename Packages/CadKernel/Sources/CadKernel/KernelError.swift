import COCCTBridge

/// Thrown by the Swift-facing kernel wrappers when a KResult comes back
/// !ok. Carries the heuristic diagnostic string the bridge produced --
/// eventually the seed of the failure UX in cad-app-design.md SS8, though
/// Phase 1 just surfaces it as-is.
public struct KernelError: Error, CustomStringConvertible {
    public let message: String
    public var description: String { message }
}

/// `KResult.errorMessage` is a fixed-size C char array (`char[256]`), which
/// Swift imports as an unnamed tuple -- there's no type to spell out, so
/// this stays generic and lets inference handle it.
func check(_ result: KResult) throws {
    if result.ok {
        return
    }
    var copy = result
    let message = withUnsafeBytes(of: &copy.errorMessage) { raw -> String in
        raw.bindMemory(to: CChar.self).baseAddress.map { String(cString: $0) } ?? "(no message)"
    }
    throw KernelError(message: message)
}
