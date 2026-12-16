import AppKit
import LightBoxCore
import ScreenCaptureKit

/// Takes pictures of menu bar icons with ScreenCaptureKit. Needs Screen Recording permission.
///
/// On macOS 26+ one MenuBarAgent window holds the whole bar; on older macOS each icon has its own small
/// window. Either way the capturer finds the status-level window that contains the item and captures just
/// the item's rectangle out of it. Icons that are off screen can't be pictured this way.
@MainActor
final class ItemImageCapturer {

    /// Returns pictures keyed by item id. Items not inside any status window, or whose picture comes back
    /// empty, are left out.
    func capture(_ items: [MenuBarItem]) async -> [String: NSImage] {
        guard Permissions.screenRecording, !items.isEmpty else { return [:] }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            Log.capture.error("SCShareableContent failed: \(error.localizedDescription, privacy: .public)")
            return [:]
        }

        let statusLevel = Int(CGWindowLevelForKey(.statusWindow))
        let windows = content.windows.filter { $0.windowLayer == statusLevel && $0.frame.width >= 1 }
        let screens = NSScreen.screens.map { (MenuBarGeometry.flip($0.frame, primaryScreenHeight: Screens.primaryHeight), $0.backingScaleFactor) }

        var images: [String: NSImage] = [:]
        for item in items {
            // The smallest status window that fully contains the item.
            guard let window = windows
                .filter({ $0.frame.insetBy(dx: -1, dy: -1).contains(item.frame) })
                .min(by: { $0.frame.width < $1.frame.width })
            else {
                Log.capture.debug("No window contains \(item.id, privacy: .public) at \(String(describing: item.frame), privacy: .public)")
                continue
            }
            let source = item.frame.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
            // The display the icon is on: a 1x external display next to a 2x built-in one.
            let scale = screens.first { $0.0.contains(CGPoint(x: item.frame.midX, y: item.frame.midY)) }?.1
                ?? NSScreen.main?.backingScaleFactor ?? 2
            let config = SCStreamConfiguration()
            config.sourceRect = source
            config.width = max(1, Int(source.width * scale))
            config.height = max(1, Int(source.height * scale))
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            do {
                let cgImage = try await SCScreenshotManager.captureImage(
                    contentFilter: SCContentFilter(desktopIndependentWindow: window),
                    configuration: config
                )
                if Self.isBlank(cgImage) {
                    Log.capture.debug("Blank picture for \(item.id, privacy: .public)")
                    continue
                }
                images[item.id] = NSImage(cgImage: cgImage, size: source.size)
            } catch {
                Log.capture.error("Capture failed for \(item.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        Log.capture.debug("Captured \(images.count) of \(items.count) icons")
        return images
    }

    /// True when no pixel is meaningfully opaque.
    static func isBlank(_ image: CGImage) -> Bool {
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return true }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return false }
        return !stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] > 16 }
    }
}
