#!/usr/bin/env swift
// Draws Skydrift's app icon and builds Resources/AppIcon.icns.
//
//   cd app && swift scripts/make_icon.swift
//
// Every size is drawn from the same vectors at its own pixel size, so 16 and
// 32 px stay sharp instead of being scaled down from 1024. The iconset goes to
// a temp folder; iconutil packs it into Resources/AppIcon.icns. A 512 px
// preview is written to /tmp/skydrift-icon-preview.png.
//
// The picture: a Mac pointer in free flight. Its wings are the bars of a voice
// level, so it says "you talk, the pointer flies". Sky blue from Sky.swift.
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
/// The pointer's tip sits on this axis; the wings sweep back from it.
let axis: CGFloat = 512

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

/// The pointer: an arrowhead with a notched tail, corners rounded by its stroke.
func pointer() -> CGPath {
    let p = CGMutablePath()
    p.addLines(between: [CGPoint(x: axis, y: 268), CGPoint(x: axis + 112, y: 640), CGPoint(x: axis, y: 566), CGPoint(x: axis - 112, y: 640)])
    p.closeSubpath()
    return p
}

/// One feather of a wing: distance from the axis, top and bottom.
struct Feather { let x, top, bottom: CGFloat }
let feathers = [Feather(x: 172, top: 402, bottom: 668), Feather(x: 252, top: 492, bottom: 690), Feather(x: 332, top: 588, bottom: 700)]
/// Two thicker ones where three would run together.
let fewFeathers = [Feather(x: 196, top: 430, bottom: 668), Feather(x: 318, top: 560, bottom: 690)]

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

    // Sky: deep at the top, bright where the light comes up.
    ctx.drawLinearGradient(gradient([(0, color(0x1F6FAE)), (0.5, color(0x4FA3DC)), (1, color(0xA9DAF7))]),
                           start: CGPoint(x: 0, y: body.minY), end: CGPoint(x: 0, y: body.maxY), options: [])
    if !tiny {
        ctx.saveGState()
        ctx.translateBy(x: axis, y: body.maxY + 40)
        ctx.scaleBy(x: 1, y: 0.62)
        ctx.drawRadialGradient(gradient([(0, color(0xFFFFFF, 0.6)), (1, color(0xFFFFFF, 0))]),
                               startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 560, options: [])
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

    // Pointer and wings, lifted off the sky by a soft shadow.
    ctx.setShadow(offset: CGSize(width: 0, height: -12 * s), blur: 26 * s, color: color(0x0F3D63, small ? 0 : 0.38))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setStrokeColor(color(0xFFFFFF))
    ctx.setFillColor(color(0xFFFFFF))
    let wing = small ? fewFeathers : feathers
    for (i, f) in wing.enumerated() {
        ctx.setAlpha(small ? 1 : 1 - 0.14 * CGFloat(i))
        ctx.setLineWidth(small ? 74 : 50)
        for side: CGFloat in [-1, 1] {
            ctx.move(to: CGPoint(x: axis + side * f.x, y: f.top))
            ctx.addLine(to: CGPoint(x: axis + side * f.x, y: f.bottom))
        }
        ctx.strokePath()
    }
    ctx.setAlpha(1)
    ctx.addPath(pointer())
    ctx.setLineWidth(40)
    ctx.drawPath(using: .fillStroke)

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
writePNG(render(pixels: 512), to: URL(fileURLWithPath: "/tmp/skydrift-icon-preview.png"))

let icns = app.appendingPathComponent("Resources/AppIcon.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", "-o", icns.path, iconset.path]
try iconutil.run()
iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed (\(iconutil.terminationStatus))") }
print("wrote \(icns.path) and /tmp/skydrift-icon-preview.png")
