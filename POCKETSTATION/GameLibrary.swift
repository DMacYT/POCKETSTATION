import SwiftUI
import ZIPFoundation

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
        // ZIP archives are unpacked into a private per-import folder. Only files
        // supported by the selected emulator are extracted and indexed.
        let archives = urls.filter { $0.pathExtension.lowercased() == "zip" }
        let regularFiles = urls.filter { $0.pathExtension.lowercased() != "zip" }
        for archive in archives { _ = importArchive(archive, system: system) }
        if regularFiles.isEmpty { return }
        let filesToImport = regularFiles
        if system == "PlayStation" {
            let batchFolder = UUID().uuidString
            let destination = folder.appendingPathComponent(batchFolder, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                var copiedNames: [String] = []
                for source in filesToImport {
                    let access = source.startAccessingSecurityScopedResource()
                    defer { if access { source.stopAccessingSecurityScopedResource() } }
                    let target = destination.appendingPathComponent(source.lastPathComponent)
                    if !FileManager.default.fileExists(atPath: target.path) {
                        try FileManager.default.copyItem(at: source, to: target)
                    }
                    copiedNames.append(source.lastPathComponent)
                }
                // A CUE is the disc entry; its BIN tracks remain beside it as supporting files.
                let cueFiles = copiedNames.filter { URL(fileURLWithPath: $0).pathExtension.lowercased() == "cue" }
                let standaloneImages = copiedNames.filter { ["chd", "iso", "pbp"].contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }
                let playlists = copiedNames.filter { URL(fileURLWithPath: $0).pathExtension.lowercased() == "m3u" }
                // Imported files are stored together. Normalize M3U entries to local
                // filenames and reject playlists whose referenced discs were omitted.
                let validPlaylists = playlists.filter { name in
                    let playlistURL = destination.appendingPathComponent(name)
                    guard let sourceText = try? String(contentsOf: playlistURL, encoding: .utf8) else { return false }
                    var referenced: [String] = []
                    let normalizedLines = sourceText.components(separatedBy: .newlines).map { line -> String in
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return line }
                        let localName = URL(fileURLWithPath: trimmed).lastPathComponent
                        referenced.append(localName)
                        return localName
                    }
                    guard !referenced.isEmpty, referenced.allSatisfy({ copiedNames.contains($0) }) else { return false }
                    do {
                        try normalizedLines.joined(separator: "\n").write(to: playlistURL, atomically: true, encoding: .utf8)
                        return true
                    } catch { return false }
                }
                let primaryFiles = cueFiles.isEmpty ? standaloneImages : cueFiles
                // A valid playlist represents the complete multi-disc game; do not add its discs separately.
                let entries = !validPlaylists.isEmpty ? validPlaylists : (primaryFiles.isEmpty ? copiedNames.filter { URL(fileURLWithPath: $0).pathExtension.lowercased() == "bin" }.prefix(1).map { $0 } : primaryFiles)
                let imported = entries.map { name in
                    PocketGame(title: URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent, system: system, filename: name, storedFilename: batchFolder + "/" + name)
                }
                games.insert(contentsOf: imported.reversed(), at: 0)
            } catch {
                try? FileManager.default.removeItem(at: destination)
                print("PS1 import error: \\(error)")
            }
            return
        }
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
        let file = folder.appendingPathComponent(game.storedFilename)
        try? FileManager.default.removeItem(at: file)
        let parent = file.deletingLastPathComponent()
        if parent != folder, let contents = try? FileManager.default.contentsOfDirectory(atPath: parent.path), contents.isEmpty { try? FileManager.default.removeItem(at: parent) }
        games.removeAll { $0.id == game.id }
    }
    private func save() {
        guard let data = try? JSONEncoder().encode(games) else { return }
        try? data.write(to: metadata, options: .atomic)
    }
}
