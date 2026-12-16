import Foundation
import Testing
@testable import FreefallCore

/// The commands the client runs itself, the glide plan and the brain launch contract.
@Suite struct NativeCommandTests {
    func cmd(_ s: String, w: Int? = nil, h: Int? = nil) -> Command? { CommandParser.parse(s, width: w, height: h)?.command }
    func rejected(_ s: String, w: Int? = nil, h: Int? = nil) -> String? {
        if case .rejected(let r)? = CommandParser.parse(s, width: w, height: h)?.result { return r }
        return nil
    }

    @Test func parsesTheNewVerbs() {
        #expect(cmd(#"box 10 20 300 40 "Click here, then 5""#) == .box(x: 10, y: 20, w: 300, h: 40, text: "Click here, then 5"))
        #expect(cmd("box 10, 20, 300, 40") == .box(x: 10, y: 20, w: 300, h: 40, text: nil))
        #expect(cmd(#"box(10, 20, 300, 40, "hi")"#) == .box(x: 10, y: 20, w: 300, h: 40, text: "hi"))
        #expect(cmd(#"label 5 6 "7 items""#) == .label(x: 5, y: 6, text: "7 items"))
        #expect(cmd("copy_region 1 2 30 40") == .copyRegion(x: 1, y: 2, w: 30, h: 40))
        for layout in TileLayout.allCases { #expect(cmd("tile \(layout.rawValue)") == .tile(layout: layout.rawValue)) }
        #expect(cmd("tile LEFT") == .tile(layout: "left"))
        #expect(cmd(#"open_app "Visual Studio Code""#) == .openApp(name: "Visual Studio Code"))
        #expect(cmd("open_app Notes") == .openApp(name: "Notes"))
    }

    @Test func rejectsBadNewVerbs() {
        #expect(rejected("box 1 2 3") == "box needs X Y W H")
        #expect(rejected("box 1 2 0 5") == "box needs positive W H")
        #expect(rejected("box 2000 2 5 5", w: 1280, h: 800) == "box point outside screenshot")
        #expect(rejected("label 1 2") == "label needs text")
        #expect(rejected(#"label 1 2 "\#(String(repeating: "a", count: 201))""#) != nil)
        #expect(rejected("copy_region 1 2 3") == "copy_region needs X Y W H")
        #expect(rejected("copy_region 1 2 -3 4") == "copy_region needs positive W H")
        #expect(rejected("tile diagonal") == "tile needs left|right|max|main")
        #expect(CommandParser.parse("Label the chart for me") == nil)
        #expect(CommandParser.parse("Tile the windows") == nil)
        #expect(CommandParser.parse("Box office numbers are up") == nil)
        #expect(CommandParser.parse("Open the door") == nil)
    }

    @Test(arguments: ["/bin/sh", "../Notes", "https://evil.example", "file:///Applications/Notes.app", "Notes; rm -rf ~", "$(id)", "`id`",
                      "Notes | cat", "a\\b", "-a Terminal", ".hidden", "Notes\nTerminal", "", "x & y", "~/evil", "*"])
    func appNamesThatAreNotNamesAreRefused(_ name: String) {
        #expect(!AppName.isSafe(name))
        #expect(AppName.match(name, in: [name]) == nil)
    }

    @Test func appNamesMatchExactlyIgnoringCase() {
        let installed = ["Notes", "Notes Pro", "Safari"]
        #expect(AppName.match("notes", in: installed) == "Notes")
        #expect(AppName.match("Note", in: installed) == nil)
        #expect(AppName.match("Saf", in: installed) == nil)
    }

    @Test(arguments: [("chrome", "Google Chrome"), ("Settings", "System Settings"), ("system preferences", "System Settings"),
                      ("preferences", "System Settings"), ("VSCode", "Visual Studio Code"), ("vs code", "Visual Studio Code"),
                      ("code", "Visual Studio Code"), ("iterm", "iTerm"), ("calc", "Calculator")])
    func aliasesFindInstalledAppsOnly(_ alias: String, _ app: String) {
        #expect(AppName.match(alias, in: ["Safari", app]) == app)
        #expect(AppName.match(alias, in: ["Safari"]) == nil)
    }

    @Test func spacesDoNotMatter() {
        let installed = ["VoiceMemos", "FindMy", "ChatGPT", "\u{200E}WhatsApp", "Notes", "No Tes", "C++", "+"]
        for (said, app) in [("voice memos", "VoiceMemos"), ("Find My", "FindMy"), ("chat gpt", "ChatGPT"), ("whatsapp", "\u{200E}WhatsApp"), ("notes", "Notes")] {
            #expect(AppName.match(said, in: installed) == app, "\(said)")
        }
        for said in ["n otes", "voice", "-", "."] { #expect(AppName.match(said, in: installed) == nil, "\(said)") }  // two fit, or none
    }

    @Test func anAppReallyCalledLikeAnAliasWins() {
        #expect(AppName.match("code", in: ["Visual Studio Code", "Code"]) == "Code")
    }

    @Test func improvedAppNameMatchingHandlesBrowsersAliasesAndChannelTags() {
        let installed = ["Google Chrome", "Dia", "T3 Code (Beta)", "Visual Studio Code", "Safari", "Notes", "Brave Browser"]
        #expect(AppName.match("Chrome browser", in: installed) == "Google Chrome")
        #expect(AppName.match("Google Chrome browser", in: installed) == "Google Chrome")
        #expect(AppName.match("Dia browser", in: installed) == "Dia")
        #expect(AppName.match("Diya", in: installed) == "Dia")
        #expect(AppName.match("Diya browser", in: installed) == "Dia")
        #expect(AppName.match("T3", in: installed) == "T3 Code (Beta)")
        #expect(AppName.match("T3 Code", in: installed) == "T3 Code (Beta)")
        #expect(AppName.match("T3 Code app", in: installed) == "T3 Code (Beta)")
        #expect(AppName.match("VS Code", in: installed) == "Visual Studio Code")
        #expect(AppName.match("Notes app", in: installed) == "Notes")
        #expect(AppName.match("Notes application", in: installed) == "Notes")
        #expect(AppName.match("Brave Browser", in: installed) == "Brave Browser")
        // Installed only: Diya does not match when Dia is absent.
        #expect(AppName.match("Diya", in: ["Safari", "Notes"]) == nil)
        #expect(AppName.match("Diya browser", in: ["Safari", "Notes"]) == nil)
        // Exact app beats parenthesized variant when both are installed.
        #expect(AppName.match("T3 Code", in: ["T3 Code", "T3 Code (Beta)"]) == "T3 Code")
        // Channel-tagged alias still resolves when only the stable (non-Beta) bundle is installed.
        #expect(AppName.match("T3 Code (Beta)", in: ["T3 Code"]) == "T3 Code")
        // Generic suffixes alone or with unknown prefixes must not false-positive.
        for bad in ["browser", "app", "application", "Unknown browser", "Fake app", "Note app"] {
            #expect(AppName.match(bad, in: installed) == nil, "\(bad)")
        }
    }

    @Test func openURLParsesLineAndStructuredWirePayloads() throws {
        #expect(cmd(#"open_url "https://youtube.com""#) == .openURL(url: "https://youtube.com", app: nil))
        #expect(cmd("open_url https://example.com/search?q=swift") == .openURL(url: "https://example.com/search?q=swift", app: nil))
        #expect(cmd(#"open_url "https://youtube.com" "Google Chrome""#) == .openURL(url: "https://youtube.com", app: "Google Chrome"))
        #expect(cmd(#"open_url("https://youtube.com", "Dia")"#) == .openURL(url: "https://youtube.com", app: "Dia"))
        #expect(cmd(#"open_url "http://localhost:3000/app" app="Safari""#) == .openURL(url: "http://localhost:3000/app", app: "Safari"))
        #expect(Command.openURL(url: "https://youtube.com", app: nil).verb == "open_url")
        #expect(Command.openURL(url: "https://youtube.com", app: nil).isMutating)

        // Structured JSON wire payload (`verb` + `args`, with or without `line`).
        #expect(Command.parse(verb: "open_url", args: ["url": "https://youtube.com"]) == .command(.openURL(url: "https://youtube.com", app: nil)))
        #expect(Command.parse(verb: "open_url", args: ["url": "https://youtube.com", "app": "Google Chrome"]) == .command(.openURL(url: "https://youtube.com", app: "Google Chrome")))
        let wire = try JSONDecoder().decode(WireCommand.self, from: Data(#"{"cmd_id":"u1","verb":"open_url","args":{"url":"https://youtube.com","app":"Dia"},"mode":"background"}"#.utf8))
        #expect(wire.verb == "open_url" && wire.args?["url"]?.string == "https://youtube.com" && wire.args?["app"]?.string == "Dia" && wire.line == "")
    }

    @Test(arguments: [
        "javascript:alert(1)",
        "JAVASCRIPT:void(0)",
        "file:///etc/passwd",
        "data:text/html,<script>alert(1)</script>",
        "ssh://user@host",
        "ftp://example.com/file",
        "tel:5551234",
        "mailto:test@example.com",
        "https://",
        "http:///no-host",
        "youtube.com",
        "",
        "https://example.com\nfoo",
    ])
    func openURLRejectsUnsafeOrInvalidURLs(_ badURL: String) {
        #expect(SafeURL.validate(badURL) == nil)
        #expect(Command.parse(verb: "open_url", args: ["url": .string(badURL)]) == .rejected("bad_url"))
        if !badURL.contains("\n") {
            #expect(rejected(#"open_url "\#(badURL)""#) == "bad_url")
        }
    }

    @Test func browserAppsRecognizesKnownBrowsersWithoutFalsePositives() {
        for browser in ["Google Chrome", "Chrome", "Dia", "Safari", "Arc", "Brave Browser", "Firefox", "Microsoft Edge", "Orion", "Zen", "Zen Browser", "Opera", "Vivaldi", "Comet", "Dia (Beta)"] {
            #expect(BrowserApps.isBrowser(browser), "\(browser)")
        }
        for other in ["Notes", "Diagram", "Archive Utility", "T3 Code (Beta)", "Visual Studio Code", "Terminal", ""] {
            #expect(!BrowserApps.isBrowser(other), "\(other)")
        }
    }

    // MARK: Mouse speed

    let m = Mapping(shotW: 1000, shotH: 1000, display: DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 1000, heightPt: 1000, scale: 1))

    @Test func fastJumpsWithoutAnyDelay() throws {
        var held = HeldState()
        let click = try EventPlanner.plan(.click(x: 500, y: 500, button: .left, count: 1), mapping: m, held: &held)
        let fast = EventPlanner.paced(click, speed: .fast, from: (0, 0))
        #expect(fast == click && !fast.contains { $0.kind == .sleep })
    }

    @Test func slowGlidesFor180msThenClicksAtTheSamePoint() throws {
        var held = HeldState()
        let click = try EventPlanner.plan(.click(x: 500, y: 250, button: .left, count: 1), mapping: m, held: &held)
        let slow = EventPlanner.paced(click, speed: .slow, from: (0, 0))
        #expect(slow.filter { $0.kind == .sleep }.map(\.ms).reduce(0, +) == 180)
        let moves = slow.filter { $0.kind == .mouseMove }
        #expect(moves.count == EventPlanner.glideSteps)
        #expect(zip(moves, moves.dropFirst()).allSatisfy { $0.x! < $1.x! && $0.y! < $1.y! })
        #expect(moves.last == click[0])
        #expect(Array(slow.suffix(2)) == Array(click.suffix(2)))
        // Already there: no glide. Typing: no glide.
        #expect(EventPlanner.paced(click, speed: .slow, from: (500.5, 250.5)) == click)
        let typed = try EventPlanner.plan(.type(text: "hi"), mapping: nil, held: &held)
        #expect(EventPlanner.paced(typed, speed: .slow, from: (0, 0)) == typed)
    }

    @Test func slowMoveWhileHoldingStaysADrag() throws {
        var held = HeldState()
        held.button = .left
        let move = try EventPlanner.plan(.move(x: 300, y: 300), mapping: m, held: &held)
        #expect(EventPlanner.paced(move, speed: .slow, from: (0, 0)).allSatisfy { $0.kind == .mouseDrag || $0.kind == .sleep })
    }

    // MARK: Brain launch contract

    @Test func tokensAre32RandomBytesInHex() {
        let a = BrainLaunch.newToken(), b = BrainLaunch.newToken()
        #expect(a.count == 64 && a != b && a.allSatisfy(\.isHexDigit))
    }

    @Test func readsThePortOnlyFromACompleteReadyLine() {
        #expect(BrainLaunch.readyPort(in: "starting\nOPENSKYDIVE_READY port=51234\nmore") == 51234)
        #expect(BrainLaunch.readyPort(in: "OPENSKYDIVE_READY port=512") == nil)  // still being written
        #expect(BrainLaunch.readyPort(in: "heard: OPENSKYDIVE_READY port=1\n") == nil)
        #expect(BrainLaunch.readyPort(in: "OPENSKYDIVE_READY port=99999\n") == nil)
        #expect(BrainLaunch.readyPort(in: "OPENSKYDIVE_READY port=0\n") == nil)
        #expect(BrainLaunch.readyPort(in: "") == nil)
    }

    @Test func onlyTheDefaultURLGetsAFreePort() {
        #expect(BrainLaunch.launchPort(brainURL: Freefall.defaultBrainURL, port: 8765) == 0)
        #expect(BrainLaunch.launchPort(brainURL: "ws://127.0.0.1:9000/v1/session", port: 9000) == 9000)
        #expect(BrainLaunch.sessionURL(host: "127.0.0.1", port: 51234)?.absoluteString == "ws://127.0.0.1:51234/v1/session")
    }

    // MARK: Wire

    @Test func axResultTruncatedIsOptionalOnTheWire() throws {
        let old = try JSONDecoder().decode(AXResult.self, from: Data(#"{"query_id":"a","elements":[]}"#.utf8))
        #expect(!old.truncated)
        let v = try JSONValue.from(AXResult(queryID: "a", app: nil, elements: [], truncated: true))
        #expect(v["truncated"]?.bool == true)
    }

    @Test func finalTextUsesTheSharedFieldNames() throws {
        let ax = AXResult(queryID: "utt_1", app: "Notes", elements: [AXElementInfo(role: "AXButton", title: "Search", x: 1, y: 2, w: 3, h: 4)])
        let p = InputTextFinal(text: "click Search", focusedIsText: true, focusedRole: "AXTextArea", appName: "Notes", appPID: 42, axSnapshot: ax)
        let v = try JSONValue.from(p)
        #expect(v.object.map { Set($0.keys) } == ["text", "focused_is_text", "focused_role", "app_name", "app_pid", "ax_snapshot"])
        #expect(try v.decode(InputTextFinal.self) == p)
        #expect(EventType.inputTextFinal == "input.text.final" && EventType.inputBargeIn == "input.barge_in")
        #expect(EventType.authChatGPTStatus == "auth.chatgpt.status" && EventType.authChatGPTLogin == "auth.chatgpt.login")
        let withAddr = InputTextFinal(text: "open youtube", focusedIsText: true, focusedRole: "AXTextField",
                                      appName: "Google Chrome", focusedIsAddressBar: true)
        let encoded = try JSONValue.from(withAddr)
        #expect(encoded["focused_is_address_bar"]?.bool == true)
        #expect(try encoded.decode(InputTextFinal.self) == withAddr)
        let legacy = try JSONDecoder().decode(InputTextFinal.self, from: Data(#"{"text":"hi","focused_is_text":false,"focused_role":"","app_name":"Notes"}"#.utf8))
        #expect(legacy.focused_is_address_bar == nil)
    }
}
