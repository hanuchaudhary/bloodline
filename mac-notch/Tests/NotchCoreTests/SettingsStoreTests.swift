import Foundation
import Testing
@testable import NotchCore

@Suite final class SettingsStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "notch-\(UUID())")
    private var file: URL { directory.appending(path: "swift-settings.json") }

    deinit { try? FileManager.default.removeItem(at: directory) }

    private func load(_ text: String) throws -> Settings {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        return SettingsStore(directory: directory).load()
    }

    @Test func roundTripsInItsOwnFile() throws {
        let store = SettingsStore(directory: directory)
        #expect(store.load() == Settings())
        var settings = Settings()
        settings.look = .glass
        settings.hidden = [.codex, .gemini]
        store.save(settings)
        #expect(store.load() == settings)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["swift-settings.json"])
    }

    @Test func toleratesMissingUnknownAndWrongValues() throws {
        var glass = Settings()
        glass.look = .glass
        #expect(try load(#"{"look":"glass","later":1}"#) == glass)
        var hidden = Settings()
        hidden.hidden = [.claude]
        #expect(try load(#"{"look":"neon","hidden":["claude","other",3]}"#) == hidden)
        for text in ["", "{", "[]", #"{"look":1,"hidden":"x"}"#] { #expect(try load(text) == Settings()) }
    }
}
