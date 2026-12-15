import AppKit
import SwiftUI

/// A self-contained backdrop for overlay demos and screenshots: a plain
/// search window, so captures never include the user's own windows. Used by
/// `freefall-client overlay-demo`.
public struct DemoStageView: View {
    @ObservedObject var card: DemoCard
    public init(card: DemoCard) { self.card = card }

    public var body: some View {
        VStack(alignment: .leading, spacing: Sky.Space.m) {
            Text("Directory").font(Sky.title).foregroundStyle(Sky.ink)
            HStack(spacing: Sky.Space.s) {
                Text(card.query.isEmpty ? "Search" : card.query).font(Sky.body)
                    .foregroundStyle(card.query.isEmpty ? Sky.ink2 : Sky.ink)
                    .padding(.horizontal, Sky.Space.s)
                    .frame(width: 220, height: 24, alignment: .leading)
                    .overlay(RoundedRectangle(cornerRadius: Sky.Radius.control).strokeBorder(Sky.hairline(increasedContrast: !card.query.isEmpty)))
                Button("Search") {}.buttonStyle(SkyButton())
            }
            Hairline()
            Text(card.result).font(Sky.body).foregroundStyle(Sky.ink2)
            Spacer()
        }
        .padding(.leading, 104)
        .padding(.top, 94)
        .padding(.trailing, Sky.Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Sky.panel)
    }
}

public final class DemoCard: ObservableObject {
    @Published public var query = ""
    @Published public var result = "No search yet"
    public init() {}
}

/// Every pill state, labelled, for `overlay-demo --sheet` and the app's shots.
public struct BuddySheetView: View {
    public init() {}

    /// Made with the view, so a confirmation starts with all its time.
    @State private var states: [(String, BuddyModel)] = {
        func model(_ set: (BuddyModel) -> Void) -> BuddyModel {
            let m = BuddyModel()
            set(m)
            return m
        }
        return [
            ("Idle", model { _ in }),
            ("Listening", model { m in
                m.micOn = true
                for i in 0..<LineGeometry.points { m.setMicLevel(0.6 + 0.3 * sin(Double(i) * 0.9)) }
            }),
            ("Hearing", model { m in
                m.micOn = true
                for i in 0..<LineGeometry.points { m.setMicLevel(0.6 + 0.3 * sin(Double(i) * 0.9)) }
                m.partialTranscript("open Safari, snap it to the left half of the screen")
            }),
            ("Heard", model { $0.transcript("open the second result") }),
            ("Acting", model { $0.setLabel("Working", detail: "Clicking Archive") }),
            ("Confirm", model { $0.requestConfirm(id: "sheet", summary: "click 10 10 [Send to Priya]", countdown: 10) }),
            ("Confirm, destructive", model { $0.requestConfirm(id: "sheet", summary: "click 10 10 [Delete 3 files]", countdown: 10) }),
            ("Stopped", model { $0.stopAll() }),
            ("Takeover", model { $0.takeOver() }),
        ]
    }()

    public var body: some View {
        VStack(alignment: .leading, spacing: Sky.Space.m) {
            ForEach(states, id: \.0) { name, model in
                HStack(spacing: Sky.Space.l) {
                    Text(name).font(Sky.small).foregroundStyle(Sky.ink2).frame(width: 120, alignment: .leading)
                    PillView(model: model).frame(width: PillState.widest, height: model.pill.size.height)
                }
            }
        }
        .padding(Sky.Space.xl)
        .background(Sky.panel)
    }
}
