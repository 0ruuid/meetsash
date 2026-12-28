import AppKit
@preconcurrency import ScreenCaptureKit
import SashCore

struct FocusWindow: Equatable {
    let id: WindowID
    let pid: pid_t
    let slot: Rect
    let captureSize: CGSize
}

struct FocusScene: Equatable {
    let key: StripKey
    let display: CGDirectDisplayID
    let viewport: Rect
    let windows: [FocusWindow]
}

struct FocusImages {
    let scene: FocusScene
    let background: CGImage
    let pictures: [WindowID: FocusPicture]
    let timestamp: Double
}

struct FocusPicture {
    let image: CGImage
    let timestamp: Double
}

enum FocusCapture {
    private enum Unavailable: Error { case display, window(WindowID), background }

    /// The background shows what lies behind the managed row.
    static func snapshot(_ scene: FocusScene, reusing: [WindowID: FocusPicture]) async throws -> FocusImages {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == scene.display }) else {
            throw Unavailable.display
        }
        let entries = try scene.windows.map { piece in
            guard let window = content.windows.first(where: {
                $0.windowID == piece.id && $0.owningApplication?.processID == piece.pid
            }) else { throw Unavailable.window(piece.id) }
            return (piece, window)
        }
        let excluded = Set(entries.map { $0.0.id })
        let backgroundFilter = SCContentFilter(display: display, excludingWindows: content.windows.filter {
            excluded.contains($0.windowID) || $0.owningApplication?.processID == getpid()
        })
        if #available(macOS 14.2, *) { backgroundFilter.includeMenuBar = false }
        let config = SCStreamConfiguration()
        config.width = Int(scene.viewport.w.rounded())
        config.height = Int(scene.viewport.h.rounded())
        config.sourceRect = CGRect(x: scene.viewport.x - display.frame.minX,
                                   y: scene.viewport.y - display.frame.minY,
                                   width: scene.viewport.w, height: scene.viewport.h)
        config.showsCursor = false
        config.capturesAudio = false
        async let background = SCScreenshotManager.captureImage(contentFilter: backgroundFilter, configuration: config)

        let pictures = await withTaskGroup(of: (WindowID, CGImage?).self) { group in
            for (piece, window) in entries {
                if abs(window.frame.width - piece.captureSize.width) > 2 || abs(window.frame.height - piece.captureSize.height) > 2,
                   reusing[piece.id] != nil { continue }
                group.addTask {
                    if Task.isCancelled { return (piece.id, nil) }
                    let filter = SCContentFilter(desktopIndependentWindow: window)
                    let size = filter.contentRect.size
                    guard abs(size.width - piece.captureSize.width) <= 2, abs(size.height - piece.captureSize.height) <= 2 else {
                        return (piece.id, nil)
                    }
                    let config = SCStreamConfiguration()
                    config.width = Int(piece.captureSize.width.rounded())
                    config.height = Int(piece.captureSize.height.rounded())
                    config.showsCursor = false
                    config.capturesAudio = false
                    config.ignoreShadowsSingleWindow = true
                    config.ignoreGlobalClipSingleWindow = true
                    guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config),
                          usable(image) else { return (piece.id, nil) }
                    return (piece.id, image)
                }
            }
            var pictures = reusing
            for await (id, image) in group {
                if let image { pictures[id] = FocusPicture(image: image, timestamp: CACurrentMediaTime()) }
            }
            return pictures
        }
        let image = try await background
        guard usable(image) else { throw Unavailable.background }
        return FocusImages(scene: scene, background: image, pictures: pictures, timestamp: CACurrentMediaTime())
    }

    private static func usable(_ image: CGImage) -> Bool {
        let size = 24
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        let opaque = stride(from: 3, to: size * size * 4, by: 4).filter { pixels[$0] > 200 }.count
        let lit = stride(from: 0, to: size * size * 4, by: 4).contains {
            pixels[$0] > 8 || pixels[$0 + 1] > 8 || pixels[$0 + 2] > 8
        }
        return opaque > size * size * 9 / 10 && lit
    }
}
