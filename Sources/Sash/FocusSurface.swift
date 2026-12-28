import AppKit
import SashCore

/// The opaque viewport stays in front while the real windows apply their final frames.
final class FocusSurface {
    private final class Content: NSView {
        var pressed: ((CGPoint) -> Void)?
        var otherInput: (() -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { pressed?(convert(event.locationInWindow, from: nil)) }
        override func rightMouseDown(with event: NSEvent) { otherInput?() }
        override func scrollWheel(with event: NSEvent) { otherInput?() }
    }

    private let panel = OverlayPanel(clickable: true, level: .floating)
    private let view: Content
    private let viewport: Rect
    private var layers = [WindowID: CALayer]()
    private var order = [WindowID]()
    var available: Set<WindowID> { Set(layers.keys) }

    init(images: FocusImages, initial: [WindowID: Rect], select: @escaping (WindowID) -> Void, cancel: @escaping () -> Void) {
        viewport = images.scene.viewport
        let bounds = Flip.ns(viewport)
        view = Content(frame: CGRect(origin: .zero, size: bounds.size))
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        view.layer?.contents = images.background
        for window in images.scene.windows {
            guard let image = images.pictures[window.id]?.image else { continue }
            let layer = CALayer()
            layer.contents = image
            layer.cornerRadius = 8
            layer.masksToBounds = true
            layer.opacity = 0
            if let frame = initial[window.id] {
                layer.frame = local(frame)
                layer.opacity = 1
            }
            layers[window.id] = layer
            order.append(window.id)
            view.layer?.addSublayer(layer)
        }
        view.pressed = { [weak self] point in
            guard let self else { return }
            if let id = self.order.reversed().first(where: {
                guard let layer = self.layers[$0] else { return false }
                let current = layer.presentation() ?? layer
                return current.opacity >= 0.45 && current.frame.contains(point)
            }) { select(id) }
            else { cancel() }
        }
        view.otherInput = cancel
        panel.collectionBehavior = [.moveToActiveSpace, .stationary, .ignoresCycle, .fullScreenNone]
        panel.isOpaque = true
        panel.backgroundColor = .black
        panel.contentView = view
        panel.setFrame(bounds, display: false)
        panel.orderFrontRegardless()
        CATransaction.flush()
    }

    private func local(_ frame: Rect) -> CGRect {
        let bounds = Flip.ns(viewport)
        return Flip.ns(frame).offsetBy(dx: -bounds.minX, dy: -bounds.minY)
    }

    var visibleWindows: Set<WindowID> {
        Set(layers.compactMap { id, layer in
            let visible = layer.presentation() ?? layer
            return visible.opacity > 0 && visible.frame.intersects(view.bounds) ? id : nil
        })
    }

    var isAnimating: Bool {
        layers.values.contains { layer in
            guard let shown = layer.presentation() else { return false }
            let a = shown.frame, b = layer.frame
            return abs(shown.opacity - layer.opacity) > 0.015 ||
                max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.width - b.width), abs(a.height - b.height)) > 1
        }
    }

    func animate(to destination: [WindowID: Rect], order: [WindowID], duration: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let stacking = order + self.order.filter { !order.contains($0) }
        self.order = stacking
        for (index, id) in stacking.enumerated() {
            guard let layer = layers[id] else { continue }
            let presentation = layer.presentation() ?? layer
            let since = presentation.opacity
            let from = presentation.frame
            layer.removeAllAnimations()
            let target = destination[id].map(local) ?? from
            let opacity: Float = destination[id] == nil ? 0 : 1
            layer.frame = target
            layer.opacity = opacity
            layer.zPosition = CGFloat(index)
            guard duration > 0 else { continue }
            if since > 0, from != target {
                let center = CGPoint(x: from.midX, y: from.midY)
                layer.add(animation("position", from: NSValue(point: center),
                                    to: NSValue(point: layer.position), duration: duration), forKey: "position")
                if from.size != target.size {
                    layer.add(animation("bounds", from: NSValue(rect: CGRect(origin: .zero, size: from.size)),
                                        to: NSValue(rect: layer.bounds), duration: duration), forKey: "bounds")
                }
            }
            if opacity != since {
                layer.add(animation("opacity", from: since, to: opacity, duration: duration), forKey: "opacity")
            }
        }
        CATransaction.commit()
        CATransaction.flush()
    }

    private func animation(_ key: String, from: Any, to: Any, duration: Double) -> CABasicAnimation {
        let motion = CABasicAnimation(keyPath: key)
        motion.fromValue = from
        motion.toValue = to
        motion.duration = duration
        motion.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        return motion
    }

    func close() {
        panel.orderOut(nil)
        for layer in layers.values { layer.removeAllAnimations() }
        view.pressed = nil
        view.otherInput = nil
    }

    #if DEBUG
    var number: Int { panel.windowNumber }

    func click(_ id: WindowID) -> Bool {
        guard let layer = layers[id] else { return false }
        let visible = (layer.presentation() ?? layer).frame.intersection(view.bounds)
        guard !visible.isNull, visible.width >= 10,
              let event = NSEvent.mouseEvent(with: .leftMouseDown,
                                            location: CGPoint(x: visible.midX, y: visible.midY),
                                            modifierFlags: [], timestamp: CACurrentMediaTime(),
                                            windowNumber: panel.windowNumber, context: nil,
                                            eventNumber: 0, clickCount: 1, pressure: 1) else { return false }
        panel.sendEvent(event)
        return true
    }
    #endif
}
