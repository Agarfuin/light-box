import AppKit
import Combine
import LightBoxCore
import SwiftUI

/// The borderless dropdown panel that hangs under the box icon.
/// Closes on a click outside, on Esc, or when the box is clicked again.
@MainActor
final class BoxPanel: NSPanel {
    var onDismiss: (() -> Void)?

    private let hosting: NSHostingView<BoxView>
    private var anchor: CGRect = .zero
    /// When the panel last closed. On macOS 26+ a click on the box reaches the "clicked elsewhere" monitor
    /// first (the menu bar belongs to another process), so the box's own click must not reopen the panel.
    private(set) var lastDismissal: Date = .distantPast
    private var monitors: [Any] = []
    private var modelObservation: AnyCancellable?

    init(model: BoxModel, actions: BoxActions) {
        hosting = NSHostingView(rootView: BoxView(model: model, actions: actions))
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)

        isFloatingPanel = true
        level = .popUpMenu
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        let background = NSVisualEffectView()
        background.material = .menu
        background.state = .active
        background.blendingMode = .behindWindow
        background.wantsLayer = true
        background.layer?.cornerRadius = 10
        background.layer?.masksToBounds = true

        hosting.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: background.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: background.bottomAnchor),
        ])
        contentView = background

        // Resize and re-anchor whenever the content changes.
        modelObservation = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.reposition() }
        }
    }

    override var canBecomeKey: Bool { true }

    func show(below anchor: CGRect) {
        self.anchor = anchor
        reposition()
        orderFrontRegardless()
        makeKey()
        installMonitors()
    }

    func dismiss() {
        guard isVisible else { return }
        lastDismissal = Date()
        orderOut(nil)
        removeMonitors()
        onDismiss?()
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }

    func reposition() {
        guard anchor != .zero else { return }
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? anchor
        let origin = MenuBarGeometry.panelOrigin(anchor: anchor, panelSize: size, visibleFrame: visible)
        setFrame(NSRect(origin: origin, size: size), display: true)
        invalidateShadow()
    }

    private func installMonitors() {
        removeMonitors()
        // Clicks in other apps.
        if let global = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown],
            handler: { [weak self] _ in
                guard let self else { return }
                // A click on the box itself is handled by the box (it toggles the panel).
                if self.anchor.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) { return }
                self.dismiss()
            }
        ) {
            monitors.append(global)
        }
        // Esc while the panel is key.
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.keyDown], handler: { [weak self] event in
            if event.keyCode == 53 { self?.dismiss(); return nil }
            return event
        }) {
            monitors.append(local)
        }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }
}
