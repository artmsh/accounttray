import XCTest
import AppKit
import SwiftUI
import AccountTrayCore
@testable import AccountTray

final class StatusBarGlyphTests: XCTestCase {
    func testClaudeMarkParsesAsArtworkRatherThanAnEmptyImage() {
        // The mark is SVG source handed to AppKit's own parser; a typo in the path data yields a
        // blank image rather than a build error, so assert the pixels exist.
        for mark in [StatusBarGlyph.Mark.claude, .openAI] {
            let img = StatusBarGlyph.image([.init(mark: mark, segments: nil)])
            XCTAssertEqual(img.size, StatusBarGlyph.size(rows: 1))
            XCTAssertTrue(hasColouredPixels(img), "\(mark) drew nothing")
        }
    }

    func testGaugeDrawsSomethingForEveryState() {
        for (spent, elapsed) in [(2.0, 0.21), (50.0, 0.21), (95.0, 0.99), (0.0, nil)] as [(Double, Double?)] {
            let s = GlanceFormat.segments(spentPercent: spent, elapsedFraction: elapsed)
            XCTAssertTrue(hasColouredPixels(StatusBarGlyph.image([.init(mark: .claude, segments: s)])),
                          "\(spent)/\(elapsed as Any)")
        }
    }

    func testGaugeTracksTheDrawingAppearance() throws {
        // The bar's track and status colours come from `Tokens`, which is keyed off the scheme the
        // image reads at draw time — this is what lets a light/dark switch repaint it without an
        // appearance observer, so a glyph identical in both would mean that wiring is dead.
        let s = GlanceFormat.segments(spentPercent: 40, elapsedFraction: 0.2)
        let rows = [StatusBarGlyph.Row(mark: .claude, segments: s)]
        let light = try png(StatusBarGlyph.image(rows), appearance: .aqua)
        let dark = try png(StatusBarGlyph.image(rows), appearance: .darkAqua)
        XCTAssertNotEqual(light, dark)
    }

    @MainActor func testTheRealStatusButtonHandsTheGlyphItsOwnAppearance() throws {
        // The load-bearing assumption behind reading the appearance *inside* the drawing handler:
        // that AppKit makes the button's appearance current while it pulls the image rep. If it
        // instead left the app's appearance in place, an LSUIElement app that never sets one would
        // draw the light `Tokens.track` onto the (usually dark) menu bar — permanently, not just
        // after a theme switch. So assert against a real status item rather than reason about it.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try XCTUnwrap(item.button)
        XCTAssertNotEqual(button.effectiveAppearance.name, NSApp.effectiveAppearance.name,
                          "menu-bar buttons draw vibrant; if this ever matches, the test is moot")

        var seen: [NSAppearance.Name] = []
        button.image = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { r in
            seen.append(NSAppearance.currentDrawing().name)
            NSColor.red.setFill(); r.fill()
            return true
        }
        button.imagePosition = .imageOnly
        let rep = try XCTUnwrap(button.bitmapImageRepForCachingDisplay(in: button.bounds))
        button.cacheDisplay(in: button.bounds, to: rep)
        XCTAssertEqual(seen, [button.effectiveAppearance.name])
    }

    func testVibrantMenuBarAppearancesResolveToASchemeRatherThanNil() {
        // `bestMatch` is what turns the button's vibrant appearance into the light/dark the
        // `Tokens` palette is indexed by; a nil here would silently fall back to light.
        for (name, expected) in [(NSAppearance.Name.vibrantLight, NSAppearance.Name.aqua),
                                 (.vibrantDark, .darkAqua),
                                 (.accessibilityHighContrastVibrantDark, .darkAqua)] {
            XCTAssertEqual(NSAppearance(named: name)?.bestMatch(from: [.aqua, .darkAqua]), expected)
        }
    }

    func testPaceTintStaysInTheStatusHueButReadsApartFromIt() throws {
        // The headroom stretch has to be tellable from the spend beside it at 6pt tall, and it has
        // to follow the bar into amber and red rather than being a fixed green.
        for scheme in [ColorScheme.dark, .light] {
            for remaining in [0.9, 0.2, 0.05] {
                let status = try XCTUnwrap(NSColor(Tray.status(remaining: remaining, scheme))
                    .usingColorSpace(.sRGB))
                let pace = try XCTUnwrap(NSColor(Tray.pace(remaining: remaining, scheme))
                    .usingColorSpace(.sRGB))
                // Luminance, not HSB brightness: amber and red already sit at brightness 1, where
                // lifting toward white shows up as luminance and saturation, never as "brighter".
                func luma(_ c: NSColor) -> CGFloat {
                    0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
                }
                XCTAssertGreaterThan(luma(pace), luma(status) + 0.08,
                                     "pace should read lighter (\(scheme), \(remaining))")
                XCTAssertEqual(pace.hueComponent, status.hueComponent, accuracy: 0.02,
                               "pace should stay the same fuel (\(scheme), \(remaining))")
                XCTAssertGreaterThan(pace.saturationComponent, 0.1,
                                     "pace should not wash out to grey (\(scheme), \(remaining))")
            }
        }
    }

    /// Writes the real glyph out for eyeballing: the menu bar can be auto-hidden, in which case a
    /// screenshot of the status item is not obtainable and a rasterized PNG is the only look at it.
    /// Off by default — set `GLYPH_OUT` to a directory to collect the sheet.
    func testWriteGlyphSheetForVisualReview() throws {
        guard let dir = ProcessInfo.processInfo.environment["GLYPH_OUT"] else {
            throw XCTSkip("set GLYPH_OUT=<dir> to render the glyph sheet")
        }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        // `GLYPH_CASES="live=11,0.31 hot=80,0.4"` renders those instead — the menu bar can be too
        // crowded to photograph the item in place, and reproducing the live reading here is then
        // the only way to see what it is currently drawing.
        let cases: [(String, Double, Double?)] = ProcessInfo.processInfo.environment["GLYPH_CASES"]
            .map { spec in
                spec.split(separator: " ").compactMap { one -> (String, Double, Double?)? in
                    let parts = one.split(separator: "=")
                    guard parts.count == 2 else { return nil }
                    let nums = parts[1].split(separator: ",")
                    guard let spent = Double(nums[0]) else { return nil }
                    return (String(parts[0]), spent, nums.count > 1 ? Double(nums[1]) : nil)
                }
            } ?? [
                ("under-pace", 2, 0.21), ("on-pace", 40, 0.4),
                ("over-pace", 50, 0.21), ("exhausted", 98, 0.5), ("no-pace", 65, nil),
            ]
        for (name, spent, elapsed) in cases {
            let seg = GlanceFormat.segments(spentPercent: spent, elapsedFraction: elapsed)
            let img = StatusBarGlyph.image([.init(mark: .claude, segments: seg),
                                            .init(mark: .openAI, segments: seg)])
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                let data = try png(img, appearance: appearance, scale: 8, ground: appearance == .darkAqua
                                   ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.93, alpha: 1))
                try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name)-\(appearance.rawValue).png"))
            }
        }
    }

    // MARK: - Helpers

    private func png(_ img: NSImage, appearance: NSAppearance.Name,
                     scale: Int = 1, ground: NSColor? = nil) throws -> Data {
        let size = img.size
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        try XCTUnwrap(NSAppearance(named: appearance)).performAsCurrentDrawingAppearance {
            if let ground { ground.setFill(); NSRect(origin: .zero, size: size).fill() }
            img.draw(in: NSRect(origin: .zero, size: size))
        }
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    private func hasColouredPixels(_ img: NSImage) -> Bool {
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return false }
        for x in stride(from: 0, to: rep.pixelsWide, by: 1) {
            for y in stride(from: 0, to: rep.pixelsHigh, by: 1) {
                if let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.05 { return true }
            }
        }
        return false
    }
}
