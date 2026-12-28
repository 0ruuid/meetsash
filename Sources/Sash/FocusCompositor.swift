import AppKit
import SashCore

/// Scroll presentation and window moves have separate lifetimes.
/// Every new request gets a revision so late focus and frame replies cannot reveal an older layout.
final class FocusCompositor {
    enum Readiness: String { case disabled, permissionRequired, preparing, ready, unsupported, captureUnavailable }

    private final class Transition {
        let scene: FocusScene
        let surface: FocusSurface
        var target: WindowID = 0
        var layout: Strip?
        var destination = [WindowID: Rect]()
        var ends = 0.0
        var timeout = 0.0
        var landed = false
        var focusConfirmed = false
        var matchingSamples = 0
        var commit: DispatchWorkItem?

        init(scene: FocusScene, surface: FocusSurface) { self.scene = scene; self.surface = surface }
    }

    private var transition: Transition?
    private var cache: FocusImages?
    private var requested: FocusScene?
    private var warming: Task<Void, Never>?
    private var generation = 0
    private var revision = 0
    private var failed = false
    private(set) var lastCaptureFailure = ""
    private var lastAttempt = 0.0
    private var lastFallback: String?
    private var timer: Timer?

    var onChange: (() -> Void)?
    var onSelect: ((WindowID) -> Void)?
    var onLand: ((StripKey, Strip, Int) -> Void)?
    var boundsMatch: ((StripKey) -> Bool)?
    var onClose: (() -> Void)?
    var target: WindowID? { transition?.target }
    var active: Bool { transition != nil }
    func ownsApplication(_ pid: pid_t) -> Bool {
        transition?.scene.windows.contains { $0.pid == pid } ?? false
    }
    var layout: Strip? { transition?.layout }
    var activeKey: StripKey? { transition?.scene.key }
    var scene: FocusScene? { transition?.scene }
    var preparedCount: Int { cache?.pictures.count ?? 0 }
    private(set) var starts = 0
    private(set) var reversals = 0
    private(set) var completed = 0
    private(set) var timedOut = 0
    private(set) var lastTimeout = ""
    private(set) var lastHandoffMilliseconds = 0.0
    private(set) var lastLanded: WindowID = 0
    private(set) var lastStartMilliseconds = 0.0

    func readiness(enabled: Bool, scene: FocusScene?) -> Readiness {
        if !enabled { return .disabled }
        if !CGPreflightScreenCaptureAccess() { return .permissionRequired }
        guard let scene else { return .unsupported }
        if let images = ready(scene) {
            if lastFallback != nil { return .unsupported }
            return images.pictures.count == scene.windows.count ? .ready : .preparing
        }
        return failed ? .captureUnavailable : .preparing
    }

    func reportCovered(_ covered: Bool) {
        let value = covered ? "another window is in front" : nil
        if value != lastFallback {
            lastFallback = value
            onChange?()
        }
    }

    func hasImages(for scene: FocusScene) -> Bool { ready(scene) != nil }

    private func ready(_ scene: FocusScene) -> FocusImages? {
        let now = CACurrentMediaTime()
        guard let cache, cache.scene == scene, now - cache.timestamp < 2.0,
              cache.pictures.values.contains(where: { now - $0.timestamp < 12.0 }) else { return nil }
        return cache
    }

    func warm(_ scene: FocusScene) {
        guard !active, CGPreflightScreenCaptureAccess() else { return }
        if requested == scene {
            if warming != nil || CACurrentMediaTime() - lastAttempt < 0.65 { return }
        } else {
            invalidate()
        }
        requested = scene
        lastAttempt = CACurrentMediaTime()
        generation += 1
        let ticket = generation
        let now = CACurrentMediaTime()
        let reused = cache?.scene == scene ? cache?.pictures.filter { now - $0.value.timestamp < 12.0 } ?? [:] : [:]
        warming = Task { @MainActor [weak self] in
            do {
                let images = try await FocusCapture.snapshot(scene, reusing: reused)
                guard let self, self.generation == ticket, !Task.isCancelled else { return }
                self.cache = images
                self.failed = images.pictures.count != scene.windows.count
                self.lastCaptureFailure = self.failed ? "Complete images: \(images.pictures.count)/\(scene.windows.count)" : ""
            } catch {
                guard let self, self.generation == ticket, !Task.isCancelled else { return }
                self.failed = true
                self.lastCaptureFailure = String(describing: error)
            }
            guard let self, self.generation == ticket else { return }
            self.warming = nil
            self.onChange?()
        }
    }

    func invalidate() {
        generation += 1
        warming?.cancel()
        warming = nil
        cache = nil
        requested = nil
        failed = false
        lastCaptureFailure = ""
        lastFallback = nil
    }

    func begin(scene: FocusScene, initial: [WindowID: Rect], destination: [WindowID: Rect],
               required: Set<WindowID>, layout: Strip, duration: Double) -> Bool {
        guard let target = layout.focusedWindow else { return false }
        let started = CACurrentMediaTime()
        let current: Transition
        if let transition {
            guard transition.scene == scene,
                  required.union(transition.surface.visibleWindows).isSubset(of: transition.surface.available) else {
                return false
            }
            if transition.target == target, transition.destination == destination,
               let pending = transition.layout, pending.columns == layout.columns, pending.grid == layout.grid,
               pending.gridWindows == layout.gridWindows, pending.minWidths == layout.minWidths { return true }
            reversals += 1
            current = transition
        } else {
            guard let images = ready(scene) else { return false }
            let fresh = images.pictures.filter { started - $0.value.timestamp < 12.0 }
            guard required.isSubset(of: Set(fresh.keys)) else { return false }
            let surface = FocusSurface(images: FocusImages(scene: scene, background: images.background,
                                                           pictures: fresh, timestamp: images.timestamp),
                                       initial: initial, select: { [weak self] in
                self?.onSelect?($0)
            }, cancel: { [weak self] in self?.cancel() })
            current = Transition(scene: scene, surface: surface)
            transition = current
            starts += 1
        }

        current.commit?.cancel()
        revision += 1
        current.target = target
        current.layout = layout
        current.destination = destination
        current.landed = false
        current.focusConfirmed = false
        current.matchingSamples = 0
        let now = CACurrentMediaTime()
        let seconds = min(0.38, max(0.14, duration))
        current.ends = now + seconds
        current.timeout = current.ends + 0.37
        current.surface.animate(to: destination, order: layout.windows.filter { $0 != target } + [target],
                                duration: seconds)
        lastStartMilliseconds = (CACurrentMediaTime() - started) * 1_000

        let revision = self.revision
        let job = DispatchWorkItem { [weak self, weak current] in
            guard let self, let current, self.transition === current, self.revision == revision else { return }
            current.landed = true
            self.onLand?(scene.key, layout, revision)
        }
        current.commit = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.075, execute: job)
        if timer == nil {
            let sample = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.advance() }
            RunLoop.main.add(sample, forMode: .common)
            timer = sample
        }
        onChange?()
        return true
    }

    func confirm(_ id: WindowID, revision: Int) {
        guard let transition, self.revision == revision, transition.target == id, transition.landed else { return }
        transition.focusConfirmed = true
    }

    private func advance() {
        guard let transition else { return }
        let now = CACurrentMediaTime()
        if transition.landed && boundsMatch?(transition.scene.key) == true {
            transition.matchingSamples += 1
        } else { transition.matchingSamples = 0 }

        if now >= transition.ends, !transition.surface.isAnimating,
           transition.focusConfirmed, transition.matchingSamples >= 2 {
            completed += 1
            lastLanded = transition.target
            lastHandoffMilliseconds = (now - transition.ends) * 1_000
            finish()
        } else if now >= transition.timeout {
            lastTimeout = "focus=\(transition.focusConfirmed) frames=\(transition.matchingSamples) animation=\(transition.surface.isAnimating)"
            timedOut += 1
            finish()
        }
    }

    func cancel() {
        guard transition != nil else { return }
        finish()
    }

    private func finish() {
        guard let previous = transition else { return }
        transition = nil
        timer?.invalidate()
        timer = nil
        previous.commit?.cancel()
        previous.surface.close()
        onClose?()
        onChange?()
    }

    #if DEBUG
    var surfaceNumber: Int? { transition?.surface.number }
    func click(_ id: WindowID) -> Bool { transition?.surface.click(id) ?? false }
    #endif
}
