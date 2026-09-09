// Generates packaging/AppIcon.icns from code — no binary source-of-truth to lose.
//
//   swift Tools/MakeAppIcon.swift [outdir]
//
// The mark is the app's own story: two concentric quota rings (outer = the 5-hour
// window, inner = the 1-week window) on a graphite squircle, in the same
// green/amber status palette the popover meters use (TrayTheme.Tokens).
import SwiftUI
import AppKit

// MARK: - Tokens (mirror Sources/AccountTray/TrayTheme.swift)

private let green = Color(.sRGB, red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255)
private let greenDeep = Color(.sRGB, red: 0x1F / 255, green: 0xA8 / 255, blue: 0x48 / 255)
private let amber = Color(.sRGB, red: 0xFF / 255, green: 0x9F / 255, blue: 0x0A / 255)
private let amberDeep = Color(.sRGB, red: 0xE0 / 255, green: 0x7A / 255, blue: 0x00 / 255)

/// A ring segment measured in degrees clockwise from 3 o'clock (SwiftUI's y-down space).
private struct Ring: Shape {
    var start: Double
    var sweep: Double
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addArc(center: CGPoint(x: rect.midX, y: rect.midY),
                 radius: rect.width / 2,
                 startAngle: .degrees(start),
                 endAngle: .degrees(start + sweep),
                 clockwise: false)
        return p
    }
}

/// 1024×1024 canvas; the 824-pt body matches Apple's macOS icon grid.
private struct Icon: View {
    // Gauge geometry, in canvas points.
    let gaugeStart = 135.0          // bottom-left; 270° sweep leaves the gap at the bottom
    let gaugeSweep = 270.0
    // Both arcs are REMAINING fraction, the same quantity Tray.status keys off:
    // >= .35 green, < .35 amber, < .15 red (TrayTheme.swift).
    let outerRemaining = 0.72       // 5-hour window: plenty left  -> green
    let innerRemaining = 0.30       // weekly window: running down -> amber

    var body: some View {
        ZStack {
            body824
            gauge(diameter: 540, width: 94, fill: outerRemaining,
                  colors: [greenDeep, green], glow: green)
            gauge(diameter: 302, width: 70, fill: innerRemaining,
                  colors: [amberDeep, amber], glow: amber)
        }
        .frame(width: 1024, height: 1024)
    }

    private var body824: some View {
        RoundedRectangle(cornerRadius: 185.4, style: .continuous)
            .fill(LinearGradient(colors: [Color(white: 0.30), Color(white: 0.10)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(
                // Specular sheen along the top edge — the one gloss macOS icons keep.
                Ellipse()
                    .fill(LinearGradient(colors: [.white.opacity(0.10), .clear],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 1000, height: 520)
                    .offset(y: -430)
                    .blur(radius: 40)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 185.4, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.03)],
                                                 startPoint: .top, endPoint: .bottom),
                                  lineWidth: 3)
            )
            .clipShape(RoundedRectangle(cornerRadius: 185.4, style: .continuous))
            .frame(width: 824, height: 824)
            .shadow(color: .black.opacity(0.30), radius: 22, x: 0, y: 12)
    }

    private func gauge(diameter: CGFloat, width: CGFloat, fill: Double,
                       colors: [Color], glow: Color) -> some View {
        ZStack {
            Ring(start: gaugeStart, sweep: gaugeSweep)
                .stroke(Color.black.opacity(0.22), style: .init(lineWidth: width, lineCap: .round))
            Ring(start: gaugeStart, sweep: gaugeSweep)
                .stroke(Color.white.opacity(0.11), style: .init(lineWidth: width, lineCap: .round))
            Ring(start: gaugeStart, sweep: gaugeSweep * fill)
                .stroke(AngularGradient(gradient: Gradient(colors: colors),
                                        center: .center,
                                        startAngle: .degrees(gaugeStart),
                                        endAngle: .degrees(gaugeStart + gaugeSweep)),
                        style: .init(lineWidth: width, lineCap: .round))
                .shadow(color: glow.opacity(0.30), radius: 16)
        }
        .frame(width: diameter, height: diameter)
    }
}

// MARK: - Render

@MainActor
func render(_ px: CGFloat) -> Data {
    let r = ImageRenderer(content: Icon())
    r.scale = px / 1024
    guard let cg = r.cgImage else { fatalError("render failed at \(px)") }
    let rep = NSBitmapImageRep(cgImage: cg)
    rep.size = NSSize(width: px, height: px)
    guard let d = rep.representation(using: .png, properties: [:]) else { fatalError("png failed") }
    return d
}

MainActor.assumeIsolated {
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1
                  ? CommandLine.arguments[1] : "packaging/AppIcon.icns")
    // Pass a path ending in .iconset to keep the loose PNGs (design review); otherwise the
    // set is scratch and only the .icns lands.
    let keepPNGs = out.pathExtension == "iconset"
    let set = keepPNGs ? out : URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
    try? FileManager.default.removeItem(at: set)
    try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    defer { if !keepPNGs { try? FileManager.default.removeItem(at: set) } }

    // iconutil is silent-fail-prone about names: these ten, exactly.
    for pt in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let px = CGFloat(pt * scale)
            let name = "icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"
            try! render(px).write(to: set.appendingPathComponent(name))
        }
    }

    if keepPNGs {
        print("wrote \(set.path)")
    } else {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        p.arguments = ["-c", "icns", set.path, "-o", out.path]
        try! p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { fatalError("iconutil failed (\(p.terminationStatus))") }
        print("wrote \(out.path)")
    }
}
