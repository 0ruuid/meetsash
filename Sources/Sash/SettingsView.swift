import AppKit
import Carbon.HIToolbox
import SashCore
import SwiftUI

enum Pane: String, CaseIterable, Identifiable {
    case general = "General", layout = "Layout", focus = "Focus", gestures = "Gestures", shortcuts = "Shortcuts", apps = "Apps", setup = "Mac setup", about = "About"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: L10n.text("General")
        case .layout: L10n.text("Layout")
        case .focus: L10n.text("Focus")
        case .gestures: L10n.text("Gestures")
        case .shortcuts: L10n.text("Shortcuts")
        case .apps: L10n.text("Apps")
        case .setup: L10n.text("Mac setup")
        case .about: L10n.text("About")
        }
    }
    var glyph: Glyph.Name {
        switch self {
        case .general: .settings
        case .layout: .widths
        case .focus: .strip
        case .gestures: .hand
        case .shortcuts: .keys
        case .apps: .layouts
        case .setup: .safe
        case .about: .book
        }
    }
    /// One line under the heading.
    var says: String {
        switch self {
        case .general: L10n.text("When Sash runs, and where it keeps your settings.")
        case .layout: L10n.text("How much room your windows get.")
        case .focus: L10n.text("What happens to the window you are using.")
        case .gestures: L10n.text("Slide the row with your fingers.")
        case .shortcuts: L10n.text("They work in every app while Sash is on.")
        case .apps: L10n.text("Choose which apps join the row.")
        case .setup: L10n.text("What macOS needs before Sash can work well.")
        case .about: ""
        }
    }
}

struct SettingsView: View {
    @ObservedObject var app: AppController
    @ObservedObject var store: ConfigStore
    @ObservedObject var engine: Engine
    @ObservedObject var updater: Updater
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if app.greeting { Welcome(app: app, store: store) } else {
                HStack(spacing: 0) { Sidebar(app: app); detail }
            }
        }
        .frame(minWidth: 720, minHeight: 520)
        .background(Color.page)
        .tint(.brandText)
        .ignoresSafeArea()
    }

    @ViewBuilder private var detail: some View {
        if app.pane == .about { AboutPane(app: app) } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Heading(app.pane.title)
                        Text(app.pane.says).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { app.giveFeedback() } label: { HStack(spacing: 7) { Glyph(.chat, size: 16); Text(L10n.text("Feedback")) } }.buttonStyle(Pill(kind: .quiet, small: true)).padding(.top, 7)
                }.padding(EdgeInsets(top: 30, leading: 30, bottom: 6, trailing: 30))
                preview.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).padding(EdgeInsets(top: 8, leading: 20, bottom: 0, trailing: 20))
                Group {
                    switch app.pane {
                    case .layout: layout
                    case .focus: focus
                    case .gestures: gestures
                    case .shortcuts: ShortcutsPane(app: app, store: store)
                    case .apps: AppsPane(store: store, engine: engine)
                    case .setup: SetupPane(app: app)
                    default: general
                    }
                }.formStyle(.grouped).scrollContentBackground(.hidden).listRowBackground(Color.tile)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// Stays in view while you change the settings under it.
    @ViewBuilder private var preview: some View {
        switch app.pane {
        case .layout: RowPreview(config: c, hint: .click)
        case .focus: RowPreview(config: c, hint: .click, showsFocus: true)
        case .gestures: RowPreview(config: c, hint: .scroll)
        default: EmptyView()
        }
    }

    private func bool(_ v: Bool, _ section: String, _ key: String) -> Binding<Bool> { Binding(get: { v }, set: { store.set(section, key, .bool($0)) }) }
    private func number(_ v: Double, _ section: String, _ key: String) -> Binding<Double> { Binding(get: { v }, set: { store.set(section, key, .number($0)) }) }
    private var c: Config { store.config }

    private func slider(_ title: String, _ v: Double, _ section: String, _ key: String, _ range: ClosedRange<Double>, step: Double, format: @escaping (Double) -> String) -> some View {
        LabeledContent(title) {
            HStack {
                // Rounded here instead of with Slider's own step, which draws a tick mark for every stop.
                Slider(value: Binding(get: { v }, set: { let n = ($0 / step).rounded() * step; if n != v { store.set(section, key, .number(n)) } }), in: range).labelsHidden().frame(width: 200).accessibilityLabel(title)
                Text(format(v)).monospacedDigit().foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
            }
        }
    }

    /// A label and a button, level with each other.
    private func line<B: View>(_ title: String, @ViewBuilder _ button: () -> B) -> some View { HStack { Text(title); Spacer(); button() } }

    private func look(_ title: String) -> some View { Button(title) { updater.check(asked: true) }.buttonStyle(Pill(kind: .quiet, small: true)) }

    private var general: some View {
        Form {
            Section {
                Toggle(L10n.text("Manage windows"), isOn: Binding(get: { engine.snapshot.running }, set: { engine.run($0 ? .start : .stop) })).disabled(!app.trusted)
                Toggle(L10n.text("Open Sash at login"), isOn: Binding(get: { app.opensAtLogin }, set: { app.openAtLogin($0) }))
                Toggle(L10n.text("Start managing when Sash opens"), isOn: bool(c.startOnLaunch, "options", "start_on_launch"))
                Toggle(L10n.text("Remember column order"), isOn: bool(c.restoreSession, "options", "restore_session"))
                if let e = app.loginError { Text(e).foregroundStyle(.red) }
            }
            Section {
                line(L10n.text("Settings file")) {
                    Button(L10n.text("Open sash.toml")) { NSWorkspace.shared.open([store.url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: .init()) }.buttonStyle(Pill(kind: .quiet, small: true))
                }
                if !store.badLines.isEmpty {
                    Warning(L10n.text("Could not read line %@. Those settings use their defaults.", L10n.join(store.badLines.map(String.init))))
                }
                line(L10n.text("Terminal command")) { Button(L10n.text("Install sashctl")) { app.installCLI() }.buttonStyle(Pill(kind: .quiet, small: true)) }
                if let m = app.cliMessage { Text(m).foregroundStyle(.secondary).textSelection(.enabled) }
            } footer: { Text(L10n.text("Edits to the file apply as soon as you save it.")) }
            Section {
                Toggle(L10n.text("Update Sash by itself"), isOn: bool(c.autoUpdate, "options", "auto_update"))
                switch updater.state {
                case .idle: line(L10n.text("Sash %@", Updater.current)) { look(L10n.text("Check now")) }
                case .checking: line(L10n.text("Checking")) { ProgressView().controlSize(.small) }
                case .newest: line(L10n.text("Sash %@ is the newest version", Updater.current)) { look(L10n.text("Check again")) }
                case .fetching(let v): line(L10n.text("Getting Sash %@", v.description)) { ProgressView().controlSize(.small) }
                case .ready(let v): line(L10n.text("Sash %@ is ready", v.description)) { Button(L10n.text("Restart Sash")) { updater.restart() }.buttonStyle(Pill(small: true)) }
                case .out(let v): line(L10n.text("Sash %@ is out", v.description)) { Button(L10n.text("Open the download page")) { NSWorkspace.shared.open(Updater.page(v)) }.buttonStyle(Pill(small: true)) }
                case .failed(let why): line(why) { look(L10n.text("Try again")) }
                }
            } header: { Text(L10n.text("Updates")) } footer: { Text(L10n.text("Sash looks on GitHub once a day. A new version goes in when Sash quits, or when you restart it here.")) }
        }
    }

    private var layout: some View {
        Form {
            Section(L10n.text("Spacing")) {
                slider(L10n.text("Between windows"), c.layout.gapInner, "layout", "gap_inner", 0...64, step: 1) { L10n.text("%lld pt", Int($0)) }
                slider(L10n.text("Around the edge"), c.layout.gapOuter, "layout", "gap_outer", 0...64, step: 1) { L10n.text("%lld pt", Int($0)) }
                slider(L10n.text("Off-screen sliver"), c.layout.sliver, "layout", "sliver_width", 1...40, step: 1) { L10n.text("%lld pt", Int($0)) }
            }
            Section(L10n.text("Widths")) {
                Picker(L10n.text("New windows open at"), selection: number(c.layout.defaultWidth, "layout", "default_column_width")) {
                    Text(L10n.text("Their own size")).tag(0.0); Text(L10n.text("A third")).tag(0.3333); Text(L10n.text("Half")).tag(0.5); Text(L10n.text("Two thirds")).tag(0.6667); Text(L10n.text("Full width")).tag(1.0)
                }
                LabeledContent(L10n.text("Next width steps through"), value: L10n.join(c.layout.presets.map { $0.formatted(.percent.precision(.fractionLength(0))) }))
            }
            Section {
                slider(L10n.text("Slide time"), c.animationMs, "look", "animation_ms", 0...600, step: 20) { $0 == 0 ? L10n.text("Off") : L10n.text("%lld ms", Int($0)) }.disabled(reduceMotion)
            } header: { Text(L10n.text("Motion")) } footer: { if reduceMotion { Text(L10n.text("Reduce Motion is on in macOS, so windows go straight to their places.")) } }
            Section {
                Toggle(L10n.text("Animate window transitions"), isOn: bool(c.compositeSlides, "look", "composite_slides"))
                    .disabled(reduceMotion)
                switch engine.compositorStatus {
                case .permissionRequired:
                    Button(L10n.text("Allow Screen Recording")) {
                        _ = CGRequestScreenCaptureAccess()
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                            NSWorkspace.shared.open(url)
                        }
                        engine.refreshCompositorPermission()
                    }
                case .ready: Text(L10n.text("Ready")).foregroundStyle(.secondary)
                case .preparing: Text(L10n.text("Preparing window images")).foregroundStyle(.secondary)
                case .unsupported: Text(L10n.text("Current layout uses direct movement")).foregroundStyle(.secondary)
                case .captureUnavailable: Text(L10n.text("Window images unavailable")).foregroundStyle(.secondary)
                case .disabled: EmptyView()
                }
            } footer: {
                Text(L10n.text("Window clicks, shortcuts and layout changes share one animation. Images stay in memory. If an image is unavailable, windows move directly."))
            }
        }
    }

    private var focus: some View {
        Form {
            Section {
                Picker(L10n.text("Centre the focused column"), selection: Binding(get: { c.layout.center }, set: { store.set("layout", "center_focused_column", .string($0.rawValue)) })) {
                    Text(L10n.text("Never")).tag(CenterMode.never); Text(L10n.text("When it does not fit beside the last one")).tag(CenterMode.onOverflow); Text(L10n.text("Always")).tag(CenterMode.always)
                }
                Toggle(L10n.text("Centre the row when everything fits"), isOn: bool(c.layout.centerWhenFits, "layout", "center_when_fits"))
                Toggle(L10n.text("Focus follows the pointer"), isOn: bool(c.focusFollowsMouse, "input", "focus_follows_mouse"))
            }
            Section(L10n.text("Highlight")) {
                Toggle(L10n.text("Border around the focused window"), isOn: bool(c.border, "look", "focus_border"))
                if c.border {
                    Picker(L10n.text("Border colour"), selection: Binding(get: { c.borderColor.uppercased() }, set: { store.set("look", "border_color", .string($0)) })) {
                        Text(L10n.text("Vermilion")).tag(Config.brandColor); Text(L10n.text("Marigold")).tag("#FFB52E"); Text(L10n.text("System accent")).tag("")
                        if !["", "#FFB52E", Config.brandColor].contains(c.borderColor.uppercased()) { Text(c.borderColor).tag(c.borderColor.uppercased()) }
                    }
                    slider(L10n.text("Border thickness"), c.borderWidth, "look", "border_width", 1...12, step: 1) { L10n.text("%lld pt", Int($0)) }
                }
                slider(L10n.text("Dim other windows"), c.dim, "look", "dim_others", 0...0.8, step: 0.05) { $0 == 0 ? L10n.text("Off") : $0.formatted(.percent.precision(.fractionLength(0))) }
                Toggle(L10n.text("Show the mini-map while moving"), isOn: bool(c.miniMap, "look", "mini_map"))
            }
        }
    }

    private var gestures: some View {
        Form {
            Section {
                Toggle(L10n.text("Hold ⌥ and scroll to slide the strip"), isOn: bool(c.optionScroll, "input", "option_scroll"))
                Picker(L10n.text("Finger swipe"), selection: Binding(get: { c.swipeFingers }, set: { store.set("input", "finger_swipe", .number(Double($0))) })) {
                    Text(L10n.text("Off")).tag(0); Text(L10n.text("3 fingers")).tag(3); Text(L10n.text("4 fingers")).tag(4)
                }
                if let conflict = Gestures.conflict(fingers: c.swipeFingers) {
                    HStack {
                        Warning(L10n.text("macOS uses %lld fingers for “%@”. Change it so both do not move at once.", c.swipeFingers, L10n.text(conflict)))
                        Spacer()
                        Button(L10n.text("Open")) { app.open(conflict.hasPrefix("Three") ? "com.apple.Accessibility-Settings.extension" : "com.apple.Trackpad-Settings.extension") }
                    }
                }
            }
            Section {
                Toggle("Move windows during a swipe", isOn: bool(c.liveSwipe, "input", "live_swipe"))
                Toggle(L10n.text("Natural direction"), isOn: bool(c.naturalSwipe, "input", "natural_direction"))
                slider(L10n.text("Speed"), c.scrollSpeed, "input", "scroll_speed", 0.2...4, step: 0.1) { String(format: "%.1f×", $0) }
            }
        }
    }
}

/// Something to look at, with the icon in front.
private struct Warning: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View { HStack(alignment: .top, spacing: 8) { Glyph(.notice, size: 17, lit: .brandWarning); Text(text).fixedSize(horizontal: false, vertical: true) }.foregroundStyle(Color.brandWarning) }
}

// MARK: Sidebar

private struct Sidebar: View {
    @ObservedObject var app: AppController
    @State private var over: Pane?
    @Namespace private var place
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack(alignment: .topLeading) {
            Scenery(cable: 0.735, cabins: "ac", scale: 0.4, speed: 11, mid: 0.2, front: 0.105, deep: 1.32)
            VStack(alignment: .leading, spacing: 2) {
                Logo().frame(height: 26).foregroundStyle(.white).padding(EdgeInsets(top: 46, leading: 10, bottom: 14, trailing: 0))
                ForEach(Pane.allCases, content: row)
            }.padding(.horizontal, 10)
            .focusable().focusEffectDisabled()
            .onMoveCommand { d in
                let all = Pane.allCases, i = all.firstIndex(of: app.pane)! + (d == .down ? 1 : d == .up ? -1 : 0)
                if all.indices.contains(i) { go(all[i]) }
            }
        }.frame(width: 196)
    }

    private func go(_ p: Pane) { withAnimation(still ? nil : .spring(response: 0.3, dampingFraction: 0.82)) { app.pane = p } }

    private func row(_ p: Pane) -> some View {
        let on = app.pane == p
        return Button { go(p) } label: {
            HStack(spacing: 10) {
                Glyph(p.glyph, size: 18, lit: on ? .vermilion : .white)
                Text(p.title).font(.system(size: 13.5, weight: .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? Color.ink : .white).padding(.horizontal, 11).frame(height: 33)
            .background {
                if on { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white).shadow(color: .black.opacity(0.18), radius: 5, y: 2).matchedGeometryEffect(id: "on", in: place) }
                else if over == p { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white.opacity(0.14)) }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 ? p : over == p ? nil : over }.accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: First run

/// The whole window until Sash has its permission, and once more to say that it works.
private struct Welcome: View {
    @ObservedObject var app: AppController
    @ObservedObject var store: ConfigStore

    var body: some View {
        ZStack(alignment: .top) {
            Scenery(cable: 0.575, cabins: "ebcfad", scale: 0.62, speed: app.trusted ? 44 : 18, towers: true, mid: 0.27, front: 0.15, deep: 1.18)
            VStack(spacing: 12) {
                if app.trusted { ready } else { ask }
            }.foregroundStyle(.white).multilineTextAlignment(.center).padding(.top, 62).padding(.horizontal, 40).transition(.opacity)
            VStack {
                Spacer()
                if !app.trusted {
                    Text(L10n.text("Already on, but nothing happens? Remove Sash from the list with the minus button, then add it again."))
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 7).background(Capsule().fill(.black.opacity(0.5))).padding(.bottom, 18)
                }
            }
        }
    }

    @ViewBuilder private var ask: some View {
        Heading(styled: L10n.text("Your Mac windows, |side by side"), size: 44)
        Text(L10n.text("Sash needs one permission to move them. macOS calls it Accessibility.\nFind Sash in the list and turn it on. Sash starts by itself.")).font(.system(size: 15)).lineSpacing(3)
        HStack(spacing: 10) {
            Button(L10n.text("Open Accessibility Settings")) { app.askForPermission() }.buttonStyle(Pill(kind: .light)).keyboardShortcut(.defaultAction)
            Button(L10n.text("Look around first")) { app.greeting = false; app.pane = .general }.buttonStyle(Pill(kind: .clear))
        }.padding(.top, 8)
    }

    @ViewBuilder private var ready: some View {
        Heading(styled: L10n.text("Sash is |on"), size: 50)
        HStack(spacing: 26) {
            ForEach([("focus-right", L10n.text("Next window")), ("cycle-width", L10n.text("Change width")), ("layout-4", L10n.text("See four at once"))], id: \.0) { id, says in
                if let a = ShortcutAction.all.first(where: { $0.id == id }), let c = store.config.chord(for: a) {
                    VStack(spacing: 7) { KeyCaps(chord: c); Text(says).font(.system(size: 13.5, weight: .medium)) }
                }
            }
        }.padding(.top, 6)
        Text(L10n.text("Everything else is under the Sash icon in the menu bar.")).font(.system(size: 14))
        HStack(spacing: 10) {
            Button(L10n.text("Done")) { app.closeSettings() }.buttonStyle(Pill(kind: .light)).keyboardShortcut(.defaultAction)
            Button(L10n.text("All shortcuts")) { app.greeting = false; app.pane = .shortcuts }.buttonStyle(Pill(kind: .clear))
        }.padding(.top, 8)
    }
}

// MARK: Shortcuts

private struct ShortcutsPane: View {
    @ObservedObject var app: AppController
    @ObservedObject var store: ConfigStore
    @State private var recording: String?
    @State private var monitor: Any?
    @State private var search = ""
    @State private var system: Set<HotKeys.SystemKey> = []

    /// Every action, grouped for reading. The nine jumps would bury the rest, so they come last.
    private static let groups: [(title: String, actions: [ShortcutAction])] = {
        let jumps = ShortcutAction.all.filter { $0.id.hasPrefix("jump-") }
        let rest = ["Focus", "Arrange", "Width", "Layouts"].map { section in
            let actions = ShortcutAction.all.filter { $0.section == section && !$0.id.hasPrefix("jump-") }
            return (actions.first?.displaySection ?? section, actions)
        }
        return rest + [(L10n.text("Jump to a column"), jumps)]
    }()

    var body: some View {
        let conflicts = store.config.conflicts()
        let found = Self.groups.map { g in (title: g.title, actions: g.actions.filter(matches)) }.filter { !$0.actions.isEmpty }
        Form {
            Section {
                HStack(spacing: 8) {
                    Glyph(.search, size: 17).foregroundStyle(.secondary)
                    TextField(L10n.text("Find a shortcut"), text: $search, prompt: Text(L10n.text("Find a shortcut"))).labelsHidden().textFieldStyle(.plain)
                    if !search.isEmpty {
                        Button { search = "" } label: { Glyph(.close, size: 12).foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel(L10n.text("Clear search"))
                    }
                }
            } footer: { if search.isEmpty { Text(L10n.text("Click a shortcut to change it.")) } }
            ForEach(found, id: \.title) { g in
                Section(g.title) { ForEach(g.actions) { row($0, conflicts.contains($0.id)) } }
            }
            if found.isEmpty { Text(L10n.text("No shortcut matches “%@”.", search)).foregroundStyle(.secondary) }
            if search.isEmpty { pointer; style }
        }
        .onAppear { system = HotKeys.systemKeys() }
        .onDisappear { stop() }
    }

    private var pointer: some View {
        Section(L10n.text("Trackpad and mouse")) {
            LabeledContent(L10n.text("Slide the strip"), value: store.config.optionScroll ? L10n.text("Hold ⌥ and scroll") : L10n.text("Off"))
            LabeledContent(L10n.text("Slide it with a swipe"), value: store.config.swipeFingers > 0 ? L10n.text("%lld fingers", store.config.swipeFingers) : L10n.text("Off"))
            LabeledContent(L10n.text("Reorder columns"), value: L10n.text("Drag a title bar"))
            LabeledContent(L10n.text("Set a width"), value: L10n.text("Drag a window edge"))
            Button(L10n.text("Change gestures…")) { app.pane = .gestures }
        }
    }

    private var style: some View {
        Section {
            Picker(L10n.text("Keys"), selection: Binding(get: { store.config.style }, set: { store.set("shortcuts", "style", .string($0.rawValue)) })) {
                ForEach(ShortcutStyle.allCases, id: \.self) { Text($0.displayTitle).tag($0) }
            }
            Toggle(L10n.text("Short extras: ⌥← ⌥→ and ⌃⇥"), isOn: Binding(get: { store.config.aliases }, set: { store.set("shortcuts", "short_aliases", .bool($0)) }))
            if !store.config.custom.isEmpty {
                Button(L10n.text("Undo all my changes")) { store.config.custom.keys.sorted().forEach { store.set("shortcuts.custom", $0, nil) } }
            }
        } header: { Text(L10n.text("Style")) } footer: { Text(L10n.text("The extras replace word jumps in text and tab switching in browsers, so they start off.")) }
    }

    private func matches(_ a: ShortcutAction) -> Bool {
        let words = search.lowercased().split(separator: " ")
        guard !words.isEmpty else { return true }
        let chord = store.config.chord(for: a)
        let text = [a.displayTitle, a.title, a.displaySection, a.section, chord?.displaySpoken ?? "", chord?.spoken ?? "", chord?.displayCaps.joined() ?? ""].joined(separator: " ").lowercased()
        return words.allSatisfy { text.contains($0) }
    }

    private func row(_ a: ShortcutAction, _ conflict: Bool) -> some View {
        let chord = store.config.chord(for: a), on = recording == a.id
        let taken = app.hotKeys.refused.contains(a.id) || chord.flatMap(HotKeys.key).map(system.contains) == true
        let extra = store.config.aliases ? ShortcutAction.aliases.first { $0.1 == a.command }?.0 : nil
        return LabeledContent {
            HStack(spacing: 8) {
                if let extra, !on { KeyCaps(chord: extra); Text(L10n.text("or")).font(.callout).foregroundStyle(.secondary) }
                Button { on ? stop() : record(a) } label: {
                    if on { Text(L10n.text("Press keys")).foregroundStyle(Color.brandText) }
                    else if let chord { KeyCaps(chord: chord) }
                    else { Text(L10n.text("None")).foregroundStyle(.secondary) }
                }
                .buttonStyle(.plain).contentShape(Rectangle()).help(on ? L10n.text("Cancel") : L10n.text("Click to change"))
                .accessibilityLabel(on ? L10n.text("Recording. Press keys for %@", a.displayTitle) : L10n.text("%1$@: %2$@", a.displayTitle, chord?.displaySpoken ?? L10n.text("no shortcut"))).accessibilityHint(L10n.text("Changes this shortcut"))
                Menu {
                    Button(L10n.text("Change")) { record(a) }
                    Button(L10n.text("Remove")) { store.set("shortcuts.custom", a.id, .string("")) }.disabled(chord == nil)
                    Button(L10n.text("Use default")) { store.set("shortcuts.custom", a.id, nil) }.disabled(store.config.custom[a.id] == nil)
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).tint(.secondary).frame(width: 20).accessibilityLabel(L10n.text("More for %@", a.displayTitle))
            }
        } label: {
            Text(a.displayTitle)
            if on { Text(L10n.text("Esc cancels, Delete removes the shortcut")) }
            else if conflict { Text(L10n.text("Used by another action")).foregroundStyle(Color.brandWarning) }
            else if taken { Text(L10n.text("macOS or another app already uses this")).foregroundStyle(Color.brandWarning) }
        }
    }

    private func record(_ a: ShortcutAction) {
        stop()
        recording = a.id
        app.hotKeys.unregister()   // otherwise pressing a current shortcut would run it
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let m = e.modifierFlags
            var mods: Modifiers = []
            if m.contains(.control) { mods.insert(.control) }
            if m.contains(.option) { mods.insert(.option) }
            if m.contains(.shift) { mods.insert(.shift) }
            if m.contains(.command) { mods.insert(.command) }
            if mods.isEmpty && Int(e.keyCode) == kVK_Escape { stop(); return nil }
            if mods.isEmpty && [kVK_Delete, kVK_ForwardDelete].contains(Int(e.keyCode)) {
                store.set("shortcuts.custom", a.id, .string("")); stop(); return nil
            }
            guard let key = KeyMap.name(Int(e.keyCode)), !mods.subtracting(.shift).isEmpty || (key.hasPrefix("f") && key.count > 1) else { NSSound.beep(); return nil }
            store.set("shortcuts.custom", a.id, .string(Chord(mods, key).text))
            stop()
            return nil
        }
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        if recording != nil { recording = nil; app.refreshInput() }
    }
}

// MARK: Apps

private struct AppsPane: View {
    @ObservedObject var store: ConfigStore
    @ObservedObject var engine: Engine

    private struct Row: Identifiable { var id: String; var name: String; var icon: NSImage? }
    private var rows: [Row] {
        var seen = Set<String>()
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap { a in
            a.bundleIdentifier.map { Row(id: $0, name: a.localizedName ?? $0, icon: a.icon) }
        }
        let saved = store.config.apps.keys.map { id -> Row in
            let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            return Row(id: id, name: u?.deletingPathExtension().lastPathComponent ?? id, icon: u.map { NSWorkspace.shared.icon(forFile: $0.path) })
        }
        return (running + saved).filter { seen.insert($0.id).inserted }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        Form {
            if !engine.snapshot.unmanageable.isEmpty {
                Section(L10n.text("Could not be managed")) {
                    Text(L10n.text("%@ moved back every time, so those windows float.", L10n.join(engine.snapshot.unmanageable))).foregroundStyle(.secondary)
                }
            }
            Section {
                ForEach(rows) { r in
                    Picker(selection: Binding(get: { store.config.apps[r.id]?.rawValue ?? "auto" }, set: { store.set("apps", r.id, $0 == "auto" ? nil : .string($0)) })) {
                        Text(Config.defaultRules[r.id].map { L10n.text("Automatic (%@)", $0.displayTitle) } ?? L10n.text("Automatic")).tag("auto")
                        Text(L10n.text("On the strip")).tag("manage"); Text(L10n.text("Floating")).tag("float"); Text(L10n.text("Ignored")).tag("ignore")
                    } label: {
                        HStack { if let i = r.icon { Image(nsImage: i).resizable().frame(width: 20, height: 20) }; Text(r.name) }
                    }
                }
            } footer: { Text(L10n.text("Automatic puts normal resizable windows on the strip and leaves dialogs, panels and fixed-size windows floating.")) }
        }
    }
}

// MARK: Setup

private struct SetupPane: View {
    @ObservedObject var app: AppController
    var body: some View {
        Form {
            Section {
                check(app.trusted, L10n.text("Accessibility"), app.trusted ? L10n.text("Sash can move windows.") : L10n.text("Sash cannot move windows yet."), L10n.text("Turn on")) { app.greeting = true }
                check(!app.stageManager, L10n.text("Stage Manager"), app.stageManager ? L10n.text("It moves windows too. Turn it off while using Sash.") : L10n.text("Off."), L10n.text("Open Settings")) { app.open("com.apple.Desktop-Settings.extension") }
                check(NSScreen.screensHaveSeparateSpaces, L10n.text("Separate Spaces for each display"), NSScreen.screensHaveSeparateSpaces ? L10n.text("On, so each display keeps its own strip.") : L10n.text("Turn on “Displays have separate Spaces” under Mission Control so each display keeps its own strip."), L10n.text("Open Settings")) { app.open("com.apple.Desktop-Settings.extension") }
                check(app.rivals.isEmpty, L10n.text("Other window managers"), app.rivals.isEmpty ? L10n.text("None running.") : L10n.text("Quit %@. Two managers fight over the same windows.", L10n.join(app.rivals)), nil) {}
            } header: { Text(L10n.text("Checks")) } footer: { Text(L10n.text("System Integrity Protection stays on. Sash never asks you to turn it off.")) }
        }.onAppear { app.refreshChecks() }
    }

    private func check(_ ok: Bool, _ title: String, _ detail: String, _ button: String?, _ action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Glyph(ok ? .safe : .notice, size: 24, lit: ok ? .vermilion : .brandWarning).accessibilityLabel(ok ? L10n.text("OK") : L10n.text("Needs attention"))
                VStack(alignment: .leading, spacing: 2) { Text(title); Text(detail).font(.callout).foregroundStyle(.secondary) }
            }.accessibilityElement(children: .combine)
            Spacer()
            if !ok, let button { Button(button, action: action).buttonStyle(Pill(kind: .quiet, small: true)).accessibilityLabel(L10n.text("Open settings for %@", title)) }
        }
    }
}

private struct AboutPane: View {
    var app: AppController
    var body: some View {
        ZStack(alignment: .top) {
            Scenery(cable: 0.66, cabins: "dbfa", scale: 0.5, towers: true, mid: 0.22, front: 0.12, deep: 1.3)
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 92, height: 92).accessibilityHidden(true)
                Heading(styled: L10n.text("Free, for |everyone"), size: 44)
                Text(L10n.text("Version %@, open source under the MIT license.\nNo account and no tracking. It goes online only for updates and your feedback.", Updater.current))
                    .font(.system(size: 14)).lineSpacing(3).multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    Button { NSWorkspace.shared.open(Brand.repository) } label: { HStack(spacing: 8) { Glyph(.github, size: 17); Text(L10n.text("View on GitHub")) } }.buttonStyle(Pill(kind: .light))
                    Button { app.giveFeedback() } label: { HStack(spacing: 8) { Glyph(.chat, size: 17, lit: .white); Text(L10n.text("Send feedback")) } }.buttonStyle(Pill(kind: .clear))
                }.padding(.top, 8)
            }.foregroundStyle(.white).padding(.top, 44)
        }
    }
}
