import XCTest
import SwiftUI
import AccountTrayCore
@testable import AccountTray

@MainActor
final class MeterBarTests: XCTestCase {
    /// Renders the popover meter for eyeballing. The popover is `.transient`, so a synthetic click
    /// meant to expand a row dismisses it as often as not — rendering the view straight to a PNG is
    /// the only repeatable look at the detail meters.
    /// Off by default — set `METER_OUT` to a directory.
    func testWriteMeterSheetForVisualReview() throws {
        guard let dir = ProcessInfo.processInfo.environment["METER_OUT"] else {
            throw XCTSkip("set METER_OUT=<dir> to render the meter sheet")
        }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let cases: [(String, Double, Double?)] = [
            ("under-pace", 0.13, 0.37), ("on-pace", 0.40, 0.40),
            ("over-pace", 0.55, 0.30), ("exhausted", 0.98, 0.50), ("no-pace", 0.65, nil),
        ]
        for scheme in [ColorScheme.dark, .light] {
            let sheet = VStack(alignment: .leading, spacing: 10) {
                ForEach(cases, id: \.0) { name, used, pace in
                    HStack(spacing: 9) {
                        MeterBar(fill: used, color: Tray.status(remaining: 1 - used, scheme),
                                 pace: pace, height: 6)
                            .frame(width: 190)
                        Text("\(Int(used * 100))%")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(Tray.status(remaining: 1 - used, scheme))
                    }
                }
            }
            .padding(12)
            .background(scheme == .dark ? Color(hex: 0x1C1C1E) : Color(hex: 0xF2F2F4))
            .environment(\.colorScheme, scheme)

            let renderer = ImageRenderer(content: sheet)
            renderer.scale = 3
            let img = try XCTUnwrap(renderer.nsImage)
            let tiff = try XCTUnwrap(img.tiffRepresentation)
            let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: dir)
                .appendingPathComponent("meters-\(scheme == .dark ? "dark" : "light").png"))
        }
    }
}
