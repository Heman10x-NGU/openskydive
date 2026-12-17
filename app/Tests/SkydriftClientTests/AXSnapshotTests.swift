import AppKit
import Testing
@testable import SkydriftClient
@testable import SkydriftCore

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

    @Test func theFrontWindowIsReadBeforeALongPageBehindIt() {
        let front = Node("AXWindow", [Node("AXButton", "Rectangle")])
        let behind = Node("AXWindow", (0..<400).map { Node("AXLink", "l\($0)") })
        let r = collect([front, behind])
        #expect(r.elements.first?.title == "Rectangle" && r.elements.count == 300 && r.truncated)
        #expect(collect([front, behind], maxNodes: 50).elements.first?.title == "Rectangle")
    }

    @Test func theCanvasIsKnownByItsWindowTitle() {
        #expect(AXSearch.isCanvas(title: "Space 1: Excalidraw Whiteboard") && !AXSearch.isCanvas(title: "Always-On Agents: A Survey"))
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

    @Test func addressBarDetectionDistinguishesOmniboxSearchAndEditors() {
        // Chrome omnibox (specific omnibox phrase + browser single-line text field)
        let chromeOmnibox = FocusedElement(role: "AXTextField", subrole: "", names: ["", "Address and search bar", ""], appName: "Google Chrome")
        #expect(chromeOmnibox.isTextField && chromeOmnibox.isAddressBar)
        // Safari omnibox phrases ("Smart Search Field", "Search or enter website name")
        let safariSmart = FocusedElement(role: "AXTextField", subrole: "", names: ["", "Smart Search Field", ""], appName: "Safari")
        #expect(safariSmart.isTextField && safariSmart.isAddressBar)
        let safariPlaceholder = FocusedElement(role: "AXTextField", subrole: "", names: ["", "", "Search or enter website name"], appName: "Safari")
        #expect(safariPlaceholder.isTextField && safariPlaceholder.isAddressBar)
        // Exact browser omnibox labels ("URL", "Address Bar", "Web Address")
        #expect(FocusedElement(role: "AXTextField", subrole: "", names: ["URL"], appName: "Arc").isAddressBar)
        #expect(FocusedElement(role: "AXComboBox", subrole: "", names: ["Address Bar"], appName: "Firefox").isAddressBar)
        #expect(FocusedElement(role: "AXTextField", subrole: "", names: ["Web Address"], appName: "Dia").isAddressBar)
        // Dia / Safari single-line address bar even without descriptive label
        let diaBar = FocusedElement(role: "AXComboBox", subrole: "", names: [], appName: "Dia")
        #expect(diaBar.isTextField && diaBar.isAddressBar)
        let safariBar = FocusedElement(role: "AXTextField", subrole: "", names: [], appName: "Safari")
        #expect(safariBar.isTextField && safariBar.isAddressBar)
        // Generic AXSearchField role or subrole (even in a non-browser app)
        #expect(FocusedElement(role: "AXSearchField", subrole: "", names: ["Search"], appName: "Notes").isAddressBar)
        #expect(FocusedElement(role: "AXTextField", subrole: "AXSearchField", names: [], appName: "Finder").isAddressBar)
        // Non-browser AXTextField (even with url/search identifier or empty label) MUST NOT be treated as an address bar
        #expect(!FocusedElement(role: "AXTextField", subrole: "", names: [], identifier: "url-input", appName: "Slack").isAddressBar)
        #expect(!FocusedElement(role: "AXTextField", subrole: "", names: ["Address and search bar"], appName: "Mail").isAddressBar)
        #expect(!FocusedElement(role: "AXTextField", subrole: "", names: [], appName: "Notes").isAddressBar)
        #expect(!FocusedElement(role: "AXComboBox", subrole: "", names: ["Omnibox"], appName: "T3 Code (Beta)").isAddressBar)
        // Web form fields inside browsers MUST NOT be treated as address bars (prevents bare Return form submission)
        for label in ["Email address", "Shipping address", "Billing address", "Location", "Street address", "Home address", "Mailing address", "Postal code", "ZIP code", "IP address", "MAC address"] {
            for browser in ["Google Chrome", "Dia"] {
                let field = FocusedElement(role: "AXTextField", subrole: "", names: ["", label, ""], appName: browser)
                #expect(field.isTextField && !field.isAddressBar, "\(browser): \(label)")
            }
        }
        // Form-field exclusion words override even if combined with an omnibox label
        #expect(!FocusedElement(role: "AXTextField", subrole: "", names: ["Email", "URL"], appName: "Google Chrome").isAddressBar)
        #expect(!FocusedElement(role: "AXTextField", subrole: "", names: ["Billing", "Web Address"], appName: "Dia").isAddressBar)
        // Notes AXTextArea must NOT be treated as an address bar
        let notesBody = FocusedElement(role: "AXTextArea", subrole: "", names: ["Body"], appName: "Notes")
        #expect(notesBody.isTextField && !notesBody.isAddressBar)
        // Webpage textarea or contentEditable AXWebArea in a browser must NOT be treated as an address bar
        let webTextArea = FocusedElement(role: "AXTextArea", subrole: "", names: ["Add a comment"], appName: "Google Chrome")
        #expect(webTextArea.isTextField && !webTextArea.isAddressBar)
        // Labelled web <input type="text"> (e.g. GitHub PR title) in Chrome/Dia must NOT be treated as an address bar
        let prTitleInput = FocusedElement(role: "AXTextField", subrole: "", names: ["", "", "Title"], appName: "Google Chrome")
        #expect(prTitleInput.isTextField && !prTitleInput.isAddressBar)
        let diaWebInput = FocusedElement(role: "AXTextField", subrole: "", names: ["Add a title"], appName: "Dia")
        #expect(diaWebInput.isTextField && !diaWebInput.isAddressBar)
        // T3 Code (Beta) chat box (Electron AXTextArea or AXTextField) must NOT be treated as an address bar
        let t3ChatArea = FocusedElement(role: "AXTextArea", subrole: "", names: ["", "", "Ask Claude..."], appName: "T3 Code (Beta)")
        #expect(t3ChatArea.isTextField && !t3ChatArea.isAddressBar)
        let t3ChatField = FocusedElement(role: "AXTextField", subrole: "", names: ["", "", "Message Claude"], appName: "T3 Code (Beta)")
        #expect(t3ChatField.isTextField && !t3ChatField.isAddressBar)
        let webArea = FocusedElement(role: "AXWebArea", subrole: "", names: ["Google Docs"], appName: "Dia")
        #expect(!webArea.isAddressBar)
        // Non-browser plain text field must NOT be treated as an address bar
        let plainField = FocusedElement(role: "AXTextField", subrole: "", names: ["Subject"], appName: "Mail")
        #expect(plainField.isTextField && !plainField.isAddressBar)
        // Password field inside a browser must NEVER be treated as text or address bar
        let pwInChrome = FocusedElement(role: "AXTextField", subrole: "AXSecureTextField", names: ["Password"], appName: "Google Chrome")
        #expect(!pwInChrome.isTextField && !pwInChrome.isAddressBar)
    }

    @MainActor @Test func finalPayloadIncludesFocusedIsAddressBar() {
        let s = ClientSession(config: SessionConfig())
        let omnibox = VoiceContext(app: BoundApp(pid: 10, name: "Google Chrome"),
                                   focused: FocusedElement(role: "AXTextField", subrole: "", names: ["", "Address and search bar"], appName: "Google Chrome"))
        let notes = VoiceContext(app: BoundApp(pid: 11, name: "Notes"),
                                 focused: FocusedElement(role: "AXTextArea", subrole: "", names: ["Body"], appName: "Notes"))
        #expect(s.finalPayload("youtube", context: omnibox, ax: nil).focused_is_address_bar == true)
        #expect(s.finalPayload("hello", context: notes, ax: nil).focused_is_address_bar == false)
    }

    @MainActor @Test func selectedTextCapturedOnNonEditableCappedAndSkippedOnPasswords() {
        // Non-editable element (e.g. GitHub PR diff / webpage / Terminal) still captures selected text
        let webDiff = AXSearch.focusedSnapshot(
            role: "AXWebArea", subrole: "", names: ["Pull Request #42"], appName: "Dia",
            readSelectedText: { "  func calculateTax() -> Int  \n" }
        )
        #expect(!webDiff.isTextField && webDiff.selectedText == "func calculateTax() -> Int")

        // Password fields (both subrole and role) must NEVER even invoke readSelectedText
        var readCalled = false
        let secureSubrole = AXSearch.focusedSnapshot(
            role: "AXTextField", subrole: "AXSecureTextField", names: ["Password"], appName: "Google Chrome",
            readSelectedText: { readCalled = true; return "super-secret" }
        )
        let secureRole = AXSearch.focusedSnapshot(
            role: "AXSecureTextField", subrole: "", names: ["Password"], appName: "1Password",
            readSelectedText: { readCalled = true; return "super-secret" }
        )
        #expect(!readCalled)
        #expect(secureSubrole.selectedText == nil && secureRole.selectedText == nil)
        // Defense-in-depth on direct FocusedElement init
        let directSecure = FocusedElement(role: "AXTextField", subrole: "AXSecureTextField", names: ["Password"], selectedText: "leak")
        #expect(directSecure.selectedText == nil)

        // 400-character cap and whitespace-only -> nil
        let longText = String(repeating: "x", count: 550)
        let capped = FocusedElement(role: "AXStaticText", subrole: "", names: [], selectedText: "  \(longText)  ")
        #expect(capped.selectedText?.count == 400)
        let blank = FocusedElement(role: "AXWebArea", subrole: "", names: [], selectedText: "   \n\t  ")
        #expect(blank.selectedText == nil)

        // Wire payload includes selected_text when present and omits when empty/secure
        let s = ClientSession(config: SessionConfig())
        let ctxWithSel = VoiceContext(app: BoundApp(pid: 12, name: "Dia"), focused: webDiff)
        let payloadWithSel = s.finalPayload("explain this", context: ctxWithSel, ax: nil)
        #expect(payloadWithSel.selected_text == "func calculateTax() -> Int")
        let ctxBlank = VoiceContext(app: BoundApp(pid: 12, name: "Dia"), focused: blank)
        #expect(s.finalPayload("scroll down", context: ctxBlank, ax: nil).selected_text == nil)
        let ctxManualSecure = VoiceContext(
            app: BoundApp(pid: 12, name: "Dia"),
            focused: FocusedElement(isTextField: false, role: "AXSecureTextField", title: "Password", selectedText: "secret")
        )
        #expect(s.finalPayload("hi", context: ctxManualSecure, ax: nil).selected_text == nil)
    }

    @Test func trackerRemembersTheLastAppThatIsNotUs() {
        var front: BoundApp? = BoundApp(pid: 10, name: "Notes")
        var dead: Set<pid_t> = []
        let t = FrontmostTracker(ownPID: 99, frontmost: { front }, alive: { !dead.contains($0) })
        #expect(t.current()?.name == "Notes")
        front = BoundApp(pid: 99, name: "Skydrift")
        #expect(t.current()?.pid == 10)
        dead = [10]
        #expect(t.current() == nil)
        front = BoundApp(pid: 11, name: "Mail")
        #expect(t.current()?.pid == 11)
    }
}
