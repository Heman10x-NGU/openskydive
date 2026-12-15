import AppKit

// OpenSkydive: a menu-bar app with a pill under the notch.
//
//   OpenSkydive.app                   normal launch
//   FreefallApp --shot NAME [--theme light|dark] [--frame-file PATH] [--png PATH]
//                                     render one surface with sample data (see Shots.swift)
//   FreefallApp --shots [DIR]         render every surface in both appearances

let argv = CommandLine.arguments
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if let i = argv.firstIndex(of: "--shot"), i + 1 < argv.count {
    MainActor.assumeIsolated { Shots.run(name: argv[i + 1], argv: argv) }
} else if let i = argv.firstIndex(of: "--shots") {
    MainActor.assumeIsolated { Shots.runAll(into: i + 1 < argv.count ? argv[i + 1] : "/tmp/openskydive-ui-shots") }
} else {
    let delegate = MainActor.assumeIsolated { AppDelegate() }
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
