// Draws Tecla's app icon (1024 × 1024 PNG): one RGB-lit keycap on a dark rounded square.
// Usage: swift scripts/make-icon.swift <out.png>
import AppKit
import CoreImage

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func bitmap(_ draw: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    draw(ctx)
    NSGraphicsContext.restoreGraphicsState()
    return ctx.makeImage()!
}

// Rounded square of the macOS icon grid: 824 pt body inside 1024, corner ≈ 185.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

// Keycap geometry (y grows upwards).
let skirt = CGRect(x: 262, y: 300, width: 500, height: 440)
let top = CGRect(x: 312, y: 382, width: 400, height: 330)

// 1. RGB underglow, blurred.
let glowRaw = bitmap { _ in
    let hues: [UInt32] = [0xFF2D55, 0xFF9F0A, 0xFFD60A, 0x30D158, 0x40C8E0, 0x0A84FF, 0xBF5AF2, 0xFF2D55]
    let gradient = NSGradient(colors: hues.map { color($0) })!
    let ring = NSBezierPath(roundedRect: skirt.insetBy(dx: -34, dy: -30).offsetBy(dx: 0, dy: -18),
                            xRadius: 120, yRadius: 120)
    gradient.draw(in: ring, angle: 0)
}
let ci = CIContext()
let blurred = CIImage(cgImage: glowRaw).clampedToExtent()
    .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 46])
    .cropped(to: CGRect(x: 0, y: 0, width: size, height: size))
let glow = ci.createCGImage(blurred, from: CGRect(x: 0, y: 0, width: size, height: size))!

let icon = bitmap { ctx in
    // Drop shadow of the whole icon.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x000000, 0.45)
    shadow.shadowBlurRadius = 28
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.set()
    color(0x111325).setFill()
    bodyPath.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Background: deep night gradient, clipped to the rounded square.
    NSGraphicsContext.saveGraphicsState()
    bodyPath.addClip()
    NSGradient(colors: [color(0x2A2F5C), color(0x15172D), color(0x0B0C18)],
               atLocations: [0, 0.55, 1], colorSpace: .sRGB)!.draw(in: body, angle: -90)
    // Glow sits on the background, under the key.
    ctx.setAlpha(0.95)
    ctx.draw(glow, in: CGRect(x: 0, y: 0, width: size, height: size))
    ctx.setAlpha(1)
    // Faint top sheen.
    NSGradient(colors: [color(0xFFFFFF, 0.10), color(0xFFFFFF, 0)])!
        .draw(in: CGRect(x: body.minX, y: body.midY + 120, width: body.width, height: body.height / 2 - 120), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // Keycap skirt (sides), with a soft shadow on the glow.
    NSGraphicsContext.saveGraphicsState()
    let capShadow = NSShadow()
    capShadow.shadowColor = color(0x000000, 0.55)
    capShadow.shadowBlurRadius = 30
    capShadow.shadowOffset = NSSize(width: 0, height: -16)
    capShadow.set()
    let skirtPath = NSBezierPath(roundedRect: skirt, xRadius: 92, yRadius: 92)
    color(0xA9AEBB).setFill()
    skirtPath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [color(0xE6E8EE), color(0xB9BECA), color(0x8D92A0)],
               atLocations: [0, 0.5, 1], colorSpace: .sRGB)!.draw(in: skirtPath, angle: -90)

    // Coloured rim light from the glow on the lower edge of the skirt, fading upwards.
    let rim = CGRect(x: skirt.minX, y: skirt.minY, width: skirt.width, height: 90)
    let fade = bitmap { _ in
        NSGradient(colors: [color(0xFFFFFF), color(0xFFFFFF, 0)])!.draw(in: rim, angle: 90)
    }
    NSGraphicsContext.saveGraphicsState()
    skirtPath.addClip()
    ctx.clip(to: CGRect(x: 0, y: 0, width: size, height: size), mask: fade)
    NSGradient(colors: [color(0xFF2D55, 0.55), color(0xFFD60A, 0.45), color(0x30D158, 0.45),
                        color(0x0A84FF, 0.55), color(0xBF5AF2, 0.55)])!.draw(in: rim, angle: 0)
    NSGraphicsContext.restoreGraphicsState()

    // Keycap top (the dish), lighter, with a concave-looking gradient.
    let topPath = NSBezierPath(roundedRect: top, xRadius: 70, yRadius: 70)
    NSGradient(colors: [color(0xFFFFFF), color(0xEEF0F4), color(0xD9DCE3)],
               atLocations: [0, 0.6, 1], colorSpace: .sRGB)!.draw(in: topPath, angle: -90)
    color(0xFFFFFF, 0.9).setStroke()
    topPath.lineWidth = 3
    topPath.stroke()

    // Legend: «T», rounded heavy.
    let font: NSFont = {
        let base = NSFont.systemFont(ofSize: 230, weight: .heavy)
        if let d = base.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: d, size: 230) { return f }
        return base
    }()
    let legend = NSAttributedString(string: "T", attributes: [.font: font, .foregroundColor: color(0x2B2F45)])
    let ls = legend.size()
    legend.draw(at: NSPoint(x: top.midX - ls.width / 2, y: top.midY - ls.height / 2 + 6))
}

let rep = NSBitmapImageRep(cgImage: icon)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
