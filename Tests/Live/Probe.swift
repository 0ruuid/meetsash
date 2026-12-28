// Test helper. "frames": window positions straight from the window server. "send <tag> <words>": tells a fixture what to do.
import AppKit
let a = CommandLine.arguments
if a[1] == "send" {
    DistributedNotificationCenter.default().postNotificationName(.init("sash.fixture.\(a[2])"), object: a[3], userInfo: nil, deliverImmediately: true)
} else if a[1] == "arrow" {
    let key: CGKeyCode = a[2] == "left" ? 123 : 124
    guard CGPreflightPostEventAccess(), let source = CGEventSource(stateID: .combinedSessionState) else { exit(1) }
    source.localEventsSuppressionInterval = 0
    let keys: [(CGKeyCode, Bool, CGEventFlags)] = [
        (59, true, .maskControl), (58, true, [.maskControl, .maskAlternate]),
        (key, true, [.maskControl, .maskAlternate]), (key, false, [.maskControl, .maskAlternate]),
        (58, false, .maskControl), (59, false, [])
    ]
    for (code, down, flags) in keys {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { exit(1) }
        if code == 58 || code == 59 { event.type = .flagsChanged }
        // Include the device flags for the left Control and Option keys.
        let control = flags.contains(.maskControl) ? UInt64(0x0001) : 0
        let option = flags.contains(.maskAlternate) ? UInt64(0x0020) : 0
        event.flags = CGEventFlags(rawValue: flags.rawValue | control | option)
        event.post(tap: .cghidEventTap)
        usleep(5_000)
    }
} else if a[1] == "wheel" {
    guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                              wheel1: Int32(a[2])!, wheel2: 0, wheel3: 0) else { exit(1) }
    event.flags = .maskAlternate
    event.post(tap: .cghidEventTap)
} else if a[1] == "move" {
    let point = CGPoint(x: Double(a[2])!, y: Double(a[3])!)
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
} else if a[1] == "click" {
    let point = CGPoint(x: Double(a[2])!, y: Double(a[3])!)
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(15_000)
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else { exit(1) }
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.post(tap: .cghidEventTap)
        usleep(12_000)
    }
} else if a[1] == "display-width" { print(NSScreen.screens.first?.frame.maxX ?? 0) }
else if a[1] == "frames" { frames() } else {
    // "serve": answers one line at a time, which saves starting a process for every look.
    setvbuf(stdout, nil, _IOLBF, 0)
    while let line = readLine() {
        let p = line.split(separator: " ", maxSplits: 2).map(String.init)
        switch p[0] {
        case "send": DistributedNotificationCenter.default().postNotificationName(.init("sash.fixture.\(p[1])"), object: p[2], userInfo: nil, deliverImmediately: true)
        case "order":
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]
            for w in list where (w["kCGWindowOwnerName"] as? String ?? "").hasPrefix("SashFixture") && w["kCGWindowLayer"] as? Int == 0 {
                print(w["kCGWindowNumber"]!)
            }
        case "front":
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]
            print(list.first { $0["kCGWindowLayer"] as? Int == 0 && !($0["kCGWindowOwnerName"] as? String ?? "").hasPrefix("Sash ") && $0["kCGWindowOwnerName"] as? String != "Sash" }?["kCGWindowOwnerName"] ?? "")
        case "watch": watch(Double(p[1])!)
        default: frames()
        }
        print(".")
    }
}
func frames() {
    let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]
    for w in list where (w["kCGWindowOwnerName"] as? String ?? "").hasPrefix("SashFixture") && w["kCGWindowLayer"] as? Int == 0 {
        let b = w["kCGWindowBounds"] as! [String: Double]
        print(w["kCGWindowNumber"]!, b["X"]!, b["Y"]!, b["Width"]!, b["Height"]!, (w["kCGWindowIsOnscreen"] as? Bool ?? false) ? 1 : 0)
    }
}
/// Follows the test windows for a while: one line for every change of place or width, with its time in milliseconds on the system clock.
func watch(_ seconds: Double) {
    let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]
    let ids = list.filter { ($0["kCGWindowOwnerName"] as? String ?? "").hasPrefix("SashFixture") && $0["kCGWindowLayer"] as? Int == 0 }.map { $0["kCGWindowNumber"] as! CGWindowID }
    var raw = ids.map { UnsafeRawPointer(bitPattern: UInt($0)) }
    let array = CFArrayCreate(nil, &raw, raw.count, nil)!
    var last: [CGWindowID: (Double, Double)] = [:], out = ""
    let start = CACurrentMediaTime()
    while CACurrentMediaTime() - start < seconds {
        for w in CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]] ?? [] {
            let id = w["kCGWindowNumber"] as! CGWindowID, b = w["kCGWindowBounds"] as! [String: Double], now = (b["X"]!, b["Width"]!)
            if let l = last[id], l == now { continue }
            last[id] = now; out += String(format: "%.1f %d %.0f %.0f\n", CACurrentMediaTime() * 1000, id, now.0, now.1)
        }
        usleep(3000)
    }
    print(out, terminator: "")
}
