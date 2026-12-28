import Foundation
import SashCore

enum L10n {
    static let bundle: Bundle = {
        if Bundle.main.localizations.contains("en") { return .main }
        let resources = Bundle.module
        // A command-line debug build has no main app bundle to advertise its languages.
        let preferences = UserDefaults.standard.stringArray(forKey: "AppleLanguages") ?? Locale.preferredLanguages
        let language = Bundle.preferredLocalizations(from: resources.localizations, forPreferences: preferences).first
        if let language, let url = resources.url(forResource: language, withExtension: "lproj"),
           let translation = Bundle(url: url) { return translation }
        return resources
    }()

    /// The English source doubles as a fallback for absent keys.
    static func text(_ key: String, _ arguments: CVarArg...) -> String {
        let format = bundle.localizedString(forKey: key, value: key, table: nil)
        return arguments.isEmpty ? format : String(format: format, locale: Locale.current, arguments: arguments)
    }

    static func join(_ words: [String]) -> String {
        ListFormatter.localizedString(byJoining: words)
    }
}

extension ShortcutAction {
    var displayTitle: String {
        switch command {
        case .jump(let n): L10n.text("Focus column %lld", n)
        case .setup(let n): L10n.text("Open setup %lld", n)
        default: L10n.text(title)
        }
    }

    var displaySection: String {
        switch section {
        case "Focus": L10n.text("Focus")
        case "Arrange": L10n.text("Arrange")
        case "Width": L10n.text("Width")
        case "Layouts": L10n.text("Layouts")
        case "Setups": L10n.text("Setups")
        default: section
        }
    }
}

extension Chord {
    var displaySpoken: String {
        let keys: [String: String] = [
            "Control": L10n.text("Control"), "Option": L10n.text("Option"),
            "Shift": L10n.text("Shift"), "Command": L10n.text("Command"),
            "Left Arrow": L10n.text("Left Arrow"), "Right Arrow": L10n.text("Right Arrow"),
            "Up Arrow": L10n.text("Up Arrow"), "Down Arrow": L10n.text("Down Arrow"),
            "Page Up": L10n.text("Page Up"), "Page Down": L10n.text("Page Down"),
            "Left Bracket": L10n.text("Left Bracket"), "Right Bracket": L10n.text("Right Bracket"),
            "Backslash": L10n.text("Backslash"), "Apostrophe": L10n.text("Apostrophe"),
            "Space": L10n.text("Space"), "Tab": L10n.text("Tab"), "Return": L10n.text("Return"),
            "Escape": L10n.text("Escape"), "Delete": L10n.text("Delete"),
            "Home": L10n.text("Home"), "End": L10n.text("End"),
        ]
        return spokenParts.map { keys[$0] ?? $0 }.joined(separator: " ")
    }

    var displayCaps: [String] { caps.map { $0 == "Space" ? L10n.text("Space") : $0 } }
}

extension ShortcutStyle {
    var displayTitle: String {
        switch self {
        case .arrows: L10n.text("⌃⌥ Arrows")
        case .vim, .option, .commandOption: title
        }
    }
}

extension AppRule {
    var displayTitle: String {
        switch self {
        case .manage: L10n.text("On the strip")
        case .float: L10n.text("Floating")
        case .ignore: L10n.text("Ignored")
        }
    }
}
