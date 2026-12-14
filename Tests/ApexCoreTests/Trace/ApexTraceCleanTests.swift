import XCTest
@testable import ApexCore

/// The shape of a trace value: one field of one line, so nothing in it may break the line apart.
final class ApexTraceCleanTests: XCTestCase {

    func testSeparatorsAndWhitespaceBecomeUnderscores() {
        XCTAssertEqual(ApexTrace.clean("a|b"), "a_b")
        XCTAssertEqual(ApexTrace.clean("a=b"), "a_b")
        XCTAssertEqual(ApexTrace.clean("a b\tc\nd"), "a_b_c_d")
        XCTAssertEqual(ApexTrace.clean("read_0x12"), "read_0x12")
    }

    /// Scalar-wise: each of CR and LF becomes its own underscore, and a combining mark is kept as-is.
    func testCleanIsScalarWiseForLineEndingsAndCombiningMarks() {
        XCTAssertEqual(ApexTrace.clean("a\r\nb"), "a__b")
        XCTAssertEqual(ApexTrace.clean(" \u{0301}x"), "_\u{0301}x")
        XCTAssertEqual(ApexTrace.clean("a\u{0301}"), "a\u{0301}")
    }

    func testNothingAndEmptyReadAsADash() {
        XCTAssertEqual(ApexTrace.clean(nil), "-")
        XCTAssertEqual(ApexTrace.clean(""), "-")
    }

    func testBooleansAndNumbersReadPlainly() {
        XCTAssertEqual(ApexTrace.clean(true), "1")
        XCTAssertEqual(ApexTrace.clean(false), "0")
        XCTAssertEqual(ApexTrace.clean(42), "42")
    }

    /// Doses and rates to three decimals, always with a dot so the report needs no locale.
    func testDoublesReadToThreeDecimalsWithADot() {
        XCTAssertEqual(ApexTrace.clean(1.5), "1.500")
        XCTAssertEqual(ApexTrace.clean(0.0), "0.000")
        XCTAssertEqual(ApexTrace.clean(-2.25), "-2.250")
        XCTAssertEqual(ApexTrace.clean(1.23456), "1.235")
    }
}
