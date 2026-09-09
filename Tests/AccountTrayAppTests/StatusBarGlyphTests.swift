import XCTest
import AppKit
import AccountTrayCore
@testable import AccountTray

final class StatusBarGlyphTests: XCTestCase {
    func testClaudeMarkParsesAsArtworkRatherThanAnEmptyImage() {
        // The mark is SVG source handed to AppKit's own parser; a typo in the path data yields a
        // blank image rather than a build error, so assert the pixels exist.
        let img = StatusBarGlyph.image(nil)
        XCTAssertEqual(img.size, StatusBarGlyph.size)
        XCTAssertTrue(hasColouredPixels(img), "the Claude mark drew nothing")
    }

    func testGaugeDrawsSomethingForEveryState() {
        for (spent, elapsed) in [(2.0, 0.21), (50.0, 0.21), (95.0, 0.99), (0.0, nil)] as [(Double, Double?)] {
            let s = GlanceFormat.segments(spentPercent: spent, elapsedFraction: elapsed)
            XCTAssertTrue(hasColouredPixels(StatusBarGlyph.image(s)), "\(spent)/\(elapsed as Any)")
        }
    }

    func testGaugeTracksTheDrawingAppearance() throws {
        // The bar's track and status colours come from `Tokens`, which is keyed off the scheme the
        // image reads at draw time — this is what lets a light/dark switch repaint it without an
        // appearance observer, so a glyph identical in both would mean that wiring is dead.
        let s = GlanceFormat.segments(spentPercent: 40, elapsedFraction: 0.2)
        let light = try png(StatusBarGlyph.image(s), appearance: .aqua)
        let dark = try png(StatusBarGlyph.image(s), appearance: .darkAqua)
        XCTAssertNotEqual(light, dark)
    }

    /// Writes the real glyph out for eyeballing: the menu bar can be auto-hidden, in which case a
    /// screenshot of the status item is not obtainable and a rasterized PNG is the only look at it.
    /// Off by default — set `GLYPH_OUT` to a directory to collect the sheet.
    func testWriteGlyphSheetForVisualReview() throws {
        guard let dir = ProcessInfo.processInfo.environment["GLYPH_OUT"] else {
            throw XCTSkip("set GLYPH_OUT=<dir> to render the glyph sheet")
        }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let cases: [(String, Double, Double?)] = [
            ("under-pace", 2, 0.21), ("on-pace", 40, 0.4),
            ("over-pace", 50, 0.21), ("exhausted", 98, 0.5), ("no-pace", 65, nil),
        ]
        for (name, spent, elapsed) in cases {
            let img = StatusBarGlyph.image(GlanceFormat.segments(spentPercent: spent, elapsedFraction: elapsed))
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
