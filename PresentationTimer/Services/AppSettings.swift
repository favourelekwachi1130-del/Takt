import Foundation

/// User preferences stored in `UserDefaults`.
enum AppSettings {
    private static let skipDNDPromptKey = "skipDNDPrompt"
    private static let askAboutFocusBeforeTalkKey = "askAboutFocusBeforeTalk"

    /// Legacy flag from the old Focus sheet. Kept so existing installs stay readable.
    static var skipDNDPrompt: Bool {
        get { UserDefaults.standard.bool(forKey: skipDNDPromptKey) }
        set { UserDefaults.standard.set(newValue, forKey: skipDNDPromptKey) }
    }

    /// Off by default so Start opens the talk. Settings can turn the Focus reminder back on.
    static var askAboutFocusBeforeTalk: Bool {
        get { UserDefaults.standard.bool(forKey: askAboutFocusBeforeTalkKey) }
        set { UserDefaults.standard.set(newValue, forKey: askAboutFocusBeforeTalkKey) }
    }
}
