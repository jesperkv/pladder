// Renders AppIcon.icns: a glassy squircle with the Apple-Intelligence-style glow and a waveform.
// Run: xcrun swift make_icon.swift  (writes AppIcon.icns next to this file)
import AppKit
import SwiftUI

struct Icon: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 230, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.05)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 230, style: .continuous)
                .strokeBorder(AngularGradient(colors: [
                    Color(red: 1.00, green: 0.55, blue: 0.25), Color(red: 1.00, green: 0.33, blue: 0.55),
                    Color(red: 0.70, green: 0.40, blue: 1.00), Color(red: 0.30, green: 0.60, blue: 1.00),
                    Color(red: 0.35, green: 0.85, blue: 0.90), Color(red: 1.00, green: 0.55, blue: 0.25)],
                    center: .center, angle: .degrees(200)), lineWidth: 46)
                .blur(radius: 40)
                .opacity(0.9)
                .clipShape(RoundedRectangle(cornerRadius: 230, style: .continuous))
            RoundedRectangle(cornerRadius: 230, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 4)
            HStack(spacing: 34) {
                ForEach([0.30, 0.55, 0.85, 1.0, 0.70, 0.45, 0.28], id: \.self) { h in
                    Capsule().fill(.white).frame(width: 46, height: 420 * h)
                }
            }
            .shadow(color: .white.opacity(0.35), radius: 18)
        }
        .frame(width: 1024, height: 1024)
        .padding(0)
    }
}

@MainActor func render() {
    let dir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    let set = dir.appendingPathComponent("AppIcon.iconset")
    try? FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    // Inset like macOS icons (the squircle sits inside a transparent margin).
    let view = Icon().scaleEffect(0.8125).frame(width: 1024, height: 1024)
    let r = ImageRenderer(content: view)
    r.scale = 1
    guard let cg = r.cgImage else { fatalError("render failed") }
    let base = NSBitmapImageRep(cgImage: cg)
    for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                       ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
        let img = NSImage(size: NSSize(width: px, height: px))
        img.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        base.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        img.unlockFocus()
        let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
        try! rep.representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent("icon_\(name).png"))
    }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    p.arguments = ["-c", "icns", set.path, "-o", dir.appendingPathComponent("AppIcon.icns").path]
    try! p.run(); p.waitUntilExit()
    try? FileManager.default.removeItem(at: set)
    print("wrote AppIcon.icns")
}

MainActor.assumeIsolated { render() }
