import Foundation

extension UUID {
    /// The order `uuidString < other.uuidString` gives -- the bytes big-endian
    /// are the hex digits in order -- without making two strings per
    /// comparison (HANDOFF 6.2.2: ~103 µs to sort a sketch's 60 constraints,
    /// on every layout). Ids are sorted for a stable order (files, glyph
    /// layout, solving), so it must stay exactly the string order.
    public func isOrdered(before other: UUID) -> Bool {
        withUnsafeBytes(of: uuid) { a in
            withUnsafeBytes(of: other.uuid) { b in memcmp(a.baseAddress!, b.baseAddress!, 16) < 0 }
        }
    }
}
