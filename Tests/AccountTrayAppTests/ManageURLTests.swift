import XCTest
import AccountTrayCore
@testable import AccountTray

/// "Manage plan" must land on the page the row is reporting on, and every provider must have one —
/// a new `ProviderID` that ships with no link, or with one `URL(string:)` rejects, is a dead button.
@MainActor
final class ManageURLTests: XCTestCase {
    func testEveryProviderHasAManageURL() {
        for p in ProviderID.allCases {
            XCTAssertNotNil(MenuView.manageURL(p), "no manage URL for \(p.rawValue)")
        }
    }

    /// Vercel's own resolver for the AI Gateway tab, from the docs page that documents the balance
    /// and spend this row shows. The percent-encoded `to=` must survive `URL(string:)` intact.
    func testVercelPointsAtTheAIGatewayTabNotTheAccountRoot() throws {
        let url = try XCTUnwrap(MenuView.manageURL(.vercelAIGateway))
        XCTAssertEqual(url.host, "vercel.com")
        XCTAssertNotEqual(url.path, "/dashboard")
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.first { $0.name == "to" }?.value, "/[team]/~/ai-gateway")
    }
}
