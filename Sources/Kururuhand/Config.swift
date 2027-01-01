import Foundation

/// Where things are kept, and the few settings that are only numbers
enum Settings {
    /// Taught things are saved in here, in the folder “moves”
    static let dir = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("io.github.tckong5.kururuhand", isDirectory: true)

    static let pullKey = "pullStrength", scrollKey = "scrollLines"
    /// How hard the hand pulls back, 1–10
    static var pull: Double { min(10, max(1, UserDefaults.standard.object(forKey: pullKey) as? Double ?? 5)) }
    /// Negative = scroll down. If it goes the wrong way: defaults write io.github.tckong5.kururuhand scrollLines 5
    static var scrollLines: Int32 { Int32(clamping: UserDefaults.standard.object(forKey: scrollKey) as? Int ?? -5) }
}
