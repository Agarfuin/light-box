import AppKit
import ApplicationServices

/// The two macOS privacy permissions the app uses.
///
/// - **Accessibility** (required for the panel): lists other apps' menu bar icons and clicks them.
/// - **Screen Recording** (optional): takes pictures of the icons. Without it the panel shows app icons.
enum Permissions {
    static var accessibility: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that leads to System Settings, if not granted yet.
    static func requestAccessibility() {
        // "AXTrustedCheckOptionPrompt" is the value of kAXTrustedCheckOptionPrompt.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            openSettings(anchor: "Privacy_Accessibility")
        }
    }

    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }

    static func requestScreenRecording() {
        if !CGRequestScreenCaptureAccess() {
            openSettings(anchor: "Privacy_ScreenCapture")
        }
    }

    static func openSettings(anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
