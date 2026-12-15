import AppKit

MainActor.assumeIsolated {
    // `LightBox --scan` prints what the Accessibility scan sees and exits. Handy for debugging.
    if CommandLine.arguments.contains("--scan") {
        DebugScan.run()
        exit(0)
    }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
    app.run()
}
