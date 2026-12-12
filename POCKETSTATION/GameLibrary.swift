import SwiftUI

struct PocketGame: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var system: String
    var filename: String
    var storedFilename: String
    var isFavorite = false
}

@MainActor
final class GameLibrary: ObservableObject {
    @Published var games: [PocketGame] = [] { didSet { save() } }
    let systems = ["Все системы", "PlayStation", "PSP", "Game Boy", "Game Boy Color", "Game Boy Advance", "Nintendo DS", "Nintendo 64", "SNES", "NES", "Sega Mega Drive", "Xbox (2001)"]
    private let folder: URL
    private let metadata: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let root = base.appendingPathComponent("POCKETSTATION", isDirectory: true)
        folder = root.appendingPathComponent("Games", isDirectory: true)
        metadata = root.appendingPathComponent("library.json")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: metadata), let decoded = try? JSONDecoder().decode([PocketGame].self, from: data) { games = decoded }
    }

    func importFiles(_ urls: [URL], system: String) {
        for source in urls {
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            let stored = UUID().uuidString + "_" + source.lastPathComponent
            do {
                try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(stored))
                games.insert(PocketGame(title: source.deletingPathExtension().lastPathComponent, system: system, filename: source.lastPathComponent, storedFilename: stored), at: 0)
            } catch { print("Import error: \\(error)") }
        }
    }
    func fileURL(for game: PocketGame) -> URL {
        folder.appendingPathComponent(game.storedFilename)
    }

    func toggleFavorite(_ game: PocketGame) {
        guard let i = games.firstIndex(where: { $0.id == game.id }) else { return }
        games[i].isFavorite.toggle()
    }
    func delete(_ game: PocketGame) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(game.storedFilename))
        games.removeAll { $0.id == game.id }
    }
    private func save() {
        guard let data = try? JSONEncoder().encode(games) else { return }
        try? data.write(to: metadata, options: .atomic)
    }
}
