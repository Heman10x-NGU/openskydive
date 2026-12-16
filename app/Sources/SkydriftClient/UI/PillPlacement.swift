import AppKit

/// Where the pill sits on one display: its top center, so a pill that grows
/// keeps its place. Stored per display. Geometry here is local to the display,
/// y downward.
struct PillPlacement: Codable, Equatable {
    static let gap: Double = 6

    /// 0...1 across the display.
    var center: Double
    /// Points from the top of the display.
    var top: Double

    /// Centered, just below the menu bar or the notch.
    static func standard(topInset: CGFloat) -> PillPlacement { PillPlacement(center: 0.5, top: Double(topInset) + gap) }

    init(center: Double, top: Double) {
        self.center = center
        self.top = top
    }

    /// Where the user dropped the pill.
    init(droppedAt pill: CGRect, width: CGFloat) {
        center = Double(pill.midX / max(1, width))
        top = Double(pill.minY)
    }

    /// The frame of a pill of `size`, kept inside `visible`.
    func frame(_ size: CGSize, width: CGFloat, visible: CGRect) -> CGRect {
        let x = CGFloat(center) * width - size.width / 2
        return CGRect(x: max(visible.minX, min(x, visible.maxX - size.width)).rounded(),
                      y: max(visible.minY, min(CGFloat(top), visible.maxY - size.height)).rounded(),
                      width: size.width, height: size.height)
    }
}

/// Remembers the display the pill is on and its place on each display.
struct PillPlacementStore {
    private static let displayKey = "pillDisplay", placesKey = "pillPlacements"
    let defaults: UserDefaults

    var display: String? { defaults.string(forKey: Self.displayKey) }

    func placement(on display: String) -> PillPlacement? {
        (defaults.dictionary(forKey: Self.placesKey)?[display] as? Data).flatMap { try? JSONDecoder().decode(PillPlacement.self, from: $0) }
    }

    func save(_ p: PillPlacement, on display: String) {
        guard let data = try? JSONEncoder().encode(p) else { return }
        let places = (defaults.dictionary(forKey: Self.placesKey) ?? [:]).merging([display: data]) { _, new in new }
        defaults.set(places, forKey: Self.placesKey)
        defaults.set(display, forKey: Self.displayKey)
    }

    /// Stays the same when displays are unplugged and reordered, unlike the id.
    static func name(of id: CGDirectDisplayID) -> String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
              let name = CFUUIDCreateString(nil, uuid) else { return String(id) }
        return name as String
    }
}
