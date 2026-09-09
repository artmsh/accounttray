import AppKit
import SwiftUI
import AccountTrayCore

/// What the menu bar shows: the Claude mark, then a three-part usage gauge.
///
/// Numbers lost the argument. `2%[+19]` needs to be read; a bar is understood at the width of a
/// glance, which is the only attention a menu-bar item ever gets. The reading is preserved on the
/// button's tooltip and accessibility label rather than dropped — see `AppDelegate.updateButton`.
enum StatusBarGlyph {
    static let markSize: CGFloat = 14
    static let barWidth: CGFloat = 36
    static let barHeight: CGFloat = 6
    /// Breathing room between the mark and the gauge.
    static let spacing: CGFloat = 5

    static var size: NSSize { NSSize(width: markSize + spacing + barWidth, height: markSize) }

    // MARK: - Brand mark

    /// The official Claude symbol (Wikimedia Commons, CC0), as its path data rather than a binary
    /// asset — same reasoning as `Tools/MakeAppIcon.swift`: the artwork stays a diffable source
    /// file. AppKit parses SVG itself (`_NSSVGImageRep`), so this needs no path parser of our own
    /// and no resource to plumb through `packaging/bundle.sh`.
    static let claudeSymbolPath = "m19.6 66.5 19.7-11 .3-1-.3-.5h-1l-3.3-.2-11.2-.3L14 53l-9.5-.5-2.4-.5L0 49l.2-1.5 2-1.3 2.9.2 6.3.5 9.5.6 6.9.4L38 49.1h1.6l.2-.7-.5-.4-.4-.4L29 41l-10.6-7-5.6-4.1-3-2-1.5-2-.6-4.2 2.7-3 3.7.3.9.2 3.7 2.9 8 6.1L37 36l1.5 1.2.6-.4.1-.3-.7-1.1L33 25l-6-10.4-2.7-4.3-.7-2.6c-.3-1-.4-2-.4-3l3-4.2L28 0l4.2.6L33.8 2l2.6 6 4.1 9.3L47 29.9l2 3.8 1 3.4.3 1h.7v-.5l.5-7.2 1-8.7 1-11.2.3-3.2 1.6-3.8 3-2L61 2.6l2 2.9-.3 1.8-1.1 7.7L59 27.1l-1.5 8.2h.9l1-1.1 4.1-5.4 6.9-8.6 3-3.5L77 13l2.3-1.8h4.3l3.1 4.7-1.4 4.9-4.4 5.6-3.7 4.7-5.3 7.1-3.2 5.7.3.4h.7l12-2.6 6.4-1.1 7.6-1.3 3.5 1.6.4 1.6-1.4 3.4-8.2 2-9.6 2-14.3 3.3-.2.1.2.3 6.4.6 2.8.2h6.8l12.6 1 3.3 2 1.9 2.7-.3 2-5.1 2.6-6.8-1.6-16-3.8-5.4-1.3h-.8v.4l4.6 4.5 8.3 7.5L89 80.1l.5 2.4-1.3 2-1.4-.2-9.2-7-3.6-3-8-6.8h-.5v.7l1.8 2.7 9.8 14.7.5 4.5-.7 1.4-2.6 1-2.7-.6-5.8-8-6-9-4.7-8.2-.5.4-2.9 30.2-1.3 1.5-3 1.2-2.5-2-1.4-3 1.4-6.2 1.6-8 1.3-6.4 1.2-7.9.7-2.6v-.2H49L43 72l-9 12.3-7.2 7.6-1.7.7-3-1.5.3-2.8L24 86l10-12.8 6-7.9 4-4.6-.1-.5h-.3L17.2 77.4l-4.7.6-2-2 .2-3 1-1 8-5.5Z"

    /// #D97757 — the fill the published symbol carries. Deliberately not a template image and not
    /// theme-adaptive: a brand mark that changes colour with the system appearance stops being one.
    static let claudeBrand = NSColor(srgbRed: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 1)

    private static let claudeMark: NSImage? = {
        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 100 100\">"
            + "<path fill=\"#D97757\" d=\"\(claudeSymbolPath)\"/></svg>"
        return NSImage(data: Data(svg.utf8))
    }()

    // MARK: - Composition

    /// `NSImage(size:flipped:)` rather than `lockFocus`: the handler re-runs per backing scale and
    /// per appearance change, so the gauge stays crisp on Retina and re-reads the light/dark
    /// palette without an appearance observer of its own.
    static func image(_ segments: GlanceFormat.Segments?) -> NSImage {
        let sz = size
        let img = NSImage(size: sz, flipped: false) { _ in
            claudeMark?.draw(in: NSRect(x: 0, y: 0, width: markSize, height: markSize),
                             from: .zero, operation: .sourceOver, fraction: 1)
            if let segments {
                let bar = NSRect(x: markSize + spacing, y: (markSize - barHeight) / 2,
                                 width: barWidth, height: barHeight)
                // Read inside the handler, not captured from the caller: that is what makes the
                // gauge follow a light/dark switch without an appearance observer.
                let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                draw(segments, in: bar, dark: dark)
            }
            return true
        }
        img.isTemplate = false
        return img
    }

    /// Colours come from `Tokens`/`Tray.status`, the same rule the popover meters and the app icon
    /// already read by (DESIGN.md): keyed off the fraction *remaining*, green → amber → red.
    static func draw(_ s: GlanceFormat.Segments, in rect: NSRect, dark: Bool) {
        let scheme: ColorScheme = dark ? .dark : .light
        let t = Tokens(scheme)
        let spent = s.aheadOfPace ? s.lead + s.gap : s.lead
        let status = NSColor(Tray.status(remaining: 1 - spent, scheme))

        // Track first, so the rounded ends belong to the bar and not to whichever segment is
        // non-zero — a bar whose first segment is 0.02 wide must not draw a 3pt corner radius.
        let radius = rect.height / 2
        NSColor(t.track).setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).setClip()
        // Ahead of pace, the gap is quota already burnt past what the clock allows for — it reads
        // as alarm. Behind it, the same stretch is headroom still available, so it is the status
        // colour faded back: present, but plainly not spent yet.
        let gapColor = s.aheadOfPace ? NSColor(t.red) : status.withAlphaComponent(0.45)
        var x = rect.minX
        for (width, color) in [(s.lead, status), (s.gap, gapColor)] where width > 0 {
            let w = rect.width * width
            color.setFill()
            NSRect(x: x, y: rect.minY, width: w, height: rect.height).fill()
            x += w
        }
        // Where spend and clock part ways, notched clear through to the menu bar behind. Without
        // it the two stretches merge whenever their colours coincide — which they do exactly when
        // the quota is nearly gone and `Tray.status` has already turned red, i.e. when the gauge
        // most needs to still say where the pace mark sits.
        // Skipped when either side is thinner than the notch is wide: down there it would read as
        // a nick out of the rounded cap rather than as a boundary between two things.
        let boundary = x - rect.width * s.gap
        if min(boundary - rect.minX, rect.width * s.gap) >= 2,
           let ctx = NSGraphicsContext.current?.cgContext {
            ctx.setBlendMode(.clear)
            NSRect(x: boundary - 0.5, y: rect.minY, width: 1, height: rect.height).fill()
            ctx.setBlendMode(.normal)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}
