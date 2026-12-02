@testable import LauncherCore
import XCTest

final class CalculatorTests: XCTestCase {
    func testArithmetic() {
        XCTAssertEqual(Calculator.evaluate("2+3*4"), "14")
        XCTAssertEqual(Calculator.evaluate("(2+3)*4"), "20")
        XCTAssertEqual(Calculator.evaluate("10/4"), "2.5")
        XCTAssertEqual(Calculator.evaluate("2^3^2"), "512", "power is right-associative")
        XCTAssertEqual(Calculator.evaluate("-3^2"), "-9")
        XCTAssertEqual(Calculator.evaluate("7 % 3"), "1")
        XCTAssertEqual(Calculator.evaluate("6×7"), "42")
        XCTAssertEqual(Calculator.evaluate("1,000 * 3"), "3000")
        XCTAssertEqual(Calculator.evaluate("0.1+0.2"), "0.3")
    }

    func testFunctionsAndConstants() {
        XCTAssertEqual(Calculator.evaluate("sqrt(16)"), "4")
        XCTAssertEqual(Calculator.evaluate("=pi"), "3.1415926536")
        XCTAssertEqual(Calculator.evaluate("2*pi"), "6.2831853072")
        XCTAssertEqual(Calculator.evaluate("log(1000)"), "3")
        XCTAssertEqual(Calculator.evaluate("=42"), "42")
    }

    func testNotACalculation() {
        XCTAssertNil(Calculator.evaluate("todo"))
        XCTAssertNil(Calculator.evaluate("42"), "a bare number needs =")
        XCTAssertNil(Calculator.evaluate("co tod"))
        XCTAssertNil(Calculator.evaluate("2+"))
        XCTAssertNil(Calculator.evaluate("1/0"), "infinity is not shown")
        XCTAssertNil(Calculator.evaluate("github.com"))
        XCTAssertNil(Calculator.evaluate("-v"))
        XCTAssertNil(Calculator.evaluate("e-mail"))
    }
}
