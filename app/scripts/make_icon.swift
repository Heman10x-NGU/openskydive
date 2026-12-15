#!/usr/bin/env swift
// Draws OpenSkydive's app icon and builds Resources/AppIcon.icns.
//
//   cd app && swift scripts/make_icon.swift
//
// Every size is drawn from the same vectors at its own pixel size, so 16 and
// 32 px stay sharp instead of being scaled down from 1024. The iconset goes to
// a temp folder; iconutil packs it into Resources/AppIcon.icns. A 512 px
// preview is written to /tmp/openskydive-icon-preview.png.
//
// The picture is the menu-bar icon grown up: the Line inside a ring, set on a
// horizon like an attitude indicator. Sky above, cloud deck below, in the
// powder blue of Sky.swift (#DCE9F3, #749DBD, #2C597F).
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.1) as CFArray,
               locations: stops.map(\.0))!
}

// MARK: Geometry, in a 1024 pt canvas with y pointing down.

/// Apple's macOS grid: an 824 pt body centered in 1024, with room for the shadow.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
/// Ring center. A little below the middle so the roll index on top balances it.
let center = CGPoint(x: 512, y: 532)
let ringRadius: CGFloat = 236

/// A rounded square whose corners are superellipse quadrants, so curvature
/// eases in from the straight sides the way macOS icon corners do.
func squircle(_ r: CGRect, corner k: CGFloat = 300, exponent n: CGFloat = 3.6) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: r.minX + k, y: r.minY))
    func corner(_ c: CGPoint, _ sx: CGFloat, _ sy: CGFloat, from a: CGFloat, to b: CGFloat) {
        let steps = 96
        for i in 0...steps {
            let t = a + (b - a) * CGFloat(i) / CGFloat(steps)
            let x = pow(max(cos(t), 0), 2 / n), y = pow(max(sin(t), 0), 2 / n)
            p.addLine(to: CGPoint(x: c.x + sx * k * x, y: c.y + sy * k * y))
        }
    }
    corner(CGPoint(x: r.maxX - k, y: r.minY + k), 1, -1, from: .pi / 2, to: 0)
    corner(CGPoint(x: r.maxX - k, y: r.maxY - k), 1, 1, from: 0, to: .pi / 2)
    corner(CGPoint(x: r.minX + k, y: r.maxY - k), -1, 1, from: .pi / 2, to: 0)
    corner(CGPoint(x: r.minX + k, y: r.minY + k), -1, -1, from: 0, to: .pi / 2)
    p.closeSubpath()
    return p
}

/// The Line: flat, a ripple that swells and fades, flat again.
func theLine(at horizon: CGFloat, cycles: CGFloat, amplitude: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let half: CGFloat = 176, ripple: CGFloat = 132
    p.move(to: CGPoint(x: center.x - half, y: horizon))
    p.addLine(to: CGPoint(x: center.x - ripple, y: horizon))
    let steps = 160
    for i in 1..<steps {
        let u = CGFloat(i) / CGFloat(steps)
        let envelope = pow(sin(.pi * u), 1.2)
        let y = horizon - amplitude * envelope * sin(2 * .pi * cycles * u)
        p.addLine(to: CGPoint(x: center.x - ripple + 2 * ripple * u, y: y))
    }
    p.addLine(to: CGPoint(x: center.x + ripple, y: horizon))
    p.addLine(to: CGPoint(x: center.x + half, y: horizon))
    return p
}

// MARK: Drawing

func render(pixels: Int) -> CGImage {
    let s = CGFloat(pixels) / 1024
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    ctx.translateBy(x: 0, y: CGFloat(pixels))
    ctx.scaleBy(x: s, y: -s)

    /// A stroke width in canvas points that never drops under `minPixels`.
    func width(_ points: CGFloat, minPixels: CGFloat) -> CGFloat { max(points, minPixels / s) }
    let small = pixels <= 32, tiny = pixels <= 16
    // The horizon sits on a pixel center at small sizes, so the Line stays one crisp row.
    let horizon = pixels <= 64 ? ((center.y * s).rounded(.down) + 0.5) / s : center.y
    let shape = squircle(body)

    // Drop shadow under the body (offsets are in device space, y up).
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 24 * s, color: color(0x15232F, 0.28))
    ctx.addPath(shape)
    ctx.setFillColor(color(0x5E8BAE))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()

    // Sky: deeper at the zenith, brighter toward the horizon.
    ctx.saveGState()
    ctx.clip(to: CGRect(x: body.minX, y: body.minY, width: body.width, height: horizon - body.minY))
    ctx.drawLinearGradient(gradient([(0, color(0x749DBD)), (0.55, color(0x86ACC8)), (1, color(0xA9C7DC))]),
                           start: CGPoint(x: 0, y: body.minY), end: CGPoint(x: 0, y: horizon), options: [])
    ctx.restoreGState()

    // Cloud deck below the horizon.
    ctx.saveGState()
    ctx.clip(to: CGRect(x: body.minX, y: horizon, width: body.width, height: body.maxY - horizon))
    ctx.drawLinearGradient(gradient([(0, color(0x5F8CAF)), (1, color(0x3F6E94))]),
                           start: CGPoint(x: 0, y: horizon), end: CGPoint(x: 0, y: body.maxY), options: [])
    ctx.restoreGState()

    // Haze just above the horizon.
    if !tiny {
        ctx.saveGState()
        ctx.clip(to: CGRect(x: body.minX, y: body.minY, width: body.width, height: horizon - body.minY))
        ctx.translateBy(x: center.x, y: horizon)
        ctx.scaleBy(x: 1, y: 0.32)
        ctx.drawRadialGradient(gradient([(0, color(0xFFFFFF, 0.22)), (1, color(0xFFFFFF, 0))]),
                               startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 470, options: [])
        ctx.restoreGState()
    }

    // Rim light along the top edge, a faint shade along the bottom. At 16 px it would read as a border.
    let rim = shape.copy(strokingWithWidth: width(7, minPixels: 1), lineCap: .butt, lineJoin: .round, miterLimit: 1)
    ctx.saveGState()
    if tiny { ctx.clip(to: .zero) }
    ctx.addPath(rim)
    ctx.clip()
    ctx.drawLinearGradient(gradient([(0, color(0xFFFFFF, 0.55)), (0.22, color(0xFFFFFF, 0.08)), (0.5, color(0xFFFFFF, 0)),
                                     (0.8, color(0x15232F, 0)), (1, color(0x15232F, 0.28))]),
                           start: CGPoint(x: 0, y: body.minY), end: CGPoint(x: 0, y: body.maxY), options: [])
    ctx.restoreGState()

    // Instrument marks, lifted off the sky by a soft shadow.
    ctx.setShadow(offset: CGSize(width: 0, height: -5 * s), blur: 14 * s, color: color(0x1D3B54, small ? 0 : 0.34))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)

    let ringWidth = width(17, minPixels: tiny ? 1.0 : 1.35)
    ctx.setStrokeColor(color(0xDCE9F3, 0.95))
    ctx.setLineWidth(ringWidth)
    ctx.strokeEllipse(in: CGRect(x: center.x - ringRadius, y: horizon - ringRadius,
                                 width: ringRadius * 2, height: ringRadius * 2))

    if pixels > 64 {
        // Roll scale: an index on top and ticks at 30 and 60 degrees.
        let outer = ringRadius + ringWidth / 2
        ctx.setLineCap(.round)
        ctx.setLineWidth(9)
        ctx.setStrokeColor(color(0xDCE9F3, 0.8))
        for degrees in [-60.0, -30.0, 30.0, 60.0] {
            let a = CGFloat(degrees) * .pi / 180
            let dir = CGPoint(x: sin(a), y: -cos(a))
            ctx.move(to: CGPoint(x: center.x + dir.x * (outer + 16), y: horizon + dir.y * (outer + 16)))
            ctx.addLine(to: CGPoint(x: center.x + dir.x * (outer + 44), y: horizon + dir.y * (outer + 44)))
        }
        ctx.strokePath()
        let apex = horizon - outer - 14
        ctx.setFillColor(color(0xF2F7FB))
        ctx.move(to: CGPoint(x: center.x, y: apex))
        ctx.addLine(to: CGPoint(x: center.x - 20, y: apex - 32))
        ctx.addLine(to: CGPoint(x: center.x + 20, y: apex - 32))
        ctx.closePath()
        ctx.fillPath()
    }

    // Fewer ripples as the icon shrinks, always peaking up in the middle; flat at 16 px.
    ctx.addPath(theLine(at: horizon, cycles: small ? 1.5 : 2.5, amplitude: tiny ? 0 : small ? -80 : 66))
    ctx.setStrokeColor(color(0xFFFFFF))
    ctx.setLineWidth(width(30, minPixels: tiny ? 1.25 : 1.7))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()

    ctx.endTransparencyLayer()
    ctx.restoreGState()
    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { fatalError("could not write \(url.path)") }
}

// MARK: Build

let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(getpid()).iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for points in [16, 32, 128, 256, 512] {
    writePNG(render(pixels: points), to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    writePNG(render(pixels: points * 2), to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
writePNG(render(pixels: 512), to: URL(fileURLWithPath: "/tmp/openskydive-icon-preview.png"))

let icns = app.appendingPathComponent("Resources/AppIcon.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", "-o", icns.path, iconset.path]
try iconutil.run()
iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed (\(iconutil.terminationStatus))") }
print("wrote \(icns.path) and /tmp/openskydive-icon-preview.png")
