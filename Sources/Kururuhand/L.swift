import Foundation

/// Every text on screen is written as L("English", "中文"). Chinese when the Mac (or this app, in System Settings) is set to Chinese, otherwise English.
func L(_ en: String, _ zh: String) -> String { Lang.zh ? zh : en }

enum Lang {
    static let zh: Bool = {
        #if DEBUG
        // Tests expect English. KURURU_LANG=zh runs them in Chinese, to look at the pictures
        if NSClassFromString("XCTestCase") != nil { return ProcessInfo.processInfo.environment["KURURU_LANG"] == "zh" }
        #endif
        let first = Locale.preferredLanguages.first ?? "en"
        return first.hasPrefix("zh") || first.hasPrefix("yue")
    }()
}
