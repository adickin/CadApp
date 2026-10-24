import XCTest
@testable import CadKernel

/// ROADMAP.md Phase U3: number fields accept arithmetic and units.
final class ExpressionEvaluatorTests: XCTestCase {
    private func eval(_ s: String) throws -> Double { try ExpressionEvaluator.evaluate(s) }

    func testTheDocsExamples() throws {
        XCTAssertEqual(try eval("25+3.5"), 28.5, accuracy: 1e-12)
        XCTAssertEqual(try eval("40/2"), 20, accuracy: 1e-12)
    }

    func testPrecedenceBracketsAndSigns() throws {
        XCTAssertEqual(try eval("2 + 3 * 4"), 14, accuracy: 1e-12)
        XCTAssertEqual(try eval("(2 + 3) * 4"), 20, accuracy: 1e-12)
        XCTAssertEqual(try eval("-5 + 2"), -3, accuracy: 1e-12)
        XCTAssertEqual(try eval("10 - -2"), 12, accuracy: 1e-12)
        XCTAssertEqual(try eval("12 × 2 ÷ 3"), 8, accuracy: 1e-12)
        XCTAssertEqual(try eval("8 − 3"), 5, accuracy: 1e-12, "the numpad's minus sign")
        XCTAssertEqual(try eval(".5"), 0.5, accuracy: 1e-12)
        XCTAssertEqual(try eval("2,5"), 2.5, accuracy: 1e-12, "a decimal comma")
    }

    func testUnitsConvertToMillimetres() throws {
        XCTAssertEqual(try eval("2cm"), 20, accuracy: 1e-12)
        XCTAssertEqual(try eval("1 in"), 25.4, accuracy: 1e-12)
        XCTAssertEqual(try eval("1\""), 25.4, accuracy: 1e-12)
        XCTAssertEqual(try eval("0.1m"), 100, accuracy: 1e-9)
        XCTAssertEqual(try eval("1ft"), 304.8, accuracy: 1e-9)
        XCTAssertEqual(try eval("10mm + 1cm"), 20, accuracy: 1e-12)
        XCTAssertEqual(try eval("(1 + 1)in"), 50.8, accuracy: 1e-12)
        XCTAssertEqual(try eval("3 MM"), 3, accuracy: 1e-12)
    }

    func testBadInputExplainsItself() {
        XCTAssertThrowsError(try eval("")) { XCTAssertEqual($0 as? ExpressionEvaluator.Failure, .init(message: "Expected a number")) }
        XCTAssertThrowsError(try eval("4 /"))
        XCTAssertThrowsError(try eval("(4 + 2"))
        XCTAssertThrowsError(try eval("4 / 0")) { XCTAssertEqual(($0 as? ExpressionEvaluator.Failure)?.message, "Division by zero") }
        XCTAssertThrowsError(try eval("4 apples"))
        XCTAssertThrowsError(try eval("1.2.3"))
        XCTAssertNil(ExpressionEvaluator.value(of: "abc"))
    }
}
