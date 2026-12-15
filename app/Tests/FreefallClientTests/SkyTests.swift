import AppKit
import SwiftUI
import Testing
@testable import FreefallClient
@testable import FreefallCore

/// Design tokens, overlay presets and the Line's geometry.
@Suite struct SkyTests {
    private func rgba(_ c: Color, dark: Bool) -> (hex: UInt32, alpha: CGFloat) {
        var out: (UInt32, CGFloat) = (0, 0)
        NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            let n = NSColor(c).usingColorSpace(.sRGB)!
            func byte(_ v: CGFloat) -> UInt32 { UInt32((v * 255).rounded()) }
            out = (byte(n.redComponent) << 16 | byte(n.greenComponent) << 8 | byte(n.blueComponent), n.alphaComponent)
        }
        return out
    }

    @Test func tokensMatchTheDesignSystemInBothAppearances() {
        let tokens: [(Color, UInt32, UInt32)] = [
            (Sky.panel, 0xF1F6FB, 0x0F1722), (Sky.ink, 0x0F1B28, 0xEDF3F9), (Sky.ink2, 0x475769, 0xA0AFC0), (Sky.live, 0x085AA3, 0x64C2FF),
            (Sky.decide, 0x765300, 0xE3B95B), (Sky.stop, 0xAE231C, 0xFF7A6E), (Sky.onFill, 0xFFFFFF, 0x07131F),
            (Sky.captionPanel, 0x0F1722, 0x0F1722), (Sky.captionInk, 0xEDF3F9, 0xEDF3F9),
        ]
        for (color, light, dark) in tokens {
            #expect(rgba(color, dark: false).hex == light && rgba(color, dark: false).alpha == 1)
            #expect(rgba(color, dark: true).hex == dark && rgba(color, dark: true).alpha == 1)
        }
    }

    @Test func hairlinesGetStrongerWithIncreasedContrast() {
        for (dark, normal) in [(false, 0.14), (true, 0.18)] {
            #expect(abs(rgba(Sky.hairline(increasedContrast: false), dark: dark).alpha - normal) < 0.005)
            #expect(abs(rgba(Sky.hairline(increasedContrast: true), dark: dark).alpha - 0.45) < 0.005)
        }
        #expect(rgba(Sky.hairline(increasedContrast: false), dark: false).hex == 0x0F1B28)
        #expect(rgba(Sky.hairline(increasedContrast: false), dark: true).hex == 0xEDF3F9)
    }

    @Test func textColorsKeepTheirContrastOnThePanel() {
        func luminance(_ hex: UInt32) -> Double {
            let c = [hex >> 16 & 0xFF, hex >> 8 & 0xFF, hex & 0xFF].map { v -> Double in
                let s = Double(v) / 255
                return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
        }
        func contrast(_ a: Color, _ b: Color, dark: Bool) -> Double {
            let x = luminance(rgba(a, dark: dark).hex), y = luminance(rgba(b, dark: dark).hex)
            return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }
        for dark in [false, true] {
            for color in [Sky.ink, Sky.ink2, Sky.live, Sky.decide, Sky.stop] {
                #expect(contrast(color, Sky.panel, dark: dark) >= 5.9)
            }
            // Button labels on state fills.
            for fill in [Sky.live, Sky.decide, Sky.stop] {
                #expect(contrast(Sky.onFill, fill, dark: dark) >= 5.9)
            }
        }
        #expect(contrast(Sky.captionInk, Sky.captionPanel, dark: false) >= 7)
    }

    @Test func overlayPresets() {
        #expect(OverlayColor.allCases.map(\.hex) == [0x4CC9E8, 0x3FCF8E, 0xF0B83A, 0xFF7C93, 0xFFFFFF])
        #expect(OverlayColor.allCases.map(\.stroke) == [2, 2, 2, 2, 3])
        // Every stroke has an edge: 60% dark, or solid black for high contrast.
        #expect(abs(rgba(OverlayColor.cyan.edge, dark: false).alpha - 0.6) < 0.005 && rgba(OverlayColor.cyan.edge, dark: false).hex == 0x0F1722)
        #expect(rgba(OverlayColor.highContrast.edge, dark: false) == (0, 1))
        // Callouts sit on other apps: they do not follow the appearance.
        for c in OverlayColor.allCases { #expect(rgba(c.color, dark: true) == rgba(c.color, dark: false)) }
        #expect(OverlayColor(rawValue: OverlayColor.highContrast.rawValue) == .highContrast)
    }

    // MARK: The Line

    @Test func silenceIsAFlatLineAndLoudnessStaysInside() {
        let size = CGSize(width: 52, height: 18)
        let quiet = LineGeometry.ripple([], in: size)
        #expect(quiet.count == 24 && quiet.allSatisfy { $0.y == 9 } && quiet.first?.x == 0 && quiet.last?.x == 52)
        let loud = LineGeometry.ripple(Array(repeating: 5, count: 99), in: size)
        #expect(loud.count == 24 && loud.allSatisfy { $0.y >= Sky.lineWidth / 2 && $0.y <= 18 - Sky.lineWidth / 2 })
        #expect(Set(loud.map(\.y)).count == 2)  // alternates around the middle
        // The newest sample is at the right end.
        #expect(LineGeometry.ripple([1], in: size).last?.y != 9)
    }

    @Test func theSweepCrossesTheWholeLine() {
        #expect(LineGeometry.sweep(phase: 0, width: 40) == 0...0)
        #expect(LineGeometry.sweep(phase: 1, width: 40) == 40...40)
        let middle = LineGeometry.sweep(phase: 0.5, width: 100)
        #expect(middle.upperBound - middle.lowerBound == 24)
        for i in 0...50 {
            let r = LineGeometry.sweep(phase: Double(i) / 50, width: 40)
            #expect(r.lowerBound >= 0 && r.upperBound <= 40)
        }
    }

    @Test func aConfirmationBreaksTheLineAndDrainsIt() {
        #expect(LineGeometry.broken(remaining: 1, width: 106) == [0...50, 56...106])
        #expect(LineGeometry.broken(remaining: 0.25, width: 106) == [0...26.5])
        #expect(LineGeometry.broken(remaining: 0, width: 106).isEmpty)
        #expect(LineGeometry.broken(remaining: 7, width: 106) == [0...50, 56...106])
    }
}
