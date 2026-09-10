import XCTest
import AccountTrayCore
@testable import AccountTray

/// `Tray.money` feeds a monospaced money column, so it is grouped but pinned to en_US_POSIX
/// rather than localised: a decimal separator that moves with the region would make the same
/// account read differently on two machines, and these expectations pass or fail by locale.
@MainActor
final class TrayMoneyTests: XCTestCase {
    func testGroupsThousands() {
        XCTAssertEqual(Tray.money(1234.56, "USD"), "$1,234.56")
        XCTAssertEqual(Tray.money(10_000 as Double, "USD"), "$10,000.00")
        XCTAssertEqual(Tray.money(9_999_999.99, "USD"), "$9,999,999.99")
    }

    /// Everything under a thousand reads exactly as it did before grouping was added — the whole
    /// existing popover corpus lives here.
    func testShortAmountsAreUnchanged() {
        XCTAssertEqual(Tray.money(0 as Double, "USD"), "$0.00")
        XCTAssertEqual(Tray.money(3.2, "USD"), "$3.20")
        XCTAssertEqual(Tray.money(95.5, "USD"), "$95.50")
        XCTAssertEqual(Tray.money(999.99, "USD"), "$999.99")
    }

    func testKeepsTheCurrencySymbolTable() {
        XCTAssertEqual(Tray.money(1500 as Double, "CNY"), "¥1,500.00")
        XCTAssertEqual(Tray.money(1500 as Double, "EUR"), "€1,500.00")
        XCTAssertEqual(Tray.money(1500 as Double, "XYZ"), "XYZ 1,500.00")
    }

    /// The `Decimal` overload formats the decimal itself. `0.1 + 0.2` as a Decimal is exactly 0.30;
    /// routing it through `Double` was how exactness parsed with `Decimal(string:)` got lost again.
    func testDecimalIsFormattedFromTheDecimal() {
        XCTAssertEqual(Tray.money(Decimal(string: "1234.56")!, "USD"), "$1,234.56")
        XCTAssertEqual(Tray.money(Decimal(string: "0.1")! + Decimal(string: "0.2")!, "USD"), "$0.30")
        XCTAssertEqual(Tray.money(Decimal(string: "8675309.005")!, "USD"), "$8,675,309.01")
    }
}
