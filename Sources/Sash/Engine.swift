import AppKit
import SashCore

/// A strip belongs to one display and one macOS Space, so Mission Control keeps working as usual.
struct StripKey: Hashable { var display: String; var space: UInt64 }

final class ManagedWindow {
    enum State { case tiled, floating, away }   // away: minimized, hidden or in native full screen
    let id: WindowID
    let app: AppProxy
    var title: String
    let standard: Bool
    var state: State
    var key: StripKey
    /// Where the window was before Sash touched it.
    var original: Rect
    /// Last frame sent to the app.
    var written: Rect?
    var retries = 0
    var sizeRetries = 0
    /// Last given a size that reached past the screen's edge, which macOS cuts off there.
    var trimmed = false
    /// Slot to return to after being minimized, hidden or full screen.
    var returnIndex: Int?
    var returnWidth: ColumnWidth?
    init(_ i: WindowInfo, app: AppProxy, state: State, key: StripKey) {
        id = i.id; self.app = app; title = i.title; standard = i.standard; self.state = state; self.key = key; original = i.frame
    }
}

private final class StripState {
    var strip: Strip
    var slots: [WindowID: Strip.Slot] = [:]
    var scroll = Spring(0)
    /// Leftover distance from a window's previous spot, eased to zero after a rearrangement.
    var drift: [WindowID: (x: Spring, y: Spring)] = [:]
    var raw: [WindowID: Rect] = [:]
    var shown: [WindowID: Strip.Placement] = [:]
    var swiping = false
    var raisedFloat = false
    /// Distance the picture still trails the fingers, which evens out trackpad events that arrive irregularly.
    var trail = 0.0
    /// Where the row is drawn right now.
    var position: Double { scroll.value + trail }
    var settled = true
    init(_ s: Strip) { strip = s }
}

struct DisplayInfo { var id: String; var screen: NSScreen; var full: Rect; var area: Rect }

/// What the menu-bar board and Settings show.
struct Snapshot: Equatable {
    struct Item: Equatable, Identifiable { var id: WindowID; var pid: pid_t; var title: String }
    var running = false
    var items: [Item] = []
    var focused: WindowID?
    var ratio: Double?
    var grid: GridShape?
    var floating = false
    var unmanageable: [String] = []
}

/// Keeps real windows in line with the layout model. Lives on the main thread; anything that talks to another
/// app happens on that app's own queue.
final class Engine: NSObject, ObservableObject {
    @Published private(set) var snapshot = Snapshot()

    private let store: ConfigStore
    private var config: Config { store.config }
    private(set) var running = false
    private var apps: [pid_t: AppProxy] = [:]
    private var windows: [WindowID: ManagedWindow] = [:]
    private var strips: [StripKey: StripState] = [:]
    private var displays: [DisplayInfo] = []
    private var visible: [String: StripKey] = [:]      // display -> strip on screen
    private var focused: WindowID?
    private var lastKey: StripKey?
    private var forcedFloat = Set<WindowID>()
    private var forcedTile = Set<WindowID>()
    private var unmanageable = Set<String>()

    private let compositor = FocusCompositor()
    private var coverMonitor: Any?
    private var captureProbe: Double = 0
    private var committingComposite = false
    private var queuedNavigation: (key: StripKey, layout: Strip, work: DispatchWorkItem)?
    private var ticker: CADisplayLink?
    private var lastTick = 0.0
    /// Apps with a visible window in motion. The next step waits until each has started on the last one, so neighbours stay together.
    private var pace: [pid_t: AppProxy] = [:]
    /// Apps that are too busy to wait for, until they catch up. Everyone else moves on, and they follow at their own speed.
    private var excused = Set<pid_t>()
    /// Windows Sash has moved at least once.
    private var touched = Set<WindowID>()
    /// Moves sent right at a screen refresh land on either side of it at random, which leaves neighbours one refresh
    /// apart. Sent half a refresh later, they show up together.
    private var beat = 0.0
    /// Focus waiting for the row to come to rest.
    private var heldFocus: (id: WindowID, ticket: Int, since: Double)?
    /// Original frames outlive the window records, which can be dropped and found again.
    private var originals: [WindowID: Session.Original] = [:]
    private var tickerDisplay = ""
    private var animating: Bool { ticker?.isPaused == false }

    private var focusTicket = 0
    private var focusTarget: (id: WindowID, until: Double)?
    private var handled: WindowID?                      // window being dragged or resized by hand
    private var mouseUpAt = 0.0
    private var mouseDownPoint: NSPoint?
    private var mouseFocusIntent: (id: WindowID, until: Double)?
    private var mouseDragObserved = false
    private var monitors: [Any] = []
    private var verifyPending = false
    private var savePending = false
    private var publishPending = false
    private var boot: [(AppProxy, [WindowInfo], WindowID?)]?
    private var bootWaiting = Set<pid_t>()
    /// Apps that had not answered when the first row was laid out. Their windows still get their proper place.
    private var latecomers: (pids: Set<pid_t>, session: Session?) = ([], nil)
    /// macOS "Reduce motion": windows go straight to their places.
    private var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private var animationMs: Double { reduceMotion ? 0 : config.animationMs }

    private let border = FocusBorder()
    private let shade = DimShade()
    private let miniMap = MiniMap()
    private var tabBars: [WindowID: TabBar] = [:]

    /// Limits Sash to certain apps, for trying it out: SASH_ONLY=com.apple.TextEdit,com.apple.Notes
    private let only = ProcessInfo.processInfo.environment["SASH_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }

    init(store: ConfigStore) { self.store = store; super.init() }

    // Replaceable so tests can drag windows without taking the real pointer.
    var pointerHeld: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    var pointerAt: () -> NSPoint = { NSEvent.mouseLocation }
    private(set) var tickStats = (count: 0, total: 0.0, worst: 0.0)
    private(set) var slowTicks: [String] = []

    private var now: Double { CACurrentMediaTime() }

    // MARK: Starting and stopping

    func start() {
        guard !running, AXIsProcessTrusted() else { return }
        running = true
        compositor.onChange = { [weak self] in
            self?.resumeQueuedNavigation()
            self?.objectWillChange.send()
        }
        compositor.onSelect = { [weak self] id in self?.pick(id) }
        compositor.onLand = { [weak self] key, layout, revision in
            self?.landComposite(key: key, layout: layout, revision: revision)
        }
        compositor.boundsMatch = { [weak self] key in self?.compositeBoundsMatch(key) ?? false }
        compositor.onClose = { [weak self] in
            self?.refreshOverlays()
            self?.warmComposite(force: true)
        }
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)
        refreshDisplays()
        styleOverlays()
        let w = NSWorkspace.shared.notificationCenter
        w.addObserver(self, selector: #selector(appLaunched), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        w.addObserver(self, selector: #selector(appQuit), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        w.addObserver(self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        w.addObserver(self, selector: #selector(appHidden), name: NSWorkspace.didHideApplicationNotification, object: nil)
        w.addObserver(self, selector: #selector(appHidden), name: NSWorkspace.didUnhideApplicationNotification, object: nil)
        w.addObserver(self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        w.addObserver(self, selector: #selector(screensChanged), name: NSWorkspace.didWakeNotification, object: nil)
        for n in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                  NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            w.addObserver(self, selector: #selector(lockChanged), name: n, object: nil)
        }
        for n in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(lockChanged), name: .init(n), object: nil, suspensionBehavior: .deliverImmediately)
        }
        w.addObserver(self, selector: #selector(motionChanged), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        motionChanged()
        frozen = Self.screenIsUnavailable
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp], handler: { [weak self] event in
            switch event.type {
            case .leftMouseDown: self?.mouseDown()
            case .leftMouseDragged: self?.mouseDragged()
            case .leftMouseUp: self?.mouseUp()
            default: break
            }
        }) { monitors.append(m) }
        updateHoverMonitor()
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in self?.warmComposite() }) {
            coverMonitor = m
        }

        // Collect every app's windows first, so the starting row follows the order they already have on screen.
        // Each app answers on its own queue. A stuck one is left behind and joins when it wakes up.
        boot = []
        for a in NSWorkspace.shared.runningApplications { add(a) }
        bootWaiting = Set(apps.keys)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.finishBoot() }
        if apps.isEmpty { finishBoot() }
        if frozen { lockChanged() }
        publish()
    }

    @objc private func motionChanged() {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion { resetComposite() }
    }

    /// Hands every window back its original frame.
    func stop(wait: Bool = false) {
        guard running else { return }
        resetComposite()
        if let coverMonitor { NSEvent.removeMonitor(coverMonitor) }
        coverMonitor = nil
        cancelSwipe()
        saveSession(clean: true)
        running = false
        boot = nil; latecomers = ([], nil)
        ticker?.invalidate(); ticker = nil
        pace = [:]; excused = []
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        monitors.forEach(NSEvent.removeMonitor); monitors = []; hoverMonitor = nil
        mouseDownPoint = nil; mouseFocusIntent = nil; mouseDragObserved = false; mouseUpAt = 0
        border.hide(); shade.hide(); miniMap.hideNow()
        tabBars.values.forEach { $0.hide() }; tabBars = [:]

        let group = DispatchGroup()
        for (pid, app) in apps {
            var frames: [WindowID: Rect] = [:]
            for w in windows.values where w.app.pid == pid && touched.contains(w.id) { frames[w.id] = onScreen(w.original) }
            if !frames.isEmpty { app.restore(frames, group: group) }
        }
        if wait { _ = group.wait(timeout: .now() + 1.5) }
        let old = Array(apps.values)
        apps = [:]; windows = [:]; strips = [:]; visible = [:]; touched = []; originals = [:]; focused = nil; lastKey = nil; handled = nil
        group.notify(queue: .main) { old.forEach { $0.stop() } }
        publish()
    }

    /// Nudges a frame back into view, in case its display is gone.
    private func onScreen(_ r: Rect) -> Rect {
        guard let d = display(for: r) else { return r }
        if d.area.intersects(r), r.x >= d.area.x - 1, r.maxX <= d.area.maxX + 1 { return r }
        let w = min(r.w, d.area.w), h = min(r.h, d.area.h)
        return Rect(min(max(r.x, d.area.x), d.area.maxX - w), min(max(r.y, d.area.y), d.area.maxY - h), w, h)
    }

    func configChanged(_ old: Config, _ new: Config) {
        guard running else { return }
        if old.compositeSlides != new.compositeSlides || old.animationMs != new.animationMs {
            resetComposite()
            warmComposite()
        }
        styleOverlays(); updateHoverMonitor()
        if old.liveSwipe != new.liveSwipe || old.optionScroll != new.optionScroll || old.swipeFingers != new.swipeFingers {
            cancelSwipe()
        }
        if old.layout != new.layout {
            for k in strips.keys { change(k) { $0.options = new.layout; $0.reveal() } }
        }
        if old.apps != new.apps {
            forcedFloat = []; forcedTile = []; unmanageable = []
            for w in windows.values where w.state != .away { reclassify(w) }
            rescanAll()
        }
        refreshOverlays()
    }

    private func styleOverlays() {
        border.style(width: config.borderWidth, color: NSColor(hex: config.borderColor) ?? .controlAccentColor)
    }

    // MARK: Displays and Spaces

    private func refreshDisplays() {
        displays = NSScreen.screens.compactMap { s in
            guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let u = CGDisplayCreateUUIDFromDisplayID(n)?.takeRetainedValue() else { return nil }
            return DisplayInfo(id: CFUUIDCreateString(nil, u) as String, screen: s, full: Flip.rect(s.frame), area: Flip.rect(s.visibleFrame))
        }
        refreshSpaces()
    }

    private func refreshSpaces() {
        let spaces = SkyLight.currentSpaces()
        visible = [:]
        for d in displays {
            let s = spaces[d.id] ?? spaces["Main"]
            // Native full-screen Spaces have no strip.
            if let s, !s.isUser { continue }
            visible[d.id] = StripKey(display: d.id, space: s?.id ?? 0)
        }
    }

    private func display(for r: Rect) -> DisplayInfo? {
        func overlap(_ d: Rect) -> Double { max(0, min(r.maxX, d.maxX) - max(r.x, d.x)) * max(0, min(r.maxY, d.maxY) - max(r.y, d.y)) }
        let best = displays.max { overlap($0.full) < overlap($1.full) }
        if let best, overlap(best.full) > 0 { return best }
        return displays.min { hypot($0.full.midX - r.midX, $0.full.midY - r.midY) < hypot($1.full.midX - r.midX, $1.full.midY - r.midY) }
    }

    private func display(_ id: String) -> DisplayInfo? { displays.first { $0.id == id } }

    private func displayUnderMouse() -> DisplayInfo? {
        let p = pointerAt()
        return displays.first { $0.full.contains(p.x, Flip.height - p.y) } ?? displays.first
    }

    private func state(_ key: StripKey) -> StripState? {
        if let s = strips[key] { return s }
        guard let d = display(key.display) else { return nil }
        let s = StripState(Strip(area: d.area, options: config.layout))
        strips[key] = s
        return s
    }

    /// The strip that shortcuts act on.
    private var activeKey: StripKey? {
        if let k = lastKey, visible[k.display] == k { return k }
        return displayUnderMouse().flatMap { visible[$0.id] } ?? visible.values.first
    }

    @objc private func spaceChanged() {
        guard !frozen else { return }
        resetComposite()
        cancelSwipe()
        refreshSpaces()
        focusTarget = nil
        for k in visible.values { if let s = strips[k] { s.settled = false } }
        rescanAll()
        syncFocus(after: 0.05)
        startTicking(); refreshOverlays()
    }

    /// While the screen is locked or asleep macOS stops listing windows, which would look like every app closing at once.
    /// Hold the strips exactly as they are until it comes back.
    private var frozen = false
    #if DEBUG
    static var pretendLocked = false
    #endif
    private static var screenIsUnavailable: Bool {
        #if DEBUG
        if pretendLocked { return true }
        #endif
        let s = CGSessionCopyCurrentDictionary() as? [String: Any]
        return s?["CGSSessionScreenIsLocked"] as? Bool == true || s?[kCGSessionOnConsoleKey] as? Bool == false || CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    @objc func lockChanged() {
        let locked = Self.screenIsUnavailable
        if locked {
            resetComposite()
            cancelSwipe()
            frozen = true
            ticker?.isPaused = true
            // Not every unlock is announced, so look again now and then.
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(lockChanged), object: nil)
            perform(#selector(lockChanged), with: nil, afterDelay: 10)
        } else if frozen {
            frozen = false
            if boot != nil { boot = []; bootWaiting = Set(apps.keys); apps.values.forEach(scan); DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.finishBoot() } }
            screensChanged()
        }
    }

    /// Displays flicker for a moment on wake and when cables move, so wait for them to calm down.
    @objc private func screensChanged() {
        resetComposite()
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(rebuildDisplays), object: nil)
        perform(#selector(rebuildDisplays), with: nil, afterDelay: 0.6)
    }

    @objc private func rebuildDisplays() {
        guard running, !frozen, !NSScreen.screens.isEmpty else { return }
        ticker?.invalidate(); ticker = nil
        refreshDisplays()
        for (k, s) in strips {
            if let d = display(k.display) {
                s.strip.area = d.area
                for w in s.strip.windows { windows[w]?.written = nil }
                change(k) { $0.reveal() }
            } else if let home = displays.first.flatMap({ visible[$0.id] }), let target = state(home) {
                // The display is gone. Its columns join the end of the main row with their widths intact.
                for c in s.strip.columns {
                    for w in c.windows { windows[w]?.key = home; windows[w]?.written = nil }
                    target.strip.insertColumn(c, at: target.strip.columns.count, focusIt: false)
                }
                strips[k] = nil
                change(home) { $0.reveal() }
            }
        }
        rescanAll()
    }

    // MARK: Apps

    private func add(_ a: NSRunningApplication) {
        guard running, apps[a.processIdentifier] == nil, a.activationPolicy == .regular, !a.isTerminated,
              a.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        if let only, !only.contains(a.bundleIdentifier ?? "") { return }
        if config.rule(for: a.bundleIdentifier) == .ignore { return }
        let p = AppProxy(a)
        apps[p.pid] = p
        p.onEvent = { [weak self] app, name, id in self?.event(app, name, id) }
        p.observe { [weak self, weak p] in if let p { self?.scan(p) } }
    }

    private func scan(_ a: AppProxy) {
        guard running, apps[a.pid] === a else { return }
        a.scan { [weak self] app, infos, focus in
            guard let self, self.running, !self.frozen, !Self.screenIsUnavailable, self.apps[app.pid] === app else { return }
            if self.boot != nil {
                self.boot!.append((app, infos, focus))
                self.bootWaiting.remove(app.pid)
                self.finishBootSoon()
            } else {
                if self.latecomers.pids.remove(app.pid) != nil { self.adoptLate(app, infos) }
                self.reconcile(app, infos, focus)
            }
        }
    }

    /// Done when every app has answered, or when the rest have been silent for a moment.
    private func finishBootSoon() {
        if bootWaiting.isEmpty { return finishBoot() }
        let left = bootWaiting.count
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            if let self, self.boot != nil, self.bootWaiting.count == left { self.finishBoot() }
        }
    }

    /// Windows of an app that was busy at the start: beside the neighbours they had last time, or else by position.
    private func adoptLate(_ app: AppProxy, _ infos: [WindowInfo]) {
        for i in infos.sorted(by: { ($0.frame.x, $0.frame.y) < ($1.frame.x, $1.frame.y) }) where windows[i.id] == nil {
            adoptNew(app, i, focusIt: false, animated: false)
            guard let w = windows[i.id] else { continue }
            if let o = latecomers.session?.originals[String(i.id)], o.pid == app.pid { w.original = o.frame }
            guard w.state == .tiled, let s = strips[w.key], s.strip.columns.count > 1 else { continue }
            let saved = config.restoreSession ? latecomers.session?.strips.first { $0.display == w.key.display && $0.space == w.key.space } : nil
            let starts = windows.mapValues(\.original.x)
            change(w.key, animated: false) { $0.settleIn(i.id, saved: saved?.columns ?? [], startX: { starts[$0] ?? 0 }) }
        }
        if latecomers.pids.isEmpty { latecomers.session = nil }
    }

    private func rescanAll() {
        for a in NSWorkspace.shared.runningApplications { add(a) }
        apps.values.forEach(scan)
    }

    private func finishBoot() {
        guard running, !frozen, let found = boot else { return }
        boot = nil
        let session = Session.load()
        latecomers = (bootWaiting, bootWaiting.isEmpty ? nil : session)
        bootWaiting = []
        let all = found.flatMap { app, infos, _ in infos.map { (app, $0) } }.sorted { ($0.1.frame.x, $0.1.frame.y) < ($1.1.frame.x, $1.1.frame.y) }
        for (app, info) in all { adoptNew(app, info, focusIt: false, animated: false) }
        // After a crash the windows are where Sash left them, so take their true starting frames from the session file.
        for w in windows.values {
            if let o = session?.originals[String(w.id)], o.pid == w.app.pid { w.original = o.frame }
        }
        if config.restoreSession, let session {
            for (k, s) in strips {
                guard let saved = session.strips.first(where: { $0.display == k.display && $0.space == k.space }) else { continue }
                s.strip.restore(saved.columns, focus: saved.focus)
            }
        }
        for k in strips.keys { change(k, animated: false) { $0.reveal() } }
        syncFocus(after: 0)
        startTicking()
        publish()
    }

    @objc private func appLaunched(_ n: Notification) {
        if let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { add(a) }
    }

    @objc private func appQuit(_ n: Notification) {
        guard let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, let p = apps.removeValue(forKey: a.processIdentifier) else { return }
        for w in windows.values where w.app === p { drop(w, refocus: true) }
        p.stop()
        latecomers.pids.remove(p.pid)
        if bootWaiting.remove(p.pid) != nil, boot != nil { finishBootSoon() }
    }

    @objc private func appActivated(_ n: Notification) {
        guard let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        if compositor.active && !compositor.ownsApplication(a.processIdentifier) {
            resetComposite()
            focusTicket += 1
            focusTarget = nil
        }
        guard let p = apps[a.processIdentifier] else { add(a); return refreshOverlays() }
        // It was not answering before. You are using it now, so it probably does.
        if p.needsAnotherLook { p.observe { [weak self, weak p] in if let p { self?.scan(p) } } }
        p.focusedWindow { [weak self] id in if let id { self?.focusReported(id, by: p) } }
    }

    @objc private func appHidden(_ n: Notification) {
        guard let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, let p = apps[a.processIdentifier] else { return }
        if a.isHidden { for w in windows.values where w.app === p && w.state == .tiled { sendAway(w) } } else {
            for w in windows.values where w.app === p && w.state == .away { bringBack(w) }
            scan(p)
        }
    }

    // MARK: Windows coming and going

    private func event(_ app: AppProxy, _ name: String, _ id: WindowID?) {
        guard running, !frozen else { return }
        switch name {
        case kAXWindowCreatedNotification: scan(app)
        case kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification:
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.pid {
                app.focusedWindow { [weak self] f in
                    guard let self, let f else { return }
                    if self.windows[f] == nil { self.scan(app) }
                    self.focusReported(f, by: app)
                }
            } else { scan(app) }
        case kAXUIElementDestroyedNotification:
            guard let id else { return }
            app.forget(id)
            // A closed native tab hands its slot to the next tab, which only a scan can tell.
            if let w = windows[id], w.state == .tiled, visible[w.key.display] == w.key { scan(app) } else if let w = windows[id] { drop(w) }
        case kAXWindowMiniaturizedNotification: if let w = id.flatMap({ windows[$0] }) { sendAway(w) }
        case kAXWindowDeminiaturizedNotification: if let w = id.flatMap({ windows[$0] }) { bringBack(w) } else { scan(app) }
        case kAXWindowMovedNotification, kAXWindowResizedNotification: if let id { moved(id) }
        default: break
        }
    }

    private func shouldTile(_ i: WindowInfo, _ app: AppProxy) -> Bool {
        if forcedTile.contains(i.id) { return true }
        if forcedFloat.contains(i.id) { return false }
        switch config.rule(for: app.bundleID) {
        case .manage: return true
        case .float, .ignore: return false
        case nil: return i.standard && i.resizable && i.frame.w >= 120 && i.frame.h >= 80
        }
    }

    /// The display and Space a window is on. Nil when it is pinned to every Space.
    private func home(_ id: WindowID, _ frame: Rect) -> StripKey? {
        guard let d = display(for: frame) else { return nil }
        let spaces = SkyLight.spaces(of: id)
        if spaces.count > 1 { return nil }
        guard let s = spaces.first else { return visible[d.id] }
        if let k = visible.values.first(where: { $0.space == s }), k.display == d.id || visible[d.id]?.space != s { return k }
        return StripKey(display: d.id, space: s)
    }

    private func adoptNew(_ app: AppProxy, _ i: WindowInfo, focusIt: Bool, animated: Bool = true) {
        guard windows[i.id] == nil else { return }
        let key = home(i.id, i.frame)
        guard let k = key ?? activeKey else { return }
        let tile = key != nil && shouldTile(i, app)
        let w = ManagedWindow(i, app: app, state: i.minimized || i.fullscreen || app.running.isHidden ? .away : tile ? .tiled : .floating, key: k)
        // Found again after being dropped: where it sits now is Sash's doing, not the user's.
        if touched.contains(i.id), let o = originals[i.id], o.pid == app.pid { w.original = o.frame }
        windows[i.id] = w
        if isUserFloat(w) { strips[k]?.raisedFloat = true }
        guard w.state == .tiled, let s = state(k) else { return }
        s.raw[i.id] = i.frame   // glide in from where the app opened it
        change(k, animated: animated) { $0.insert(i.id, width: i.frame.w, focusIt: focusIt || $0.isEmpty) }
        if focusIt { focused = i.id; lastKey = k }
    }

    private func reconcile(_ app: AppProxy, _ infos: [WindowInfo], _ focus: WindowID?) {
        let listed = Dictionary(infos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let active = NSWorkspace.shared.frontmostApplication?.processIdentifier == app.pid
        var missing = windows.values.filter { $0.app === app && listed[$0.id] == nil && visible[$0.key.display] == $0.key && $0.state != .away }

        for i in infos {
            guard let w = windows[i.id] else { continue }
            w.title = i.title
            if i.minimized || i.fullscreen { if w.state != .away { sendAway(w) }; continue }
            if w.state == .away && !app.running.isHidden { bringBack(w) }
            // Moved to another Space through Mission Control, or to another display by macOS.
            if w.state == .tiled, handled != w.id, let h = home(i.id, i.frame), h.space != w.key.space, h.space != 0 { transfer(w, to: h) }
        }

        for i in infos where windows[i.id] == nil {
            // Native tabs are separate windows that take turns in one frame. Give the new one the old one's slot.
            if config.groupNativeTabs, !i.minimized, !i.fullscreen,
               let m = missing.firstIndex(where: { $0.state == .tiled && ($0.written ?? $0.original).isClose(to: i.frame, tolerance: 6) }) {
                let old = missing.remove(at: m)
                let w = ManagedWindow(i, app: app, state: .tiled, key: old.key)
                w.original = old.original; w.written = i.frame
                windows[old.id] = nil; windows[i.id] = w
                if let s = strips[old.key] { s.raw[i.id] = s.raw.removeValue(forKey: old.id) }
                change(old.key, animated: false) { $0.replace(old.id, with: i.id) }
                if focused == old.id { focused = i.id }
                continue
            }
            // A new tab can be listed a moment before the old one leaves. Look again before giving it a column.
            if config.groupNativeTabs, recentTabs.insert(i.id).inserted,
               windows.values.contains(where: { $0.app === app && $0.state == .tiled && ($0.written ?? $0.original).isClose(to: i.frame, tolerance: 2) }) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self, weak app] in if let app { self?.scan(app) } }
                continue
            }
            adoptNew(app, i, focusIt: active && (focus == i.id || focus == nil))
        }
        recentTabs = recentTabs.filter { windows[$0] == nil && listed[$0] != nil }
        for w in missing { drop(w, refocus: true) }
        if active, let focus { focusReported(focus, by: app) }
        publish()
    }
    private var recentTabs = Set<WindowID>()

    private func drop(_ w: ManagedWindow, refocus: Bool = false) {
        remember(w)
        windows[w.id] = nil
        forcedFloat.remove(w.id); forcedTile.remove(w.id)
        if handled == w.id { handled = nil }
        leave(w, refocus: refocus)
    }

    /// Takes a window out of its strip and closes the gap.
    private func leave(_ w: ManagedWindow, refocus: Bool) {
        guard let s = strips[w.key], s.strip.contains(w.id) else {
            if focused == w.id { focused = nil; refreshOverlays() }
            return
        }
        let had = focused == w.id
        change(w.key) { $0.remove(w.id) }
        guard had else { return }
        focused = nil
        // Stay beside the closed window rather than jumping to wherever macOS sends focus.
        if refocus, visible[w.key.display] == w.key, let next = s.strip.focusedWindow { focus(next) } else { refreshOverlays() }
    }

    private func sendAway(_ w: ManagedWindow) {
        guard w.state != .away else { return }
        if w.state == .tiled, let s = strips[w.key], let i = s.strip.columnIndex(of: w.id) {
            w.returnIndex = i; w.returnWidth = s.strip.columns[i].width
        }
        let refocus = w.state == .tiled
        w.state = .away; w.written = nil
        leave(w, refocus: refocus)
    }

    private func bringBack(_ w: ManagedWindow) {
        guard w.state == .away else { return }
        guard let i = w.returnIndex else { w.state = .floating; scanReclassify(w); return }
        w.state = .tiled; w.returnIndex = nil
        if let k = home(w.id, w.original), k.space != w.key.space { w.key = k }
        change(w.key) { $0.insertColumn(Column(w.id, width: w.returnWidth ?? .ratio(0.5)), at: i) }
        focused = w.id; lastKey = w.key
        refreshOverlays()
    }

    /// First sight of a window that started out minimized or full screen.
    private func scanReclassify(_ w: ManagedWindow) { remember(w); windows[w.id] = nil; scan(w.app) }

    private func remember(_ w: ManagedWindow) {
        if touched.contains(w.id) { originals[w.id] = .init(pid: w.app.pid, frame: w.original) }
    }

    private func reclassify(_ w: ManagedWindow) {
        leave(w, refocus: false)
        remember(w)
        windows[w.id] = nil
    }

    private func transfer(_ w: ManagedWindow, to key: StripKey, dropX: Double? = nil) {
        guard key != w.key, let from = strips[w.key], let i = from.strip.columnIndex(of: w.id), let to = state(key) else { return }
        // Keep the share of the screen, not the pixel count, when displays differ in size.
        let ratio = from.strip.ratio(of: from.strip.columns[i])
        let raw = from.raw[w.id]
        change(w.key) { $0.remove(w.id) }
        w.key = key; w.written = nil
        to.raw[w.id] = raw
        change(key) { s in
            s.insertColumn(Column(w.id, width: .ratio(min(max(ratio, 0.05), 1))), at: s.isEmpty ? 0 : s.focus + 1)
            if let dropX { s.drop(w.id, atScreenX: dropX) }
        }
        focused = w.id; lastKey = key
    }

    // MARK: Focus

    // Dialogs and utility panels float too, but they must stay above their parent.
    private func isUserFloat(_ w: ManagedWindow) -> Bool {
        guard w.state == .floating, w.standard else { return false }
        return forcedFloat.contains(w.id) || w.app.bundleID.flatMap { config.apps[$0] } == .float
    }

    private func focusedFloat(on key: StripKey) -> Bool {
        guard let id = focused, let w = windows[id], w.key == key else { return false }
        return isUserFloat(w)
    }

    // A floating window can sit between two tiles. Put the row above it once, before sliding
    // exposes the tile underneath. Raising a window does not give its app keyboard focus.
    private func bringRowForward(_ key: StripKey, keeping front: WindowID) {
        guard running, !frozen, let s = strips[key], s.raisedFloat, visible[key.display] == key else { return }
        s.raisedFloat = false
        guard windows.values.contains(where: { $0.key == key && isUserFloat($0) }) else { return }
        for column in s.strip.columns {
            let tiles = column.tabbed ? [column.activeWindow] : column.windows
            for id in tiles where id != front && s.slots[id]?.hidden == false { windows[id]?.app.raise(id) }
        }
        windows[front]?.app.raise(front)
    }

    /// Retain the viewport if enough of the activated window is already usable.
    private func focusReported(_ id: WindowID, by app: AppProxy) {
        guard let w = windows[id], w.app === app,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == app.pid else { return }
        if visible[w.key.display] == w.key {
            if isUserFloat(w) {
                strips[w.key]?.raisedFloat = true
                // A click on the float takes precedence over a pending handover.
                heldFocus = nil
                focusTarget = nil
            } else if w.state == .tiled, let s = strips[w.key], s.raisedFloat {
                // Activation can arrive before the old app loses its place in the window order.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
                    guard let self, self.focused == id, self.windows[id] === w, w.state == .tiled,
                          NSWorkspace.shared.frontmostApplication?.processIdentifier == app.pid else { return }
                    self.bringRowForward(w.key, keeping: id)
                }
            }
        }
        // Previous AX requests can still activate a window after a rapid reversal.
        // The selected surface owns focus until the last window is positioned.
        if compositor.active || queuedNavigation != nil { return }
        if let t = focusTarget, now < t.until {
            // Echoes of earlier requests arrive late while you hold a shortcut down. Ignore all but the newest.
            if t.id == id { focusTarget = (id, min(t.until, now + 0.12)) }
            return
        }
        guard focused != id || strips[w.key]?.strip.focusedWindow != id else { return }
        if let intent = mouseFocusIntent, intent.id == id {
            mouseFocusIntent = nil
            if now <= intent.until && w.state == .tiled && startComposite(w) { return }
        }
        focusTicket += 1   // the user moved on, so stop confirming our own request
        focused = id
        if w.state == .tiled, visible[w.key.display] == w.key {
            lastKey = w.key
            if selectFocusedWindow(w) { showMiniMap() }
        } else if visible[w.key.display] == w.key { lastKey = w.key }
        refreshOverlays(); publish()
    }

    @discardableResult
    private func selectFocusedWindow(_ w: ManagedWindow) -> Bool {
        guard let s = strips[w.key] else { return false }
        if swipeKey == w.key {
            _ = s.strip.setFocus(w.id, revealColumn: false)
            return false
        }
        let before = s.strip.scroll
        let grid = s.strip.grid
        if grid == nil, let frame = s.shown[w.id], frame.visible, let d = display(w.key.display),
           frame.frame.x >= d.area.x - 1, frame.frame.maxX <= d.area.maxX + 1 {
            _ = s.strip.setFocus(w.id, revealColumn: false)
            if s.settled {
                saveSoon()
                return false
            }
            let bounds = s.strip.scrollBounds()
            let current = min(max(s.position, bounds.lowerBound), bounds.upperBound).rounded()
            change(w.key, animated: false) { $0.scroll = current }
        } else {
            change(w.key, animated: false) { $0.setFocus(w.id) }
        }
        return abs(s.strip.scroll - before) > 0.5 || s.strip.grid != grid
    }

    private func focus(_ id: WindowID) {
        guard let w = windows[id] else { return }
        let leavingFloat = focusedFloat(on: w.key)
        if w.state == .tiled && !leavingFloat { bringRowForward(w.key, keeping: id) }
        focused = id; lastKey = w.key
        focusTicket += 1
        let ticket = focusTicket
        focusTarget = (id, now + 0.45)
        // Many apps freeze for a moment while focus changes hands. Slide first, then hand it over as the row lands.
        // A frontmost floating app stays above every other app until focus changes.
        if !leavingFloat, strips[w.key]?.settled == false, animating, w.state == .tiled { heldFocus = (id, ticket, now) } else { handOver(id, ticket) }
        refreshOverlays(); publish()
    }

    private func handOver(_ id: WindowID, _ ticket: Int) {
        heldFocus = nil
        guard focusTicket == ticket, let w = windows[id] else { return }
        focusTarget = (id, now + 0.45)
        w.app.focus(id) { [weak self] in self?.focusTicket == ticket }
        confirmFocus(id, ticket, tries: 3)
        syncFocus(after: 0.5)
    }

    /// Quick switches between windows of one app can finish out of order, so check the last one and ask again if needed.
    private func confirmFocus(_ id: WindowID, _ ticket: Int, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, self.focusTicket == ticket, let w = self.windows[id] else { return }
            w.app.focusedWindow { [weak self] real in
                guard let self, self.focusTicket == ticket, tries > 0 else { return }
                let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == w.app.pid
                guard real != id || !front else { return }
                self.focusTarget = (id, self.now + 0.3)
                w.app.focus(id) { [weak self] in self?.focusTicket == ticket }
                self.confirmFocus(id, ticket, tries: tries - 1)
            }
        }
    }

    /// Asks macOS what really has focus, in case a request was refused.
    private func syncFocus(after delay: Double) {
        let scheduledFor = focusTicket
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.running, self.focusTicket == scheduledFor, !self.compositor.active, self.focusTarget.map({ self.now >= $0.until }) ?? true,
                  let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, let app = self.apps[pid] else { return }
            app.focusedWindow { [weak self] id in
                guard let self, self.focusTicket == scheduledFor, let id else { return }
                self.focusReported(id, by: app)
            }
        }
    }

    private func focusStrip(_ key: StripKey) {
        if let id = strips[key]?.strip.focusedWindow, id != focused { focus(id) } else { refreshOverlays() }
        showMiniMap()
    }

    func pick(_ id: WindowID) {
        guard let w = windows[id] else { return }
        clearQueuedNavigation()
        if w.state == .tiled {
            if startComposite(w) { return }
            compositor.cancel()
            selectFocusedWindow(w)
        }
        focus(id)
    }

    // MARK: Commands

    @discardableResult
    func run(_ c: Command) -> Bool {
        switch c {
        case .start: start(); return running
        case .stop: stop(); return true
        case .toggle: if running { stop() } else { start() }; return true
        default: break
        }
        guard running, !frozen, let key = activeKey, let s = state(key) else { return false }
        mouseFocusIntent = nil
        cancelSwipe()
        var ok = true
        switch c {
        case .focus(let direction): return navigate(key) { $0.moveFocus(direction) }
        case .focusFirst: return navigate(key) { $0.focusColumn(0) }
        case .focusLast:
            return navigate(key) { $0.focusColumn(($0.grid != nil ? $0.gridWindows.count : $0.columns.count) - 1) }
        case .jump(let index): return navigate(key) { $0.focusColumn(index - 1) }
        case .move(let direction): return navigate(key) { $0.swap(direction) }
        case .cycleWidth(let back): return navigate(key) { $0.cycleWidth(backwards: back); return true }
        case .width(let ratio): return navigate(key) { $0.setWidth(.ratio(ratio)); return true }
        case .fullWidth: return navigate(key) { $0.toggleFullWidth(); return true }
        case .matchWidths: return navigate(key) { $0.matchWidths(); return true }
        case .stack: return navigate(key) { $0.stack() }
        case .unstack: return navigate(key) { $0.unstack() }
        case .tabs: return navigate(key) { $0.toggleTabs(); return true }
        case .equalize: return navigate(key) { $0.equalizeStack(); return true }
        case .center: return navigate(key) { $0.centerFocused(); return true }
        case .grid(let shape): return navigate(key) { $0.applyGrid(shape); return true }
        case .strip: return navigate(key) { $0.leaveGrid(); return true }
        case .float: clearQueuedNavigation(); compositor.cancel(); ok = toggleFloat(key)
        case .raiseFloating:
            clearQueuedNavigation()
            compositor.cancel()
            s.raisedFloat = true
            for w in windows.values where w.state == .floating && w.key == key { w.app.raise(w.id) }
        case .nextDisplay: clearQueuedNavigation(); compositor.cancel(); ok = sendToNextDisplay(key)
        case .start, .stop, .toggle: break
        }
        publish()
        return ok
    }

    /// Navigation is based on the last destination when another input arrives mid-transition.
    @discardableResult
    private func navigate(_ key: StripKey, _ operation: (inout Strip) -> Bool) -> Bool {
        guard let state = strips[key] else { return false }
        let pending = compositor.activeKey == key ? compositor.layout : nil
        let queued = queuedNavigation
        let waiting = queued.flatMap { $0.key == key ? $0 : nil }
        var destination = waiting?.layout ?? pending ?? state.strip
        guard operation(&destination) else {
            if focusedFloat(on: key) { focusStrip(key) }
            return false
        }
        // Starting a transition notifies the engine synchronously. Remove the old queued
        // destination before that notification so it cannot replace the new request.
        queuedNavigation = nil
        if startComposite(key, destination: destination) {
            queued?.work.cancel()
            return true
        }

        // Key presses do not get the mouse-hover preload that a window click usually has.
        // Wait briefly for a cold snapshot while keeping the real row in its current position.
        if config.compositeSlides, animationMs > 10, !compositor.active, state.settled,
           !focusedFloat(on: key), CGPreflightScreenCaptureAccess(), let scene = compositeScene(key),
           !compositor.hasImages(for: scene), let display = display(key.display),
           compositionFrames(state.strip, keepOffscreen: false, viewport: display.area) !=
                compositionFrames(destination, keepOffscreen: false, viewport: display.area),
           !foreignWindowCovers(scene, records: windowRecords()) {
            // Repeated shortcuts update the destination without extending the capture deadline.
            if let waiting {
                queuedNavigation = (key, destination, waiting.work)
                return true
            }
            queued?.work.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, let pending = self.queuedNavigation else { return }
                self.clearQueuedNavigation()
                if !self.startComposite(pending.key, destination: pending.layout) {
                    self.applyNavigation(pending.key, pending.layout)
                }
            }
            queuedNavigation = (key, destination, work)
            compositor.warm(scene)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
            return true
        }
        queued?.work.cancel()
        applyNavigation(key, destination)
        return true
    }

    private func resumeQueuedNavigation() {
        guard let pending = queuedNavigation else { return }
        clearQueuedNavigation()
        if !startComposite(pending.key, destination: pending.layout) { applyNavigation(pending.key, pending.layout) }
    }

    private func clearQueuedNavigation() {
        queuedNavigation?.work.cancel()
        queuedNavigation = nil
    }

    private func applyNavigation(_ key: StripKey, _ destination: Strip) {
        guard let state = strips[key] else { return }
        let before = state.strip
        if before.scroll != destination.scroll || before.slots() != destination.slots() ||
            before.focusedWindow != destination.focusedWindow || before.columns != destination.columns ||
            before.grid != destination.grid || before.gridWindows != destination.gridWindows ||
            before.minWidths != destination.minWidths {
            change(key, animated: false) { $0 = destination }
            if destination.grid != nil { raiseGrid(state) }
        }
        focusStrip(key)
        if before.columns.map(\.tabbed) != destination.columns.map(\.tabbed) { raiseFocused() }
    }

    private func raiseFocused() { if let f = focused, let w = windows[f] { w.app.raise(f) } }

    /// Windows left over from before Sash started may sit above the grid.
    private func raiseGrid(_ s: StripState) {
        for id in s.strip.gridWindows where id != focused { windows[id]?.app.raise(id) }
        raiseFocused()
    }

    private func toggleFloat(_ key: StripKey) -> Bool {
        if let f = focused, let w = windows[f], w.state == .floating {
            forcedFloat.remove(f); forcedTile.insert(f)
            w.app.frame(of: f) { [weak self] frame in
                guard let self, let frame, self.windows[f] === w, let k = self.home(f, frame) else { return }
                w.state = .tiled; w.key = k; w.written = nil; w.original = frame
                self.state(k)?.raw[f] = frame
                self.change(k) { $0.insert(f, width: frame.w) }
                self.focus(f)
            }
            return true
        }
        guard let id = strips[key]?.strip.focusedWindow, let w = windows[id], let d = display(key.display) else { return false }
        forcedTile.remove(id); forcedFloat.insert(id)
        w.state = .floating
        strips[key]?.raisedFloat = true
        change(key) { $0.remove(id) }
        var f = onScreen(w.original)
        if f.w > d.area.w * 0.8 || f.h > d.area.h * 0.85 { f = Rect(0, 0, d.area.w * 0.6, d.area.h * 0.7) }
        f.x = d.area.midX - f.w / 2; f.y = d.area.midY - f.h / 2
        w.app.post(id, f.rounded, resize: true)
        focus(id)
        return true
    }

    private func sendToNextDisplay(_ key: StripKey) -> Bool {
        let order = displays.sorted { ($0.full.x, $0.full.y) < ($1.full.x, $1.full.y) }
        guard order.count > 1, let i = order.firstIndex(where: { $0.id == key.display }),
              let target = visible[order[(i + 1) % order.count].id],
              let id = strips[key]?.strip.focusedWindow, let w = windows[id] else { return false }
        transfer(w, to: target)
        focus(id)
        return true
    }

    // MARK: Swiping

    private var swipeKey: StripKey?
    /// In the default gesture mode only the destination changes while fingers are down.
    private var swipeDestination: Double?

    private func cancelSwipe() {
        if let swipeKey { strips[swipeKey]?.swiping = false }
        swipeDestination = nil
        swipeKey = nil
    }

    func swipeBegan() {
        clearQueuedNavigation()
        let pending = compositor.layout
        let pendingKey = compositor.activeKey
        cancelSwipe()
        guard running, !frozen, let k = displayUnderMouse().flatMap({ visible[$0.id] }),
              let s = strips[k], !s.strip.isEmpty else { return }
        let followsFingers = config.liveSwipe && animationMs > 10
        if followsFingers || k != pendingKey { compositor.cancel() }
        if s.strip.grid != nil { change(k, animated: followsFingers) { $0.leaveGrid() } }
        if let id = s.strip.focusedWindow, s.raisedFloat {
            if focusedFloat(on: k) { focus(id) }
            else { bringRowForward(k, keeping: id) }
        }
        swipeKey = k
        if followsFingers {
            s.swiping = true
            s.scroll.target = s.scroll.value
            s.scroll.velocity = 0
        } else {
            swipeDestination = pendingKey == k ? pending?.scroll ?? s.strip.scroll : s.strip.scroll
        }
    }

    func swipeMoved(by dx: Double) {
        guard let k = swipeKey, let s = strips[k] else { return }
        let bounds = (compositor.activeKey == k ? compositor.layout ?? s.strip : s.strip).scrollBounds()
        if let destination = swipeDestination {
            swipeDestination = min(max(destination + dx, bounds.lowerBound), bounds.upperBound)
            return
        }
        let v = s.scroll.value
        // Past either end the strip resists, like a page at its limit.
        let over = v < bounds.lowerBound ? bounds.lowerBound - v : max(0, v - bounds.upperBound)
        let outward = (v <= bounds.lowerBound && dx < 0) || (v >= bounds.upperBound && dx > 0)
        let step = outward ? dx * 0.4 / (1 + over / 60) : dx
        s.scroll.jump(to: v + step)
        s.trail -= step
        s.settled = false
        startTicking()
        showMiniMap(hold: true)
    }

    func swipeEnded(velocity: Double) {
        guard let k = swipeKey, let s = strips[k] else { return }
        let destination = swipeDestination
        cancelSwipe()
        let v = min(max(velocity, -9000), 9000)
        if let destination {
            let current = compositor.activeKey == k ? compositor.layout?.scroll ?? s.strip.scroll : s.strip.scroll
            if abs(destination - current) < 1 { return }
            navigate(k) { $0.land(at: destination + v * 0.16); return true }
            return
        } else {
            s.strip.scroll = s.scroll.value
            s.strip.land(at: s.scroll.value + v * 0.16)
            s.scroll.fling(to: s.strip.scroll, velocity: v)
            s.settled = false
            startTicking()
        }
        focusStrip(k); publish()
    }

    func stepColumn(_ d: Direction) {
        guard running, !frozen, let k = displayUnderMouse().flatMap({ visible[$0.id] }) else { return }
        navigate(k) { $0.moveFocus(d) }
    }

    // MARK: Moving windows by hand

    private var hoverMonitor: Any?
    private var hoverAt = 0.0

    private func updateHoverMonitor() {
        if let m = hoverMonitor { NSEvent.removeMonitor(m); hoverMonitor = nil }
        guard running, config.focusFollowsMouse else { return }
        hoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in self?.hovered() }
    }

    private func hovered() {
        guard now - hoverAt > 0.06, !animating else { return }
        hoverAt = now
        guard focused.flatMap({ windows[$0] })?.state != .floating, let d = displayUnderMouse(), let k = visible[d.id], let s = strips[k] else { return }
        let p = pointerAt(), y = Flip.height - p.y
        guard let id = s.shown.first(where: { $0.value.visible && $0.value.frame.contains(p.x, y) })?.key, id != focused, let c = s.strip.columnIndex(of: id) else { return }
        // Only windows fully in view, so resting the pointer near an edge never scrolls the strip.
        let f = s.shown[id]!.frame
        guard f.x >= d.area.x, f.maxX <= d.area.maxX, !s.strip.columns[c].tabbed else { return }
        if let w = windows[id] { selectFocusedWindow(w) }
        focus(id)
    }

    func mouseDown() {
        clearQueuedNavigation()
        let point = pointerAt()
        mouseDownPoint = point
        mouseDragObserved = false
        mouseUpAt = 0
        mouseFocusIntent = nil
        if config.compositeSlides, !compositor.active, let display = displayUnderMouse(),
           let key = visible[display.id], let strip = strips[key] {
            let y = Flip.height - point.y
            if let id = strip.shown.first(where: { $0.value.visible && $0.value.frame.contains(point.x, y) })?.key {
                mouseFocusIntent = (id, now + 0.30)
            }
        }
        // Human input takes precedence over a queued focus retry.
        if focusTarget != nil || heldFocus != nil {
            focusTicket += 1
            focusTarget = nil
            heldFocus = nil
        }
    }

    func mouseDragged() {
        guard let start = mouseDownPoint else { return }
        let point = pointerAt()
        if hypot(point.x - start.x, point.y - start.y) >= 4 {
            mouseDragObserved = true
            mouseFocusIntent = nil
        }
    }

    private func moved(_ id: WindowID) {
        guard let w = windows[id], w.state == .tiled, let s = strips[w.key], s.settled, visible[w.key.display] == w.key else { return }
        let held = pointerHeld()
        if mouseDragObserved && (held || now - mouseUpAt < 0.35) && w.app.caughtUp {
            guard handled != id else { return }
            w.app.frame(of: id) { [weak self] f in
                guard let self, self.mouseDragObserved, (self.pointerHeld() || self.now - self.mouseUpAt < 0.35),
                      let f, let sent = w.written, s.settled, self.windows[id] === w,
                      !f.isClose(to: sent, tolerance: 6) else { return }
                self.handled = id
                self.refreshOverlays()
                if !self.pointerHeld() { self.releaseHandled() }
            }
        } else { verifySoon() }
    }

    func mouseUp() {
        mouseUpAt = mouseDragObserved ? now : 0
        mouseDownPoint = nil
        if handled != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in self?.releaseHandled() } }
    }

    private func releaseHandled() {
        guard let id = handled, let w = windows[id], let sent = w.written else { handled = nil; return }
        let x = pointerAt().x
        w.app.frame(of: id) { [weak self] f in
            guard let self, self.windows[id] === w else { return }
            self.handled = nil
            w.written = nil
            guard let f else { return }
            self.strips[w.key]?.raw[id] = f
            if abs(f.w - sent.w) > 6 || abs(f.h - sent.h) > 6 {
                self.change(w.key) { $0.adopt(id, width: f.w, height: f.h) }
            } else if let d = self.displayUnderMouse(), d.id != w.key.display, let k = self.visible[d.id] {
                self.transfer(w, to: k, dropX: x)
            } else {
                self.change(w.key) { s in if s.grid == nil { s.drop(id, atScreenX: x) } }
            }
            self.refreshOverlays()
        }
    }

    // MARK: Composited focus changes

    var compositorStatus: FocusCompositor.Readiness {
        compositor.readiness(enabled: config.compositeSlides && animationMs > 10,
                             scene: activeKey.flatMap { compositeScene($0) })
    }

    func refreshCompositorPermission() {
        objectWillChange.send()
        warmComposite(force: true)
    }

    private func resetComposite() {
        clearQueuedNavigation()
        compositor.cancel()
        compositor.invalidate()
    }

    private func windowRecords() -> [[String: Any]] {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    }

    private func serverFrame(_ record: [String: Any]) -> Rect? {
        guard let bounds = record[kCGWindowBounds as String] as? [String: Any],
              let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
        return Rect(rect)
    }

    private func compositeScene(_ key: StripKey) -> FocusScene? {
        guard running, !frozen, boot == nil, visible[key.display] == key, displays.count == 1,
              let d = display(key.display),
              let displayID = d.screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let s = strips[key], (2...9).contains(s.strip.windows.count) else { return nil }
        if let scene = compositor.scene, scene.key == key, Set(scene.windows.map(\.id)) == Set(s.strip.windows) {
            return scene
        }
        var pieces = [FocusWindow]()
        for id in s.strip.windows {
            guard let w = windows[id], w.state == .tiled, let slot = s.slots[id] else { return nil }
            let size = w.written ?? w.original
            pieces.append(FocusWindow(id: id, pid: w.app.pid, slot: slot.rect.rounded,
                                      captureSize: CGSize(width: size.w, height: size.h)))
        }
        return FocusScene(key: key, display: displayID, viewport: d.area, windows: pieces)
    }

    private func foreignWindowCovers(_ scene: FocusScene, records: [[String: Any]]) -> Bool {
        let managed = Set(scene.windows.map(\.id))
        let selfPID = ProcessInfo.processInfo.processIdentifier
        var foreground = [Rect]()
        for record in records where record[kCGWindowLayer as String] as? Int == 0 {
            guard let id = record[kCGWindowNumber as String] as? WindowID,
                  let frame = serverFrame(record), frame.w > 24, frame.h > 24,
                  frame.intersects(scene.viewport) else { continue }
            if managed.contains(id) {
                if foreground.contains(where: { $0.intersects(frame) }) { return true }
            } else if record[kCGWindowOwnerPID as String] as? pid_t != selfPID {
                foreground.append(frame)
            }
        }
        return false
    }

    private func warmComposite(force: Bool = false) {
        guard config.compositeSlides, animationMs > 10, !compositor.active, !animating,
              force || now - captureProbe > 0.42, CGPreflightScreenCaptureAccess(),
              let key = activeKey, let scene = compositeScene(key) else { return }
        captureProbe = now
        let records = windowRecords()
        let covered = foreignWindowCovers(scene, records: records)
        compositor.reportCovered(covered)
        if !covered { compositor.warm(scene) }
    }

    private func startComposite(_ w: ManagedWindow) -> Bool {
        guard let state = strips[w.key] else { return false }
        var destination = compositor.activeKey == w.key ? compositor.layout ?? state.strip : state.strip
        guard destination.setFocus(w.id) else { return false }
        return startComposite(w.key, destination: destination)
    }

    /// Both scrolling and layout changes are planned before the real windows receive new geometry.
    private func startComposite(_ key: StripKey, destination: Strip) -> Bool {
        guard config.compositeSlides, animationMs > 10, swipeKey == nil, handled == nil,
              !focusedFloat(on: key), let state = strips[key], let scene = compositeScene(key),
              state.settled || compositor.activeKey == key else { return false }

        let source = state.strip
        let viewport = scene.viewport
        let oldSlots = source.slots(), newSlots = destination.slots()
        guard Set(oldSlots.keys) == Set(newSlots.keys) else { return false }
        let scrollOnly = oldSlots == newSlots && source.grid == nil && destination.grid == nil
        let from = compositionFrames(source, keepOffscreen: scrollOnly, viewport: viewport)
        let to = compositionFrames(destination, keepOffscreen: scrollOnly, viewport: viewport)
        let changed = Set(from.keys).union(to.keys).contains { id in
            guard let a = from[id], let b = to[id] else { return true }
            return a != b && (a.intersects(viewport) || b.intersects(viewport))
        }
        guard changed || compositor.active else { return false }

        let needed: Set<WindowID>
        if scrollOnly {
            let left = min(source.scroll, destination.scroll)
            let swept = Rect(viewport.x + left, viewport.y, viewport.w + abs(destination.scroll - source.scroll), viewport.h)
            needed = Set(oldSlots.filter { !$0.value.hidden && $0.value.rect.intersects(swept) }.keys)
        } else {
            needed = Set(from.keys).union(to.keys)
        }
        if !compositor.active {
            let records = windowRecords()
            guard !foreignWindowCovers(scene, records: records) else { return false }
            let actual = Dictionary(uniqueKeysWithValues: records.compactMap { row -> (WindowID, Rect)? in
                guard let id = row[kCGWindowNumber as String] as? WindowID,
                      let frame = serverFrame(row) else { return nil }
                return (id, frame)
            })
            for (id, frame) in from where frame.intersects(viewport) && state.shown[id]?.visible == true {
                guard let real = actual[id], clipped(real, to: viewport).isClose(to: clipped(frame, to: viewport), tolerance: 2)
                else { return false }
            }
        }
        let started = compositor.begin(scene: scene, initial: from, destination: to, required: needed,
                                       layout: destination, duration: animationMs / 1000)
        if started {
            focusTicket += 1
            focusTarget = nil
            heldFocus = nil
            refreshOverlays()
        }
        return started
    }

    private func compositionFrames(_ strip: Strip, keepOffscreen: Bool, viewport: Rect) -> [WindowID: Rect] {
        let tabbed = strip.grid == nil ? Set(strip.columns.filter(\.tabbed).flatMap { column in
            column.windows.filter { $0 != column.activeWindow }
        }) : []
        return strip.slots().reduce(into: [:]) { frames, entry in
            let (id, slot) = entry
            let rect = slot.rect(atScroll: strip.scroll).rounded
            if !slot.hidden, !tabbed.contains(id), keepOffscreen || rect.intersects(viewport) {
                frames[id] = rect
            }
        }
    }

    private func landComposite(key: StripKey, layout: Strip, revision: Int) {
        guard let id = layout.focusedWindow, compositor.target == id,
              let w = windows[id], w.key == key else { resetComposite(); return }
        let showingTabs = strips[key]?.strip.columns.map(\.tabbed) != layout.columns.map(\.tabbed)
        committingComposite = true
        change(key, animated: false) { $0 = layout }
        committingComposite = false
        if layout.grid != nil, let state = strips[key] { raiseGrid(state) }
        focus(id)
        if showingTabs { raiseFocused() }
        let attempt = focusTicket
        checkCompositeFocus(w, revision: revision, ticket: attempt, remaining: 16)
    }

    private func checkCompositeFocus(_ w: ManagedWindow, revision: Int, ticket: Int, remaining: Int) {
        guard remaining > 0, focusTicket == ticket, compositor.active, compositor.target == w.id else { return }
        w.app.focusedWindow { [weak self, weak w] id in
            guard let self, let w, self.focusTicket == ticket, self.compositor.active else { return }
            if id == w.id && NSWorkspace.shared.frontmostApplication?.processIdentifier == w.app.pid {
                self.compositor.confirm(w.id, revision: revision)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.028) { [weak self, weak w] in
                    guard let w else { return }
                    self?.checkCompositeFocus(w, revision: revision, ticket: ticket, remaining: remaining - 1)
                }
            }
        }
    }

    private func compositeBoundsMatch(_ key: StripKey) -> Bool {
        guard let s = strips[key], s.settled, let d = display(key.display) else { return false }
        let records = windowRecords()
        let actual = Dictionary(uniqueKeysWithValues: records.compactMap { row -> (WindowID, Rect)? in
            guard let id = row[kCGWindowNumber as String] as? WindowID, let frame = serverFrame(row) else { return nil }
            return (id, frame)
        })
        let destination = s.shown.filter { $0.value.visible && $0.value.frame.intersects(d.area) }
        guard !destination.isEmpty else { return false }
        for (id, place) in destination {
            guard let real = actual[id] else { return false }
            if !clipped(real, to: d.area).isClose(to: clipped(place.frame, to: d.area), tolerance: 1.5) { return false }
        }
        return true
    }

    private func clipped(_ frame: Rect, to viewport: Rect) -> Rect {
        let x = max(frame.x, viewport.x), y = max(frame.y, viewport.y)
        return Rect(x, y, max(0, min(frame.maxX, viewport.maxX) - x), max(0, min(frame.maxY, viewport.maxY) - y))
    }

    #if DEBUG
    func compositorClick(_ id: WindowID) -> Bool { compositor.click(id) }
    var compositorSurface: Int? { compositor.surfaceNumber }
    #endif

    // MARK: Layout and animation

    /// Every edit to a strip goes through here: it re-lays the row and eases windows from where they are now.
    private func change(_ key: StripKey, animated: Bool = true, _ edit: (inout Strip) -> Void) {
        if !committingComposite {
            clearQueuedNavigation()
            compositor.cancel()
        }
        guard let s = state(key) else { return }
        edit(&s.strip)
        s.slots = s.strip.slots()
        if s.scroll.target != s.strip.scroll { s.scroll.glide(to: s.strip.scroll) }
        let quick = animated && animationMs > 10 && visible[key.display] == key
        if !quick && !s.swiping { s.scroll.jump(to: s.strip.scroll); s.drift = [:]; s.trail = 0 }
        if quick {
            for (id, slot) in s.slots where !slot.hidden {
                guard let old = s.raw[id] else { continue }
                // Out of view before and after: just go there, rather than sweeping across the screen.
                if s.shown[id]?.visible == false, let d = display(key.display),
                   !s.strip.place(slot.rect(atScroll: s.scroll.target), hidden: false, display: d.full, neighbours: []).visible {
                    s.drift[id] = nil; continue
                }
                let r = slot.rect(atScroll: s.position)
                let dx = old.x - r.x, dy = old.y - r.y
                guard abs(dx) > 1 || abs(dy) > 1 else { s.drift[id] = nil; continue }
                var x = s.drift[id]?.x ?? Spring(0), y = s.drift[id]?.y ?? Spring(0)
                // Leave a move that is already on its way alone, or it would keep starting over.
                if abs(x.value - dx) > 0.01 { x.value = dx; x.glide(to: 0) }
                if abs(y.value - dy) > 0.01 { y.value = dy; y.glide(to: 0) }
                s.drift[id] = (x, y)
            }
        }
        for id in s.raw.keys where s.slots[id] == nil { s.raw[id] = nil; s.drift[id] = nil; s.shown[id] = nil }
        s.settled = false
        startTicking(); saveSoon(); publish()
    }

    private func startTicking() {
        guard running, !frozen, !animating, boot == nil else { return }
        guard let d = activeKey.flatMap({ display($0.display) }) ?? displays.first else { return }
        lastTick = 0
        // Creating a display link is slow enough to drop a frame, so keep one per display and pause it at rest.
        if let t = ticker, tickerDisplay == d.id { t.isPaused = false; return }
        ticker?.invalidate()
        let t = d.screen.displayLink(target: self, selector: #selector(tick))
        t.add(to: .main, forMode: .common)
        ticker = t; tickerDisplay = d.id
    }

    @objc private func tick(_ link: CADisplayLink) {
        #if DEBUG
        let began = now
        var stepped = began, bordered = began, moving = false
        // Work done once everything has landed cannot make motion stutter, so it is logged but not counted as the worst.
        defer { let t = now - began; tickStats = (tickStats.count + 1, tickStats.total + t, moving ? max(tickStats.worst, t) : tickStats.worst)
            if t > 0.004 { slowTicks.append(String(format: "%.1fms: strips %.1f border %.1f finish %.1f", t * 1000, (stepped - began) * 1000, (bordered - stepped) * 1000, (now - bordered) * 1000)) } }
        #endif
        // If a write has waited nearly a frame, let the other apps keep this refresh.
        let interval = link.targetTimestamp - link.timestamp
        let frameTime = interval > 0 ? interval : link.duration
        guard everyoneArrived(within: min(0.030, frameTime * 0.8)) else { return }
        // A skipped step is made up for in the next one, so a slide never turns into slow motion. Only a real stall is not.
        let dt = lastTick == 0 ? link.duration : min(link.timestamp - lastTick, 0.05)
        beat = lastTick == 0 ? 0 : min(frameTime / 2, 0.010)
        lastTick = link.timestamp
        var busy = false
        for key in visible.values {
            guard let s = strips[key], !s.settled else { continue }
            if step(s, key, dt) { busy = true }
        }
        #if DEBUG
        moving = busy
        stepped = now
        #endif
        refreshBorder()
        #if DEBUG
        bordered = now
        #endif
        // Held keys can keep the row moving, so never sit on it for long.
        if let h = heldFocus {
            focusTarget = (h.id, now + 0.45)
            if !busy || now - h.since > 0.6 { handOver(h.id, h.ticket) }
        }
        if !busy { ticker?.isPaused = true; refreshOverlays(); verifySoon(); warmComposite() }
    }

    private func everyoneArrived(within patience: Double) -> Bool {
        var arrived = true
        for (pid, app) in pace {
            if excused.contains(pid) { if app.caughtUp { excused.remove(pid) }; continue }
            let late = app.waiting
            if late >= patience { excused.insert(pid) } else if late > 0 { arrived = false }
        }
        if arrived { pace.removeAll(keepingCapacity: true) }
        return arrived
    }

    /// Advances one strip and sends out whatever moved. Returns false once everything is at rest.
    private func step(_ s: StripState, _ key: StripKey, _ dt: Double) -> Bool {
        guard let d = display(key.display) else { s.settled = true; return false }
        let duration = animationMs / 1000
        if !s.swiping { s.scroll.step(dt: dt, duration: duration) }
        s.trail = abs(s.trail) < 0.5 ? 0 : s.trail * exp(-dt / 0.022)
        let neighbours = displays.filter { $0.id != d.id }.map(\.full)
        for (id, slot) in s.slots {
            guard let w = windows[id] else { continue }
            var r = slot.rect(atScroll: s.position)
            if var drift = s.drift[id] {
                r.x += drift.x.step(dt: dt, duration: duration); r.y += drift.y.step(dt: dt, duration: duration)
                s.drift[id] = drift.x.isSettled && drift.y.isSettled ? nil : drift
            }
            let p = s.strip.place(r, hidden: slot.hidden, display: d.full, neighbours: neighbours)
            s.raw[id] = slot.hidden ? p.frame : r
            s.shown[id] = p
            let f = p.frame.rounded
            guard id != handled, f != w.written else { continue }
            touched.insert(id)
            if p.visible { pace[w.app.pid] = w.app }
            var resize = w.written.map { $0.w != f.w || $0.h != f.h } ?? true
            let fits = f.maxX <= d.full.maxX && f.maxY <= d.full.maxY
            // Let a trimmed window grow as it comes into view, or once when all of it fits if its app is slow at that.
            if w.trimmed, p.visible, !resize, fits || w.app.resizesQuickly { resize = true }
            if resize, !p.visible, let old = w.written {
                // Off-screen windows can wait: size them when they are next in view.
                guard old.x != f.x || old.y != f.y else { continue }
                w.app.post(id, f, resize: false); w.written = Rect(f.x, f.y, old.w, old.h)
            } else {
                // Laying out a new size is the slowest thing an app does, so nobody waits for it.
                if resize { w.sizeRetries = 0; w.trimmed = !fits; excused.insert(w.app.pid) }
                w.app.post(id, f, resize: resize, wait: beat); w.written = f
            }
        }
        let moving = s.swiping || !s.scroll.isSettled || !s.drift.isEmpty || s.trail != 0
        s.settled = !moving
        return moving
    }

    /// Some apps refuse a size or move themselves. Look once things are still, then adapt or try again.
    private func verifySoon() {
        guard !verifyPending else { return }
        verifyPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self else { return }
            self.verifyPending = false
            guard self.running, !self.frozen, !self.animating, self.handled == nil, !self.pointerHeld() else { return }
            for key in self.visible.values {
                guard let s = self.strips[key] else { continue }
                for (id, placement) in s.shown {
                    guard let w = self.windows[id] else { continue }
                    if placement.visible { self.verify(w, key, s) }
                    else { self.verifyParked(w, key, s) }
                }
            }
        }
    }

    private func verifyParked(_ w: ManagedWindow, _ key: StripKey, _ s: StripState) {
        guard let requested = w.written, w.retries < 3 else { return }
        w.app.frame(of: w.id) { [weak self] real in
            guard let self, let real, self.running, !self.frozen, s.settled, self.windows[w.id] === w,
                  self.visible[key.display] == key, s.shown[w.id]?.visible == false, w.written == requested else { return }
            if abs(real.x - requested.x) <= 3 && abs(real.y - requested.y) <= 3 {
                w.retries = 0
            } else {
                w.retries += 1
                w.app.post(w.id, requested, resize: false)
                self.verifySoon()
            }
        }
    }

    private func verify(_ w: ManagedWindow, _ key: StripKey, _ s: StripState) {
        w.app.frame(of: w.id) { [weak self] f in
            guard let self, let f, let sent = w.written, s.settled, self.windows[w.id] === w, w.state == .tiled, self.handled == nil else { return }
            let display = self.display(key.display)
            let fitsHorizontally = display.map { sent.x >= $0.full.x && sent.maxX <= $0.full.maxX } ?? true
            let atDestination = abs(f.x - sent.x) <= 3 && abs(f.y - sent.y) <= 3
            if f.w > sent.w + 2, fitsHorizontally, atDestination, s.strip.grid == nil,
               s.strip.learnMinimum(w.id, width: f.w) {
                w.written = f
                self.change(key, animated: false) { _ in }
            } else if w.sizeRetries < 3,
                      (!w.trimmed && abs(f.w - sent.w) > 2 || abs(f.h - sent.h) > 2) {
                // A horizontal edge can limit width, but it must not keep a grid's height.
                // Let the next settled read check a rejected or delayed size write.
                w.sizeRetries += 1
                w.app.post(w.id, sent, resize: true); self.verifySoon()
            } else if abs(f.x - sent.x) > 3 || abs(f.y - sent.y) > 3 {
                w.retries += 1
                if w.retries <= 4 {
                    // A position correction alone should not trigger a full layout in the app.
                    w.app.post(w.id, sent, resize: abs(f.h - sent.h) > 2 || abs(f.w - sent.w) > 2)
                    self.verifySoon()
                } else {
                    // It will not stay put, so stop fighting it and let it float.
                    self.unmanageable.insert(w.app.name)
                    self.forcedFloat.insert(w.id); w.state = .floating
                    self.change(key) { $0.remove(w.id) }
                }
            } else {
                w.retries = 0
                // Settled for good at a size of its own, as terminals do when they round to whole rows.
                if w.sizeRetries < 3 { w.sizeRetries = 0 }
            }
        }
    }

    // MARK: Overlays

    private func refreshBorder() {
        guard !compositor.active, config.border, let id = focused, handled != id, let w = windows[id], w.state == .tiled,
              visible[w.key.display] == w.key, let p = strips[w.key]?.shown[id], p.visible else { return border.hide() }
        // A border can never keep perfect time with another app's window, so it steps aside while things move.
        if strips[w.key]?.settled == false { border.conceal() } else { border.show(p.frame, over: id) }
        refreshTabs(moving: true)
    }

    private func refreshOverlays() {
        guard running else { return }
        if compositor.active { border.hide(); shade.hide(); miniMap.hideNow(); return }
        refreshBorder(); border.restack()
        refreshTabs(moving: false)
        if config.dim > 0, let id = focused, let w = windows[id], visible[w.key.display] == w.key, let d = display(w.key.display) {
            shade.show(display: d.id, frame: d.full, below: id, amount: config.dim)
        } else { shade.hide() }
    }

    private func refreshTabs(moving: Bool) {
        if moving && tabBars.isEmpty { return }
        var live = Set<WindowID>()
        for key in visible.values {
            guard let s = strips[key], s.strip.grid == nil else { continue }
            for c in s.strip.columns where c.tabbed {
                guard let p = s.shown[c.activeWindow], p.visible, handled == nil else { continue }
                let owner = c.windows.min()!
                live.insert(owner)
                let bar = tabBars[owner] ?? TabBar { [weak self] in self?.pick($0) }
                tabBars[owner] = bar
                let h = s.strip.options.tabBarHeight
                bar.show(icons(c), active: c.activeWindow, frame: Rect(p.frame.x, p.frame.y - h, p.frame.w, h - 2))
            }
        }
        for (k, b) in tabBars where !live.contains(k) { b.hide(); tabBars[k] = nil }
    }

    private func icons(_ c: Column) -> [ColumnIcon] {
        c.windows.compactMap { id in windows[id].map { ColumnIcon(id: id, icon: $0.app.icon, title: $0.title.isEmpty ? $0.app.name : $0.title) } }
    }

    private func showMiniMap(hold: Bool = false) {
        guard config.miniMap, let k = swipeKey ?? activeKey, let s = strips[k], let d = display(k.display) else { return }
        miniMap.show(columns: s.strip.columns.map(icons), focused: s.strip.focusedWindow, on: d.area, hold: hold)
    }

    // MARK: Reporting

    func icon(_ pid: pid_t) -> NSImage? {
        #if DEBUG
        if pretending { return NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.sample[Int(pid)]).map { NSWorkspace.shared.icon(forFile: $0.path) } }
        #endif
        return apps[pid]?.icon
    }

    /// The windows a layout would show, in order, without applying it.
    func preview(_ g: GridShape) -> [WindowID] {
        #if DEBUG
        if pretending { return Array(snapshot.items.map(\.id).prefix(g.slots)) }
        #endif
        guard running, var s = activeKey.flatMap({ strips[$0]?.strip }) else { return [] }
        s.leaveGrid(); s.applyGrid(g)
        return s.gridWindows
    }

    private func publish() {
        guard !publishPending else { return }
        publishPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.publishPending = false
            var n = Snapshot(running: self.running, focused: self.focused, unmanageable: self.unmanageable.sorted())
            if let k = self.activeKey, let s = self.strips[k]?.strip {
                n.items = s.windows.compactMap { id in self.windows[id].map { .init(id: id, pid: $0.app.pid, title: $0.title.isEmpty ? $0.app.name : $0.title) } }
                n.ratio = s.focusedColumn.map(s.ratio(of:)); n.grid = s.grid
            }
            n.floating = self.focused.flatMap { self.windows[$0] }?.state == .floating
            if n != self.snapshot { self.snapshot = n }
        }
    }

    /// Plain description of every strip, for `sashctl list`.
    func describe() -> [String: Any] {
        func box(_ r: Rect) -> [String: Any] { ["x": r.x, "y": r.y, "width": r.w, "height": r.h] }
        return [
            "running": running,
            "motion": ["status": compositorStatus.rawValue, "active": compositor.active, "queued": queuedNavigation != nil,
                       "starts": compositor.starts, "reversals": compositor.reversals,
                       "completed": compositor.completed, "timeouts": compositor.timedOut,
                       "startMs": compositor.lastStartMilliseconds, "handoffMs": compositor.lastHandoffMilliseconds,
                       "captureFailure": compositor.lastCaptureFailure, "target": compositor.target ?? 0,
                       "lastLanded": compositor.lastLanded, "preparedWindows": compositor.preparedCount,
                       "lastTimeout": compositor.lastTimeout],
            "strips": strips.map { k, s -> [String: Any] in
                ["display": k.display, "space": k.space, "visible": visible[k.display] == k, "scroll": s.strip.scroll,
                 "layout": s.strip.grid?.rawValue ?? "strip",
                 "columns": s.strip.columns.map { c -> [String: Any] in
                     ["ratio": (s.strip.ratio(of: c) * 1000).rounded() / 1000, "tabbed": c.tabbed,
                      "windows": c.windows.map { id -> [String: Any] in
                          ["id": id, "app": windows[id]?.app.name ?? "", "title": windows[id]?.title ?? "", "focused": id == focused,
                           "visible": s.shown[id]?.visible ?? false, "frame": s.shown[id].map { box($0.frame) } ?? [:]]
                      }]
                 }]
            },
            "floating": windows.values.filter { $0.state == .floating }.map { ["id": $0.id, "app": $0.app.name, "title": $0.title] },
        ]
    }

    #if DEBUG
    private var pretending = false
    private static let sample = ["com.apple.Safari", "com.apple.TextEdit", "com.apple.Preview", "com.apple.Terminal"]
    /// Fills the board with a few Apple apps' icons, for drawing it without managing anything.
    func pretend() {
        pretending = true
        snapshot = Snapshot(running: true, items: Self.sample.indices.map { .init(id: WindowID($0 + 1), pid: pid_t($0), title: "Window \($0 + 1)") }, focused: 1, ratio: 0.5)
    }

    private(set) var timingReport = ""
    /// Collects how long each app takes to obey a move, readable on the next call.
    func collectTimings() {
        timingReport = ""
        for a in apps.values {
            a.timings { [weak self] m, s in
                func line(_ v: [Double]) -> String {
                    let o = v.sorted()
                    return o.isEmpty ? "-" : String(format: "n=%d p50=%.1f p95=%.1f max=%.1f", o.count, o[o.count / 2], o[Int(Double(o.count - 1) * 0.95)], o.last!)
                }
                self?.timingReport += "\(a.name) | move \(line(m)) | resize \(line(s))\n"
            }
        }
    }
    #endif

    // MARK: Session

    private func saveSoon() {
        guard !savePending else { return }
        savePending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.savePending = false
            if self?.running == true { self?.saveSession() }
        }
    }

    /// After a clean stop the windows are back in place, so only the order is worth keeping.
    private func saveSession(clean: Bool = false) {
        guard boot == nil else { return }
        let s = Session(
            originals: clean ? [:] : Dictionary(uniqueKeysWithValues: windows.values.map { (String($0.id), .init(pid: $0.app.pid, frame: $0.original)) }),
            strips: strips.filter { !$0.value.strip.isEmpty }.map {
                .init(display: $0.key.display, space: $0.key.space, columns: $0.value.strip.columns, focus: $0.value.strip.focusedWindow)
            })
        s.save()
    }
}

/// Column order and original frames, kept on disk so a crash or relaunch loses nothing.
struct Session: Codable {
    struct Original: Codable { var pid: pid_t; var frame: Rect }
    struct Saved: Codable { var display: String; var space: UInt64; var columns: [Column]; var focus: WindowID? }
    var originals: [String: Original]
    var strips: [Saved]

    static let folder: URL = {
        let base = ProcessInfo.processInfo.environment["SASH_STATE_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Sash")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return base
    }()
    private static let file = folder.appendingPathComponent("session.json")
    private static let queue = DispatchQueue(label: "sash.session", qos: .utility)

    static func load() -> Session? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Session.self, from: $0) } }
    func save() {
        Self.queue.async { if let d = try? JSONEncoder().encode(self) { try? d.write(to: Self.file, options: .atomic) } }
    }
}
