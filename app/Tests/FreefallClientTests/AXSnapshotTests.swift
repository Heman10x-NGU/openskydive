import AppKit
import Testing
@testable import FreefallClient
@testable import FreefallCore

/// The element walk, the focused-field rule and app tracking, on made-up trees.
@Suite struct AXSnapshotTests {
    let m = Mapping(shotW: 1000, shotH: 1000, display: DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 1000, heightPt: 1000, scale: 1))

    final class Node {
        let role: String, subrole: String, title: String, children: [Node], answers: Bool
        init(_ role: String, _ title: String = "", subrole: String = "", answers: Bool = true, _ children: [Node] = []) {
            (self.role, self.subrole, self.title, self.children, self.answers) = (role, subrole, title, children, answers)
        }
        convenience init(_ role: String, _ children: [Node]) { self.init(role, "", children) }
    }

    func collect(_ roots: [Node], maxNodes: Int = 4000, value: (Node) -> String? = { _ in nil }, expired: () -> Bool = { false })
        -> (elements: [AXElementInfo], truncated: Bool)
    {
        AXSearch.collect(roots: roots, mapping: m, maxNodes: maxNodes, read: { n in
            n.answers ? .init(role: n.role, subrole: n.subrole, title: n.title, frame: CGRect(x: 10, y: 10, width: 50, height: 20), children: n.children) : nil
        }, value: value, expired: expired)
    }

    @Test func capsAt300AndSaysSo() {
        func window(_ n: Int) -> [Node] { [Node("AXWindow", (0..<n).map { Node("AXButton", "b\($0)") })] }
        let over = collect(window(301))
        #expect(over.elements.count == 300 && over.truncated)
        let exact = collect(window(300))
        #expect(exact.elements.count == 300 && !exact.truncated)
        #expect(exact.elements.first?.title == "b0" && exact.elements.last?.title == "b299")
        #expect(collect(window(50), maxNodes: 10).truncated)
        #expect(collect(window(5), expired: { true }).truncated)
    }

    @Test func anElementThatDoesNotAnswerMakesTheListIncomplete() {
        let r = collect([Node("AXWindow", [Node("AXButton", "a"), Node("AXGroup", answers: false), Node("AXButton", "b")])])
        #expect(r.elements.map(\.title) == ["a", "b"] && r.truncated)
    }

    @Test func secureFieldsAreSkippedWithoutReadingTheirValue() {
        var read: [String] = []
        let r = collect([Node("AXTextField", "Password", subrole: "AXSecureTextField"), Node("AXTextField", "Name")],
                        value: { read.append($0.title); return "v" })
        #expect(r.elements.map(\.title) == ["Name"] && read == ["Name"])
    }

    @Test func focusedFieldIsTextOnlyForRealTextFields() {
        func focus(_ role: String, _ subrole: String = "", _ names: [String] = []) -> FocusedElement {
            FocusedElement(role: role, subrole: subrole, names: names)
        }
        #expect(focus("AXTextArea", "", ["", "Body"]) == FocusedElement(isTextField: true, role: "AXTextArea", title: "Body"))
        #expect(focus("AXSearchField").isTextField && !focus("AXButton").isTextField)
        // Never dictate into a password field.
        #expect(focus("AXTextField", "AXSecureTextField") == FocusedElement(isTextField: false, role: "AXSecureTextField", title: ""))
    }

    @Test func trackerRemembersTheLastAppThatIsNotUs() {
        var front: BoundApp? = BoundApp(pid: 10, name: "Notes")
        var dead: Set<pid_t> = []
        let t = FrontmostTracker(ownPID: 99, frontmost: { front }, alive: { !dead.contains($0) })
        #expect(t.current()?.name == "Notes")
        front = BoundApp(pid: 99, name: "OpenSkydive")
        #expect(t.current()?.pid == 10)
        dead = [10]
        #expect(t.current() == nil)
        front = BoundApp(pid: 11, name: "Mail")
        #expect(t.current()?.pid == 11)
    }
}
