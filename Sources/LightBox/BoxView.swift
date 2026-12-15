import AppKit
import LightBoxCore
import SwiftUI

struct BoxActions {
    var click: (MenuBarItem) -> Void
    var grantAccessibility: () -> Void
    var grantScreenRecording: () -> Void
    var rearrange: () -> Void
}

/// The content of the panel that drops down under the box.
struct BoxView: View {
    @ObservedObject var model: BoxModel
    let actions: BoxActions

    static let maxWidth: CGFloat = 340

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.accessibilityGranted {
                notice(
                    title: "Allow Accessibility access",
                    text: "Light Box needs it to find and click the icons in the box.",
                    button: "Open System Settings…",
                    action: actions.grantAccessibility
                )
            } else if model.items.isEmpty {
                if model.isScanning {
                    Text("Looking for icons…").foregroundStyle(.secondary)
                } else {
                    notice(
                        title: "The box is empty",
                        text: "Show the separator, then hold ⌘ and drag icons to its left. ⌥-clicking the box does the same.",
                        button: "Show Separator",
                        action: actions.rearrange
                    )
                }
            } else {
                FlowLayout(maxWidth: Self.maxWidth, spacing: 2) {
                    ForEach(model.items) { item in
                        ItemButton(item: item, image: model.images[item.id], appIcon: model.appIcon(for: item.pid)) {
                            actions.click(item)
                        }
                    }
                }
                if !model.screenRecordingGranted {
                    Divider()
                    Button("Show real icons (needs Screen Recording)…", action: actions.grantScreenRecording)
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }
        }
        .padding(8)
        .fixedSize()
    }

    private func notice(title: String, text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 260, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button(button, action: action)
        }
        .padding(4)
    }
}

/// One icon in the panel, sized like it is in the menu bar.
private struct ItemButton: View {
    let item: MenuBarItem
    let image: NSImage?
    let appIcon: NSImage
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: max(image.size.width, 16), height: min(image.size.height, 24))
                } else {
                    Image(nsImage: appIcon)
                        .resizable()
                        .frame(width: 18, height: 18)
                        .padding(.horizontal, 5)
                }
            }
            .frame(minWidth: 26, minHeight: 24)
            .background(
                RoundedRectangle(cornerRadius: 5).fill(hovering ? Color.primary.opacity(0.12) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(item.displayName)
        .accessibilityLabel(item.displayName)
    }
}

/// Lays its children out in rows, wrapping at `maxWidth`.
struct FlowLayout: Layout {
    var maxWidth: CGFloat
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = arrange(subviews)
        for (subview, origin) in zip(subviews, layout.origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(_ subviews: Subviews) -> (origins: [CGPoint], size: CGSize) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return MenuBarGeometry.flowLayout(sizes: sizes, maxWidth: maxWidth, spacing: spacing)
    }
}
