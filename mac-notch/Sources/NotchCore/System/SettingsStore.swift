import Foundation

/// Reads and writes the settings file. The Blood app's `settings.json` in the same folder is not ours to touch.
public struct SettingsStore: Sendable {
    private let file: URL

    public init(directory: URL? = nil) {
        file = (directory ?? .applicationSupportDirectory.appending(path: "Notch")).appending(path: "swift-settings.json")
    }

    /// The saved settings, with the default for anything missing or unreadable.
    public func load() -> Settings {
        var settings = Settings()
        guard let data = try? Data(contentsOf: file) else { return settings }
        let json = JSON(data)
        settings.look = Look(rawValue: json["look"].string) ?? settings.look
        settings.hidden = Set(json["hidden"].array.compactMap { Provider(rawValue: $0.string) })
        return settings
    }

    /// Replaces the file in one step, so a reader never sees half of it.
    public func save(_ s: Settings) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(s).write(to: file, options: .atomic)
        } catch {
            NSLog("Notch: cannot save settings: %@", error.localizedDescription)
        }
    }
}
