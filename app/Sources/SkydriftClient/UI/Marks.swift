import SwiftUI

/// Notes in the margin, beside the words they belong to.
enum NoteLayout {
    static let gap: CGFloat = 18
    static let narrowest: CGFloat = 110, widest: CGFloat = 240
    static let maxLines = 4
    static let spacing: CGFloat = 8
    static let padding = CGSize(width: 12, height: 7)

    struct Note: Equatable {
        var frame: CGRect
        /// The short line from the text to the note.
        var from: CGPoint, to: CGPoint
    }

    /// One place per mark, in order; nil when it has no note, no line in view,
    /// or no margin with room. A note never covers the text.
    static func place(_ marks: [(text: String?, shape: TextMark.Shape)]) -> [Note?] {
        var out = [Note?](repeating: nil, count: marks.count)
        var taken: [CGRect] = []
        let order = marks.indices.filter { marks[$0].text != nil && !marks[$0].shape.lines.isEmpty }
            .sorted { marks[$0].shape.lines[0].minY < marks[$1].shape.lines[0].minY }
        for i in order {
            let s = marks[i].shape, line = s.lines[0]
            // Paragraphs of one column share its edges.
            let column = marks.map(\.shape).filter { $0.page == s.page && $0.column.maxX > s.column.minX && $0.column.minX < s.column.maxX }
                .reduce(s.column) { $0.union($1.column) }
            for right in [true, false] {
                let room = (right ? s.page.maxX - column.maxX : column.minX - s.page.minX) - gap - spacing
                guard room >= narrowest else { continue }
                let size = size(of: marks[i].text ?? "", width: min(room, widest))
                let x = right ? column.maxX + gap : column.minX - gap - size.width
                var frame = CGRect(x: x, y: max(s.page.minY + spacing, line.midY - size.height / 2), width: size.width, height: size.height)
                while let hit = taken.first(where: { $0.insetBy(dx: 0, dy: -spacing + 0.5).intersects(frame) }) { frame.origin.y = hit.maxY + spacing }
                guard frame.maxY <= s.page.maxY - spacing else { continue }
                taken.append(frame)
                let edge = right ? column.maxX + 4 : column.minX - 4
                out[i] = Note(frame: frame, from: CGPoint(x: edge, y: line.midY),
                              to: CGPoint(x: right ? frame.minX : frame.maxX, y: min(max(line.midY, frame.minY + 8), frame.maxY - 8)))
                break
            }
        }
        return out
    }

    static func size(of text: String, width: CGFloat) -> CGSize {
        let font = Sky.strongMetrics
        let limit = CGSize(width: width - padding.width * 2, height: .greatestFiniteMagnitude)
        let box = (text as NSString).boundingRect(with: limit, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        let line = NSLayoutManager().defaultLineHeight(for: font)
        return CGSize(width: min(limit.width, box.width.rounded(.up) + 1) + padding.width * 2,
                      height: min(box.height, line * CGFloat(maxLines)).rounded(.up) + padding.height * 2)
    }
}

/// A marker stroke over words: see-through, so the page stays readable in light
/// and dark, with a firm lower edge. It is drawn from left to right, line by line.
struct MarkView: View {
    let lines: [CGRect]  // screen-local
    let color: OverlayColor
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let lineTime = 0.16, fill = 0.30, edge: CGFloat = 2

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(lines.enumerated()), id: \.offset) { i, r in
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color.color.opacity(Self.fill))
                    .overlay(alignment: .bottom) { Capsule().fill(color.color).frame(height: Self.edge) }
                    .frame(width: r.width + 6, height: r.height)
                    .scaleEffect(x: drawn || reduceMotion ? 1 : 0, anchor: .leading)
                    .animation(.easeOut(duration: Self.lineTime).delay(Double(min(i, 8)) * Self.lineTime * 0.75), value: drawn)
                    .position(x: r.midX, y: r.midY)
            }
        }
        .onAppear { drawn = true }
    }
}

struct NoteView: View {
    let text: String
    let note: NoteLayout.Note  // screen-local
    let color: OverlayColor
    @State private var shown = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Sky.Radius.control, style: .continuous)
        ZStack(alignment: .topLeading) {
            Path { p in
                p.move(to: note.from)
                p.addLine(to: note.to)
            }.stroke(color.color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            Text(text).font(Sky.strong).foregroundStyle(Sky.noteInk)
                .lineLimit(NoteLayout.maxLines)
                .padding(.horizontal, NoteLayout.padding.width)
                .frame(width: note.frame.width, height: note.frame.height, alignment: .leading)
                .background(shape.fill(Sky.notePanel))
                .overlay(alignment: .leading) { Rectangle().fill(color.color).frame(width: 3) }
                .clipShape(shape)
                .shadow(color: .black.opacity(0.22), radius: 8, y: 2)
                .position(x: note.frame.midX, y: note.frame.midY)
        }
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(.easeOut(duration: 0.2).delay(0.2)) { shown = true } }
    }
}

/// All marks on one screen.
struct MarksView: View {
    let marks: [BuddyModel.Mark]
    let origin: CGPoint
    let color: OverlayColor

    var body: some View {
        let notes = NoteLayout.place(marks.map { ($0.note, $0.shape) })
        ZStack(alignment: .topLeading) {
            ForEach(marks) { m in
                MarkView(lines: m.shape.lines.map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }, color: color).transition(.opacity)
            }
            ForEach(Array(zip(marks, notes)), id: \.0.id) { m, n in
                if let n {
                    NoteView(text: m.note ?? "", note: .init(frame: n.frame.offsetBy(dx: -origin.x, dy: -origin.y),
                                                             from: CGPoint(x: n.from.x - origin.x, y: n.from.y - origin.y),
                                                             to: CGPoint(x: n.to.x - origin.x, y: n.to.y - origin.y)), color: color)
                        .transition(.opacity)
                }
            }
        }
    }
}
