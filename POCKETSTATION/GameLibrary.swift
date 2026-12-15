import SwiftUI
import ZIPFoundation
import UIKit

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
    @Published var importFeedback: String?
    let systems = ["Все системы", "Game Boy", "Game Boy Color", "Game Boy Advance", "NES", "SNES", "Sega Mega Drive", "Game Gear", "Sega Master System", "SG-1000", "PlayStation", "PlayStation 2", "PlayStation Vita", "PSP", "Nintendo DS", "Nintendo 64", "Atari 2600", "PC Engine", "Atari Lynx"]
    private let folder: URL
    private let metadata: URL
    private var missingArtworkIDs = Set<UUID>()

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let root = base.appendingPathComponent("POCKETSTATION", isDirectory: true)
        folder = root.appendingPathComponent("Games", isDirectory: true)
        metadata = root.appendingPathComponent("library.json")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: metadata), let decoded = try? JSONDecoder().decode([PocketGame].self, from: data) { games = decoded }
    }

    private func alreadyContains(system: String, filename: String) -> Bool {
        let normalized = URL(fileURLWithPath: filename).lastPathComponent
        return games.contains {
            $0.system == system && $0.filename.caseInsensitiveCompare(normalized) == .orderedSame
        }
    }

    private func detectedSystem(for url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        let byExtension: [String: String] = [
            "gb": "Game Boy",
            "gbc": "Game Boy Color",
            "gba": "Game Boy Advance",
            "nes": "NES",
            "smc": "SNES",
            "sfc": "SNES",
            "md": "Sega Mega Drive",
            "gen": "Sega Mega Drive",
            "gg": "Game Gear",
            "sms": "Sega Master System",
            "sg": "SG-1000",
            "cue": "PlayStation",
            // Disc formats shared by several consoles default to PS2, the current
            // primary disc-import target. PS1/PSP users can select their platform manually.
            "iso": "PlayStation 2",
            "chd": "PlayStation 2",
            "m3u": "PlayStation 2",
            "vpk": "PlayStation Vita",
            "pkg": "PlayStation Vita",
            "cso": "PSP",
            "nds": "Nintendo DS",
            "dsi": "Nintendo DS",
            "ids": "Nintendo DS",
            "n64": "Nintendo 64",
            "z64": "Nintendo 64",
            "v64": "Nintendo 64",
            "a26": "Atari 2600",
            "pce": "PC Engine",
            "lnx": "Atari Lynx"
        ]
        if let system = byExtension[ext] { return system }

        // A raw .bin extension is shared by many consoles. Identify Mega Drive
        // only when its ROM header contains the canonical SEGA signature.
        if ext == "bin" {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  data.count >= 0x104 else { return nil }
            let signature = String(data: data[0x100..<0x104], encoding: .ascii)
            return signature == "SEGA" ? "Sega Mega Drive" : nil
        }

        // ZIP files are auto-routed only if their contents point to exactly
        // one supported system. Mixed/ambiguous archives require manual choice.
        if ext == "zip" {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let archive = Archive(url: url, accessMode: .read) else { return nil }
            let extensionMap: [String: String] = [
                "gb": "Game Boy", "gbc": "Game Boy Color", "gba": "Game Boy Advance",
                "nes": "NES", "smc": "SNES", "sfc": "SNES",
                "md": "Sega Mega Drive", "gen": "Sega Mega Drive",
                "gg": "Game Gear", "sms": "Sega Master System", "sg": "SG-1000",
                "cue": "PlayStation", "iso": "PlayStation 2", "chd": "PlayStation 2", "m3u": "PlayStation 2",
                "vpk": "PlayStation Vita", "pkg": "PlayStation Vita", "cso": "PSP",
                "nds": "Nintendo DS", "dsi": "Nintendo DS", "ids": "Nintendo DS",
                "n64": "Nintendo 64", "z64": "Nintendo 64", "v64": "Nintendo 64",
                "a26": "Atari 2600", "pce": "PC Engine", "lnx": "Atari Lynx"
            ]
            let candidates = Set(archive.compactMap { entry -> String? in
                guard entry.type == .file else { return nil }
                return extensionMap[URL(fileURLWithPath: entry.path).pathExtension.lowercased()]
            })
            return candidates.count == 1 ? candidates.first : nil
        }
        return nil
    }

    func importFilesAutomatically(_ urls: [URL]) {
        var grouped: [String: [URL]] = [:]
        var unknown: [String] = []
        for url in urls {
            if let system = detectedSystem(for: url) {
                grouped[system, default: []].append(url)
            } else {
                unknown.append(url.lastPathComponent)
            }
        }
        let before = games.count
        for system in systems.dropFirst() {
            if let files = grouped[system], !files.isEmpty {
                importFiles(files, system: system)
            }
        }
        let added = games.count - before
        if added > 0 {
            importFeedback = "Автоопределение завершено. Добавлено игр: \(added)." +
                (unknown.isEmpty ? "" : " Не удалось однозначно определить: \(unknown.count). Для этих файлов выбери систему вручную.")
        } else {
            importFeedback = "Не удалось однозначно определить систему. Проверь формат ROM или выбери платформу вручную."
        }
    }

    func importFiles(_ urls: [URL], system: String) {
        let unsupportedArchives = urls.filter {
            ["7z", "rar", "tar", "gz"].contains($0.pathExtension.lowercased())
        }
        if !unsupportedArchives.isEmpty {
            let names = unsupportedArchives.prefix(2).map { $0.lastPathComponent }.joined(separator: ", ")
            importFeedback = "Это архив, а не ROM: \(names). POCKETSTATION пока не распаковывает 7Z/RAR. Сначала распакуй архив и выбери файл игры .ISO или .CHD (либо полный набор .CUE/.BIN)."
            return
        }

        let initialCount = games.count
        // ZIP archives are unpacked into a private per-import folder. Only files
        // supported by the selected emulator are extracted and indexed.
        let archives = urls.filter { $0.pathExtension.lowercased() == "zip" }
        let regularFiles = urls.filter { $0.pathExtension.lowercased() != "zip" }
        for archive in archives { _ = importArchive(archive, system: system) }
        if regularFiles.isEmpty {
            let added = games.count - initialCount
            importFeedback = added > 0 ? "Добавлено игр: \(added)" : "Не удалось найти поддерживаемые файлы в выбранных архивах."
            return
        }
        let filesToImport = regularFiles
        if system == "PlayStation 2" {
            let batchFolder = UUID().uuidString
            let destination = folder.appendingPathComponent(batchFolder, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                var copiedNames: [String] = []
                var normalizedNames = Set<String>()
                for source in filesToImport {
                    let access = source.startAccessingSecurityScopedResource()
                    defer { if access { source.stopAccessingSecurityScopedResource() } }
                    let safeName = source.lastPathComponent
                    guard !safeName.isEmpty, safeName == URL(fileURLWithPath: safeName).lastPathComponent else {
                        throw NSError(domain: "POCKETSTATION.PS2", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: "Некорректное имя файла образа PS2."])
                    }
                    let normalized = safeName.lowercased()
                    guard normalizedNames.insert(normalized).inserted else {
                        throw NSError(domain: "POCKETSTATION.PS2", code: 3,
                                      userInfo: [NSLocalizedDescriptionKey: "В выбранном наборе PS2 есть файлы с одинаковыми именами. Переименуй их перед импортом."])
                    }
                    let target = destination.appendingPathComponent(safeName)
                    try FileManager.default.copyItem(at: source, to: target)
                    copiedNames.append(safeName)
                }

                // A CUE is only useful when every referenced BIN/data track is
                // present beside it. Reject incomplete sets instead of indexing
                // a disc that will fail later during boot.
                let cueFiles = copiedNames.filter { URL(fileURLWithPath: $0).pathExtension.lowercased() == "cue" }
                let validCueFiles = cueFiles.filter { name in
                    let cueURL = destination.appendingPathComponent(name)
                    guard let cueText = try? String(contentsOf: cueURL, encoding: .utf8) else { return false }
                    let referenced = cueText.components(separatedBy: .newlines).compactMap { line -> String? in
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard trimmed.uppercased().hasPrefix("FILE ") else { return nil }
                        let remainder = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                        if remainder.hasPrefix("\""), let closing = remainder.dropFirst().firstIndex(of: "\"") {
                            return String(remainder[remainder.index(after: remainder.startIndex)..<closing])
                        }
                        return remainder.split(whereSeparator: { $0.isWhitespace }).first.map(String.init)
                    }
                    return !referenced.isEmpty && referenced.allSatisfy { reference in
                        copiedNames.contains(where: { $0.caseInsensitiveCompare(URL(fileURLWithPath: reference).lastPathComponent) == .orderedSame })
                    }
                }
                let standaloneImages = copiedNames.filter {
                    ["iso", "chd"].contains(URL(fileURLWithPath: $0).pathExtension.lowercased())
                }
                let playlists = copiedNames.filter { URL(fileURLWithPath: $0).pathExtension.lowercased() == "m3u" }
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
                    guard !referenced.isEmpty, referenced.allSatisfy({ reference in
                        copiedNames.contains(where: { $0.caseInsensitiveCompare(reference) == .orderedSame })
                    }) else { return false }
                    do {
                        try normalizedLines.joined(separator: "\n").write(to: playlistURL, atomically: true, encoding: .utf8)
                        return true
                    } catch { return false }
                }

                let entries = !validPlaylists.isEmpty ? validPlaylists : (validCueFiles.isEmpty ? standaloneImages : validCueFiles)
                guard !entries.isEmpty else {
                    throw NSError(domain: "POCKETSTATION.PS2", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: "Не найден образ PS2 в формате ISO, CHD или CUE/BIN."])
                }
                let imported = entries.map { name in
                    PocketGame(title: URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent,
                               system: system, filename: name, storedFilename: batchFolder + "/" + name)
                }
                games.insert(contentsOf: imported.reversed(), at: 0)
                let added = games.count - initialCount
                importFeedback = added > 0
                    ? "Добавлено игр PlayStation 2: \(added). Образы и связанные дорожки сохранены вместе."
                    : "Не удалось импортировать выбранные образы PS2."
            } catch {
                try? FileManager.default.removeItem(at: destination)
                print("PS2 import error: \(error)")
                importFeedback = "Ошибка импорта PlayStation 2: \(error.localizedDescription)"
            }
            return
        }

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
                let added = games.count - initialCount
                importFeedback = added > 0 ? "Добавлено игр PlayStation: \(added)" : "Не удалось найти подходящие файлы PlayStation."
            } catch {
                try? FileManager.default.removeItem(at: destination)
                print("PS1 import error: \(error)")
                importFeedback = "Ошибка импорта PlayStation: \(error.localizedDescription)"
            }
            return
        }
        var duplicates = 0
        for source in filesToImport {
            if alreadyContains(system: system, filename: source.lastPathComponent) {
                duplicates += 1
                continue
            }
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            let stored = UUID().uuidString + "_" + source.lastPathComponent
            do {
                try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(stored))
                games.insert(PocketGame(title: source.deletingPathExtension().lastPathComponent, system: system, filename: source.lastPathComponent, storedFilename: stored), at: 0)
            } catch { print("Import error: \(error)") }
        }
        let added = games.count - initialCount
        importFeedback = added > 0 ? "Добавлено игр: \(added)" : "Не удалось импортировать выбранные файлы."
    }
    private func importArchive(_ source: URL, system: String) -> Bool {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }

        let batchFolder = UUID().uuidString
        let destination = folder.appendingPathComponent(batchFolder, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            guard let archive = Archive(url: source, accessMode: .read) else {
                try? FileManager.default.removeItem(at: destination)
                print("ZIP import: archive could not be opened")
                return false
            }

            let supported = Set(EmulatorCoreCatalog.info(for: system)?.extensions ?? [])
            var extracted: [String] = []
            var totalExpandedBytes: UInt64 = 0
            var processedEntries = 0
            let maximumEntries = 1_000
            let maximumFileBytes: UInt64 = 256 * 1_024 * 1_024
            let maximumArchiveBytes: UInt64 = 512 * 1_024 * 1_024
            for entry in archive {
                guard entry.type == .file else { continue }
                processedEntries += 1
                guard processedEntries <= maximumEntries else {
                    throw NSError(domain: "POCKETSTATION.ZIP", code: 1, userInfo: [NSLocalizedDescriptionKey: "В архиве слишком много файлов"])
                }
                let expandedSize = entry.uncompressedSize
                guard expandedSize <= maximumFileBytes,
                      totalExpandedBytes <= maximumArchiveBytes - expandedSize else {
                    throw NSError(domain: "POCKETSTATION.ZIP", code: 2, userInfo: [NSLocalizedDescriptionKey: "Архив превышает допустимый размер распаковки"])
                }
                totalExpandedBytes += expandedSize
                let relativePath = entry.path
                let components = relativePath.split(separator: "/")
                guard !relativePath.hasPrefix("/"),
                      !components.contains(".."),
                      !components.isEmpty else { continue }
                let ext = URL(fileURLWithPath: relativePath).pathExtension.lowercased()
                guard supported.contains(ext) else { continue }

                let target = destination.appendingPathComponent(relativePath).standardizedFileURL
                let rootPath = destination.standardizedFileURL.path + "/"
                guard target.path.hasPrefix(rootPath) else { continue }
                try FileManager.default.createDirectory(
                    at: target.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                _ = try archive.extract(entry, to: target)
                extracted.append(relativePath)
            }

            let playlists = extracted.filter { URL(fileURLWithPath: $0).pathExtension.lowercased() == "m3u" }
            let cues = extracted.filter { URL(fileURLWithPath: $0).pathExtension.lowercased() == "cue" }
            let discs = extracted.filter {
                ["chd", "iso", "pbp"].contains(URL(fileURLWithPath: $0).pathExtension.lowercased())
            }
            let entries = !playlists.isEmpty ? playlists :
                (!cues.isEmpty ? cues :
                    (!discs.isEmpty ? discs : extracted))
            guard !entries.isEmpty else {
                try? FileManager.default.removeItem(at: destination)
                print("ZIP import: no supported files for \(system)")
                return false
            }

            let newEntries = entries.filter { !alreadyContains(system: system, filename: URL(fileURLWithPath: $0).lastPathComponent) }
            let imported = newEntries.map { relativePath in
                PocketGame(
                    title: URL(fileURLWithPath: relativePath).deletingPathExtension().lastPathComponent,
                    system: system,
                    filename: URL(fileURLWithPath: relativePath).lastPathComponent,
                    storedFilename: batchFolder + "/" + relativePath
                )
            }
            guard !imported.isEmpty else {
                try? FileManager.default.removeItem(at: destination)
                return false
            }
            games.insert(contentsOf: imported.reversed(), at: 0)
            return true
        } catch {
            try? FileManager.default.removeItem(at: destination)
            print("ZIP import error: \(error)")
            return false
        }
    }

    func fileURL(for game: PocketGame) -> URL {
        folder.appendingPathComponent(game.storedFilename)
    }

    func artworkURL(for game: PocketGame) -> URL? {
        if missingArtworkIDs.contains(game.id) { return nil }
        let artworkFolder = folder.appendingPathComponent("Artwork", isDirectory: true)
        let cached = artworkFolder.appendingPathComponent(game.id.uuidString + ".png")
        if FileManager.default.fileExists(atPath: cached.path) { return cached }
        let source = fileURL(for: game)
        guard let data = try? Data(contentsOf: source, options: .mappedIfSafe) else { return nil }
        let signature = Data([137, 80, 78, 71, 13, 10, 26, 10])
        guard let startRange = data.range(of: signature) else { missingArtworkIDs.insert(game.id); return nil }
        let start = startRange.lowerBound
        var offset = start + 8
        var foundEnd = false
        while offset + 12 <= data.count {
            let length = (UInt32(data[offset]) << 24) |
                         (UInt32(data[offset + 1]) << 16) |
                         (UInt32(data[offset + 2]) << 8) |
                         UInt32(data[offset + 3])
            guard length <= 32 * 1_024 * 1_024,
                  UInt64(offset) + 12 + UInt64(length) <= UInt64(data.count) else { missingArtworkIDs.insert(game.id); return nil }
            let typeData = data[(offset + 4)..<(offset + 8)]
            let type = String(data: typeData, encoding: .ascii) ?? ""
            offset += 12 + Int(length)
            if type == "IEND" { foundEnd = true; break }
        }
        guard foundEnd else { missingArtworkIDs.insert(game.id); return nil }
        let png = data[start..<offset]
        do {
            try FileManager.default.createDirectory(at: artworkFolder, withIntermediateDirectories: true)
            try Data(png).write(to: cached, options: .atomic)
            return cached
        } catch {
            print("Artwork extraction failed: \(error)")
            return nil
        }
    }

    func downloadArtworkURL(for game: PocketGame) async -> URL? {
        let artworkFolder = folder.appendingPathComponent("Artwork", isDirectory: true)
        let cached = artworkFolder.appendingPathComponent(game.id.uuidString + ".remote.png")
        if FileManager.default.fileExists(atPath: cached.path) { return cached }

        let repositories: [String: String] = [
            "Game Boy": "Nintendo - Game Boy",
            "Game Boy Color": "Nintendo - Game Boy Color",
            "Game Boy Advance": "Nintendo - Game Boy Advance",
            "NES": "Nintendo - Nintendo Entertainment System",
            "SNES": "Nintendo - Super Nintendo Entertainment System",
            "Sega Mega Drive": "Sega - Mega Drive - Genesis",
            "Game Gear": "Sega - Game Gear",
            "Sega Master System": "Sega - Master System - Mark III",
            "SG-1000": "Sega - SG-1000",
            "PlayStation": "Sony - PlayStation",
            "PlayStation 2": "Sony - PlayStation 2",
            "PlayStation Vita": "Sony - PlayStation Portable Vita",
            "PSP": "Sony - PlayStation Portable",
            "Nintendo DS": "Nintendo - Nintendo DS",
            "Nintendo 64": "Nintendo - Nintendo 64",
            "Atari 2600": "Atari - 2600",
            "PC Engine": "NEC - PC Engine - TurboGrafx 16",
            "Atari Lynx": "Atari - Lynx"
        ]
        guard let repository = repositories[game.system] else { return nil }

        let rawTitle = game.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = rawTitle.replacingOccurrences(
            of: #"^\d{3,6}\s*[-_.]\s*"#,
            with: "",
            options: .regularExpression
        )
        let normalized = cleanTitle
            .replacingOccurrences(of: "&", with: "_")
            .replacingOccurrences(of: "*", with: "_")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "<", with: "_")
            .replacingOccurrences(of: ">", with: "_")
            .replacingOccurrences(of: "?", with: "_")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)

        var candidates = [normalized]
        let withoutRegion = normalized.replacingOccurrences(
            of: #"\s*\([^)]*(?:USA|US|Europe|Japan|World)[^)]*\)\s*$"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        ).trimmingCharacters(in: .whitespaces)
        if withoutRegion != normalized { candidates.append(withoutRegion) }
        for region in ["USA", "Europe", "Japan", "World"] {
            candidates.append("\(withoutRegion) (\(region))")
        }
        var seen = Set<String>()
        candidates = candidates.filter { !$0.isEmpty && seen.insert($0).inserted }

        for candidate in candidates {
            guard let encoded = candidate.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let url = URL(string: "https://raw.githubusercontent.com/libretro-thumbnails/libretro-thumbnails/master/\(repository)/Named_Boxarts/\(encoded).png") else { continue }
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let http = response as? HTTPURLResponse,
                      http.statusCode == 200,
                      data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
                      !Task.isCancelled else { continue }
                try FileManager.default.createDirectory(at: artworkFolder, withIntermediateDirectories: true)
                try data.write(to: cached, options: .atomic)
                return cached
            } catch {
                continue
            }
        }
        return nil
    }



    func removeMissingGames() -> Int {
        let missingIDs = Set(games.filter { !FileManager.default.fileExists(atPath: fileURL(for: $0).path) }.map(\.id))
        guard !missingIDs.isEmpty else { return 0 }
        games.removeAll { missingIDs.contains($0.id) }
        return missingIDs.count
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
