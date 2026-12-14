import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct ContentView: View {
    @EnvironmentObject var library: GameLibrary
    @State private var filter = "Все системы"
    @State private var search = ""
    @State private var importing = false
    @State private var choosingSystem = false
    @State private var importSystem = "Автоопределение"
    @State private var tab = 0
    @State private var selected: PocketGame?
    @State private var favoritesOnly = false
    @AppStorage("ps_autoImport") private var autoImport = false
    @AppStorage("ps_grid") private var gridLayout = false
    @AppStorage("ps_confirmDelete") private var confirmDelete = true
    @State private var pendingDelete: PocketGame?
    @State private var showTutorial = false
    @State private var tutorialPage = 0
    @State private var logoPulse = false
    @AppStorage("ps_theme") private var theme = "OLED"
    @AppStorage("ps_language") private var language = "Русский"
    @AppStorage("ps_accent") private var accentName = "Красный"
    private let appVersion = "1.4.0"
    private var accent: Color { Color(red: 0.94, green: 0.12, blue: 0.16) }
    private var appBackground: Color {
        switch theme {
        case "Тёмная": return Color(red: 0.075, green: 0.082, blue: 0.10)
        case "Системная": return Color(uiColor: .systemBackground)
        default: return Color(red: 0.025, green: 0.027, blue: 0.032)
        }
    }
    private var visible: [PocketGame] {
        library.games.filter {
            (filter == "Все системы" || $0.system == filter) &&
            (!favoritesOnly || $0.isFavorite) &&
            (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        ZStack {
            appBackground.ignoresSafeArea()
            VStack(spacing: 0) {
                header.scaleEffect(logoPulse ? 1.015 : 1.0)
                Group {
                    if tab == 0 { libraryView.transition(.opacity.combined(with: .move(edge: .trailing))) }
                    else { settingsView.transition(.opacity.combined(with: .move(edge: .leading))) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack {
                    tabButton("square.grid.2x2.fill", "Библиотека", 0)
                    Spacer()
                    tabButton("gearshape.fill", "Настройки", 1)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 55).padding(.vertical, 11)
                .background(appBackground.opacity(0.98))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if showTutorial { tutorialOverlay.transition(.opacity.combined(with: .scale(scale: 0.94))) }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: tab)
        .animation(.spring(response: 0.42, dampingFraction: 0.84), value: showTutorial)
        .onAppear {
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) { logoPulse = true }
        }
        .preferredColorScheme(theme == "Системная" ? nil : .dark)
        .environment(\.locale, Locale(identifier: language == "English" ? "en" : "ru"))
        .background(appBackground.ignoresSafeArea())
        .fullScreenCover(item: $selected) {
            EmulatorLaunchView(game: $0).environmentObject(library)
        }
        .confirmationDialog("Выбери платформу", isPresented: $choosingSystem, titleVisibility: .visible) {
            Button("Автоопределение платформы") { importSystem = "Автоопределение"; importing = true }
            ForEach(library.systems.dropFirst(), id: \.self) { s in Button(s) { importSystem = s; importing = true } }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                if importSystem == "Автоопределение" { library.importFilesAutomatically(urls) }
                else { library.importFiles(urls, system: importSystem) }
            }
        }
        .alert("Импорт игр", isPresented: Binding(
            get: { library.importFeedback != nil },
            set: { if !$0 { library.importFeedback = nil } }
        )) {
            Button("OK", role: .cancel) { library.importFeedback = nil }
        } message: {
            Text(library.importFeedback ?? "")
        }
        .confirmationDialog("Удалить игру?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                if let game = pendingDelete { library.delete(game) }
                pendingDelete = nil
            }
            Button("Отмена", role: .cancel) { pendingDelete = nil }
        } message: { Text("Файл игры будет удалён из библиотеки и с устройства.") }
    }

    private var tutorialOverlay: some View {
        let pages: [(String, String, String)] = [
            ("Твоя библиотека", "Добавляй ROM-файлы через кнопку +. Для ZIP выбери платформу вручную.", "square.grid.2x2.fill"),
            ("Наведи порядок", "Ищи игры, фильтруй по системам, отмечай любимые звёздочкой и переключай список/сетку.", "line.3.horizontal.decrease"),
            ("Запускай и играй", "Открой игру, настрой экранные кнопки, подключи совместимый геймпад и используй слоты сохранений.", "gamecontroller.fill"),
            ("Твои настройки", "В настройках есть параметры управления, автосохранения, звука и проверка библиотеки.", "gearshape.fill")
        ]
        return ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(spacing: 18) {
                HStack {
                    Text("БЫСТРЫЙ СТАРТ").font(.system(size: 10, weight: .black)).tracking(2).foregroundStyle(.white)
                    Spacer()
                    Button("Пропустить") { finishTutorial() }.font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                }
                Image(systemName: pages[tutorialPage].2).font(.system(size: 46, weight: .light)).foregroundStyle(.white)
                    .frame(height: 76)
                Text(pages[tutorialPage].0).font(.system(size: 23, weight: .heavy, design: .rounded))
                Text(pages[tutorialPage].1).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(minHeight: 54)
                HStack(spacing: 6) {
                    ForEach(0..<pages.count, id: \.self) { index in Capsule().fill(index == tutorialPage ? accent : .white.opacity(0.18)).frame(width: index == tutorialPage ? 22 : 6, height: 6) }
                }
                Button {
                    if tutorialPage < pages.count - 1 { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { tutorialPage += 1 } }
                    else { finishTutorial() }
                } label: {
                    Text(tutorialPage == pages.count - 1 ? "Начать пользоваться" : "Далее")
                        .font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(accent, in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain)
            }
            .padding(24).frame(maxWidth: 340).background(Color(red: 0.09, green: 0.09, blue: 0.11), in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.1), lineWidth: 1)).padding(24)
        }.zIndex(11)
    }

    private func finishTutorial() {
        UserDefaults.standard.set(true, forKey: "ps_tutorialCompleted")
        withAnimation { showTutorial = false }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("POCKET").font(.system(size: 11, weight: .black)).tracking(4).foregroundStyle(.white)
                Text("STATION").font(.system(size: 34, weight: .heavy, design: .rounded)).tracking(1)
            }
            Spacer()
            Button { if autoImport { importSystem = "Автоопределение"; importing = true } else { choosingSystem = true } } label: { Image(systemName: "plus").font(.title3.bold()).foregroundStyle(.white).frame(width: 45, height: 45).background(accent, in: RoundedRectangle(cornerRadius: 14)) }
        }.padding(.horizontal, 22).padding(.top, 13).padding(.bottom, 17)
    }

    private var libraryView: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("ТВОЯ КОЛЛЕКЦИЯ").font(.system(size: 10, weight: .bold)).tracking(2).foregroundStyle(.secondary)
                    Text(language == "English" ? "\(library.games.count) games" : "\(library.games.count) игр").font(.system(size: 24, weight: .bold))
                }
                Spacer()
                Menu { ForEach(library.systems, id: \.self) { s in Button(s) { filter = s } } } label: {
                    Label(filter == "Все системы" ? "Платформы" : filter, systemImage: "chevron.down").font(.system(size: 11, weight: .semibold)).padding(11).background(.white.opacity(0.07), in: Capsule())
                }
                Button { favoritesOnly.toggle() } label: {
                    Image(systemName: favoritesOnly ? "star.fill" : "star").foregroundStyle(favoritesOnly ? .yellow : .secondary)
                        .frame(width: 38, height: 38).background(.white.opacity(0.07), in: Circle())
                }
                Button { if let randomGame = visible.randomElement() { selected = randomGame } } label: {
                    Image(systemName: "shuffle").foregroundColor(visible.isEmpty ? Color.secondary : Color.white.opacity(0.8))
                        .frame(width: 38, height: 38).background(.white.opacity(0.07), in: Circle())
                }.disabled(visible.isEmpty).accessibilityLabel("Случайная игра")
                Button { gridLayout.toggle() } label: {
                    Image(systemName: gridLayout ? "list.bullet" : "square.grid.2x2").foregroundStyle(.white.opacity(0.8))
                        .frame(width: 38, height: 38).background(.white.opacity(0.07), in: Circle())
                }
            }.padding(.horizontal, 22)
            HStack { Image(systemName: "magnifyingglass").foregroundStyle(.secondary); TextField("Найти игру...", text: $search).textInputAutocapitalization(.never) }
                .padding(13).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 13)).padding(.horizontal, 22)
            if visible.isEmpty {
                Spacer()
                VStack(spacing: 13) {
                    Image(systemName: "gamecontroller").font(.system(size: 50, weight: .light)).foregroundStyle(.white)
                    Text("Библиотека пуста").font(.system(size: 20, weight: .bold))
                    Text("Добавь свои игровые файлы через кнопку +").font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Добавить игру") { choosingSystem = true }.font(.system(size: 14, weight: .bold)).padding(.horizontal, 20).padding(.vertical, 12).background(accent, in: Capsule())
                }.frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    if gridLayout {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                            ForEach(visible) { game in
                                Button { selected = game } label: { GameGridCard(game: game, accent: accent) }.buttonStyle(.plain)
                                    .contextMenu {
                                        Button(game.isFavorite ? "Убрать из избранного" : "В избранное", systemImage: "star") { library.toggleFavorite(game) }
                                        Button("Удалить", systemImage: "trash", role: .destructive) { if confirmDelete { pendingDelete = game } else { library.delete(game) } }
                                    }
                            }
                        }
                    } else {
                        LazyVStack(spacing: 9) {
                            ForEach(visible) { game in
                                Button { selected = game } label: { GameRow(game: game, accent: accent) }.buttonStyle(.plain)
                                    .contextMenu {
                                        Button(game.isFavorite ? "Убрать из избранного" : "В избранное", systemImage: "star") { library.toggleFavorite(game) }
                                        Button("Удалить", systemImage: "trash", role: .destructive) { if confirmDelete { pendingDelete = game } else { library.delete(game) } }
                                    }
                            }
                        }
                    }
                }.padding(.horizontal, 22).padding(.bottom, 20)
            }
        }.padding(.top, 2).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var settingsView: some View {
        SettingsPanel(accent: accent, showTutorial: $showTutorial, tutorialPage: $tutorialPage)
    }
    private func setting(_ title: String, _ detail: String, _ icon: String) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon).foregroundStyle(.white).frame(width: 42, height: 42).background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) { Text(LocalizedStringKey(title)).font(.system(size: 14, weight: .semibold)); Text(LocalizedStringKey(detail)).font(.system(size: 11)).foregroundStyle(.secondary) }
            Spacer()
        }.padding(13).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 15))
    }
    private func tabButton(_ icon: String, _ title: String, _ index: Int) -> some View {
        Button { tab = index } label: { VStack(spacing: 5) { Image(systemName: icon).font(.system(size: 18)); Text(LocalizedStringKey(title)).font(.system(size: 10, weight: .semibold)) }.foregroundStyle(tab == index ? .white : .secondary) }
    }
}

struct GameArtwork: View {
    @EnvironmentObject private var library: GameLibrary
    let game: PocketGame
    @State private var seed: UInt64 = 0
    @State private var embeddedArtwork: UIImage?

    private var hue: Double { Double(seed % 360) / 360.0 }
    private var systemSymbol: String {
        switch game.system {
        case "Game Boy", "Game Boy Color", "Game Boy Advance", "Game Gear": return "gameboy"
        case "NES", "SNES", "Sega Master System", "SG-1000": return "tv"
        case "Sega Mega Drive": return "cpu"
        case "PlayStation": return "playstation.logo"
        case "PSP": return "display"
        case "Nintendo DS": return "rectangle.split.2x1"
        default: return "opticaldisc"
        }
    }
    private var initials: String {
        let words = game.title.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" })
        let value = words.prefix(2).compactMap { $0.first }.map(String.init).joined()
        return value.isEmpty ? String(game.title.prefix(2)).uppercased() : value.uppercased()
    }
    var body: some View {
        ZStack {
            if let embeddedArtwork {
                Image(uiImage: embeddedArtwork).resizable().scaledToFill()
            } else {
            LinearGradient(colors: [
                Color(hue: hue, saturation: 0.62, brightness: 0.48),
                Color(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.78, brightness: 0.18)
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(.white.opacity(0.08)).frame(width: 110, height: 110).offset(x: 42, y: -35)
            VStack(spacing: 5) {
                Image(systemName: systemSymbol).font(.system(size: 22, weight: .light)).foregroundStyle(.white.opacity(0.72))
                Text(initials).font(.system(size: 25, weight: .black, design: .rounded)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                Text(URL(fileURLWithPath: game.filename).pathExtension.uppercased())
                    .font(.system(size: 8, weight: .heavy)).tracking(1.5).foregroundStyle(.white.opacity(0.68))
            }.padding(6)
            }
        }
        .clipped()
        .onAppear {
            if let artworkURL = library.artworkURL(for: game) {
                embeddedArtwork = UIImage(contentsOfFile: artworkURL.path)
            }
            let url = library.fileURL(for: game)
            if let handle = try? FileHandle(forReadingFrom: url) {
                let bytes = (try? handle.read(upToCount: 4096)) ?? nil
                try? handle.close()
                seed = (bytes ?? Data()).reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1)) &* 1099511628211 }
            } else {
                seed = UInt64(abs(game.filename.hashValue))
            }
        }
        .accessibilityLabel(game.title)
    }
}

struct GameGridCard: View {
    let game: PocketGame
    let accent: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 14).fill(accent.opacity(0.13))
                GameArtwork(game: game).frame(maxWidth: .infinity, maxHeight: .infinity).clipShape(RoundedRectangle(cornerRadius: 14))
                if game.isFavorite { Image(systemName: "star.fill").font(.system(size: 11)).foregroundStyle(.yellow).padding(9) }
            }.frame(height: 132)
            Text(game.title).font(.system(size: 12, weight: .bold)).lineLimit(2).multilineTextAlignment(.leading)
            Text(game.system.uppercased()).font(.system(size: 8, weight: .bold)).tracking(0.8).foregroundStyle(.secondary)
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))
    }
}

struct GameRow: View {
    let game: PocketGame
    let accent: Color
    var body: some View {
        HStack(spacing: 12) {
            GameArtwork(game: game).frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 4) {
                Text(game.title).font(.system(size: 14, weight: .bold)).lineLimit(1)
                Text(game.system.uppercased()).font(.system(size: 9, weight: .bold)).tracking(1).foregroundStyle(.secondary)
                Text(game.filename).font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(1)
            }
            Spacer()
            if game.isFavorite { Image(systemName: "star.fill").foregroundStyle(.yellow).font(.system(size: 11)) }
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.tertiary)
        }.padding(14).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))
    }
}

struct GameDetail: View {
    @EnvironmentObject var library: GameLibrary
    @Environment(\.dismiss) var dismiss
    let game: PocketGame
    @State private var alert = false
    @AppStorage("ps_accent") private var accentName = "Красный"
    private var accent: Color { Color(red: 0.94, green: 0.12, blue: 0.16) }
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 17) {
                HStack { Button("Закрыть") { dismiss() }.foregroundStyle(.white); Spacer(); Button { library.toggleFavorite(game) } label: { Image(systemName: game.isFavorite ? "star.fill" : "star").foregroundStyle(.yellow) } }
                Spacer()
                GameArtwork(game: game).frame(width: 160, height: 160).clipShape(RoundedRectangle(cornerRadius: 26))
                Text(game.title).font(.system(size: 24, weight: .bold)).multilineTextAlignment(.center)
                Text(game.system.uppercased()).font(.system(size: 11, weight: .bold)).tracking(2).foregroundStyle(.secondary)
                Text(game.filename).font(.system(size: 11)).foregroundStyle(.secondary)
                Button { alert = true } label: { Label("Запустить игру", systemImage: "play.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(.white).frame(maxWidth: .infinity).padding(16).background(accent, in: RoundedRectangle(cornerRadius: 14)) }
                    .tint(.white).buttonStyle(.plain)
                    .alert("Эмуляторные ядра не подключены", isPresented: $alert) { Button("Понятно", role: .cancel) { } } message: { Text("Файл импортирован и хранится на устройстве. Для запуска нужно интегрировать ядро этой платформы.") }
                Spacer()
            }.padding(24)
        }
    }
}


struct SettingsPanel: View {
 @EnvironmentObject private var library: GameLibrary
 @State private var libraryMaintenanceMessage = ""
 let accent: Color
 @Binding var showTutorial: Bool
 @Binding var tutorialPage: Int
 @State private var importingPS2BIOS = false
 @State private var ps2BIOSMessage = "BIOS PS2 не добавлен"
 @AppStorage("ps_theme") private var theme = "OLED"
 @AppStorage("ps_accent") private var accentName = "Красный"
 @AppStorage("ps_language") private var language = "Русский"
 @AppStorage("ps_haptics") private var haptics = true
 @AppStorage("ps_sounds") private var uiSounds = true
 @AppStorage("ps_autoImport") private var autoImport = false
 @AppStorage("ps_confirmDelete") private var confirmDelete = true
 @AppStorage("ps_coverArt") private var coverArt = true
 @AppStorage("ps_grid") private var grid = false
 @AppStorage("ps_fps") private var showFPS = true
 @AppStorage("ps_vsync") private var vsync = true
 @AppStorage("ps_widescreen") private var widescreen = false
 @AppStorage("ps_shader") private var shader = "Без фильтра"
 @AppStorage("ps_resolution") private var resolution = "Авто"
 @AppStorage("ps_frameskip") private var frameskip = "Авто"
 @AppStorage("ps_audio") private var audio = "Высокое"
 @AppStorage("ps_latency") private var lowLatency = true
 @AppStorage("ps_rewind") private var rewind = false
 @AppStorage("ps_autoSave") private var autoSave = true
 @AppStorage("ps_saveInterval") private var saveInterval = 5.0
 @AppStorage("ps_cloud") private var cloudSync = false
 @AppStorage("ps_virtualPad") private var virtualPad = true
 @AppStorage("ps_vibration") private var vibration = true
 @AppStorage("ps_opacity") private var padOpacity = 0.75
 @AppStorage("ps_buttonScale") private var buttonScale = 1.0
 @AppStorage("ps_fastBoot") private var fastBoot = true
 @AppStorage("ps_backgroundAudio") private var backgroundAudio = false
 @AppStorage("ps_debug") private var debugInfo = false
 @AppStorage("ps_biosCheck") private var biosCheck = true

 var body: some View {
  ScrollView {
   VStack(alignment: .leading, spacing: 18) {
    VStack(alignment: .leading, spacing: 5) {
     Text("ЦЕНТР УПРАВЛЕНИЯ").font(.system(size: 10, weight: .bold)).tracking(2).foregroundStyle(.secondary)
     Text("Настройки").font(.system(size: 28, weight: .bold))
     Text("Настрой POCKETSTATION под себя").font(.system(size: 12)).foregroundStyle(.secondary)
    }
    section("Внешний вид", icon: "paintpalette") {
     pickerRow("Тема оформления", selection: $theme, options: ["OLED", "Тёмная", "Системная"])
     pickerRow("Цвет акцента", selection: $accentName, options: ["Красный"])
     pickerRow("Язык приложения", selection: $language, options: ["Русский", "English"])
     toggleRow("Обложки игр", "Показывать artwork в библиотеке", $coverArt)
     toggleRow("Сетка библиотеки", "Компактные карточки вместо списка", $grid)
     toggleRow("Звуки интерфейса", "Звуки нажатий и переходов", $uiSounds)
     toggleRow("Тактильный отклик", "Виброотклик интерфейса", $haptics)
    }
    section("Графика", icon: "display") {
     pickerRow("Разрешение рендера", selection: $resolution, options: ["Авто", "1x", "2x", "3x", "4x"])
     pickerRow("Фильтр изображения", selection: $shader, options: ["Без фильтра", "Билинейный", "CRT", "Scanlines", "LCD"])
     toggleRow("Широкий экран", "Widescreen-хак, если доступен", $widescreen)
     toggleRow("Вертикальная синхронизация", "Уменьшает разрывы изображения", $vsync)
     toggleRow("Счётчик FPS", "Показывать частоту кадров в игре", $showFPS)
    }
    section("Производительность", icon: "speedometer") {
     pickerRow("Пропуск кадров", selection: $frameskip, options: ["Выкл.", "Авто", "1", "2", "3"])
     toggleRow("Быстрый запуск", "Пропуск заставок, если поддерживается", $fastBoot)
     toggleRow("Низкая задержка звука", "Приоритет минимального аудиолатенси", $lowLatency)
     toggleRow("Фоновый звук", "Звук при сворачивании приложения", $backgroundAudio)
     toggleRow("Отладочная информация", "Дополнительные показатели", $debugInfo)
    }
    section("Звук", icon: "speaker.wave.2") {
     pickerRow("Качество звука", selection: $audio, options: ["Экономное", "Стандартное", "Высокое"])
    }
    section("Управление", icon: "gamecontroller") {
     toggleRow("Экранный геймпад", "Показывать виртуальные кнопки", $virtualPad)
     toggleRow("Вибрация в игре", "Если поддерживается устройством и ядром", $vibration)
     sliderRow("Прозрачность кнопок", value: $padOpacity, range: 0.2...1.0, valueText: "\(Int(padOpacity * 100))%")
     sliderRow("Размер кнопок", value: $buttonScale, range: 0.7...1.5, valueText: "\(Int(buttonScale * 100))%")
    }
    section("Сохранения", icon: "externaldrive") {
     toggleRow("Автосохранение", "Сохранять прогресс автоматически", $autoSave)
     sliderRow("Интервал автосохранения", value: $saveInterval, range: 1...15, valueText: "\(Int(saveInterval)) мин")
     toggleRow("Перемотка назад", "Rewind при поддержке ядра", $rewind)
     toggleRow("Синхронизация сохранений", "Облачная синхронизация — позже", $cloudSync)
    }
    section("Помощь", icon: "questionmark.circle") {
     Button { tutorialPage = 0; showTutorial = true } label: {
      Label("Открыть обучение", systemImage: "play.circle.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
     }
     Text("Короткая инструкция по библиотеке, управлению и сохранениям. Её можно открыть повторно в любой момент.")
      .font(.system(size: 11)).foregroundStyle(.secondary)
    }
    section("Библиотека и файлы", icon: "folder") {
     toggleRow("Подтверждать удаление", "Спрашивать перед удалением игры", $confirmDelete)
     toggleRow("Автоопределение платформы", "Определять систему по расширению ROM", $autoImport)
     Button {
      let removed = library.removeMissingGames()
      libraryMaintenanceMessage = removed == 0 ? "Все записи библиотеки в порядке." : "Удалено записей без файлов: \(removed). Сами файлы не затрагивались."
     } label: {
      Label("Проверить библиотеку", systemImage: "checkmark.icloud")
       .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
     }
     if !libraryMaintenanceMessage.isEmpty {
      Text(libraryMaintenanceMessage).font(.system(size: 11)).foregroundStyle(.secondary)
     }
     Text("Автоимпорт поддерживает GB, GBC, GBA, NES, SNES, Mega Drive, Game Gear, Master System и SG-1000. ZIP можно импортировать, выбрав платформу вручную. BIN и ISO требуют ручного выбора из-за неоднозначных расширений.")
      .font(.system(size: 11)).foregroundStyle(.secondary)
    }
    section("PlayStation 2 BIOS", icon: "opticaldisc") {
     Text(ps2BIOSMessage).font(.system(size: 11)).foregroundStyle(.secondary)
     Button { importingPS2BIOS = true } label: {
      Label("Импортировать BIOS PS2", systemImage: "square.and.arrow.down")
       .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
     }
     Text("Выбери собственный BIOS-файл PS2. Он будет храниться локально в Application Support и не попадёт в IPA или репозиторий. Проверяются размер и сигнатуры ROMDIR/ROMVER/RESET. Это предварительная проверка дампа, а регион и совместимость подтвердит только подключённое ядро.")
      .font(.system(size: 11)).foregroundStyle(.secondary)
    }
    section("Режим без JIT", icon: "lock.shield") {
     Text("POCKETSTATION не требует JIT, StikDebug или постоянного подключения к компьютеру. В сборку включены ядра mGBA, FCEUmm, Snes9x, Genesis Plus GX, PCSX-ReARMed, melonDS DS, PPSSPP, Mupen64Plus-Next, Stella 2014, Mednafen PCE Fast и Handy. Совместимость ROM и производительность нужно проверять на устройстве.")
      .font(.system(size: 11)).foregroundStyle(.secondary)
    }
    section("Системы", icon: "cpu") {
     ForEach(["Game Boy", "Game Boy Color", "Game Boy Advance", "NES", "SNES", "Sega Mega Drive", "Game Gear", "Sega Master System", "SG-1000", "PlayStation", "PlayStation 2", "PlayStation Vita", "Nintendo DS", "PSP"], id: \.self) { system in
      HStack {
       Image(systemName: "gamecontroller").foregroundStyle(.white).frame(width: 28)
       Text(system).font(.system(size: 13, weight: .semibold))
       Spacer()
       Text(systemStatus(system)).font(.system(size: 10)).foregroundStyle(.secondary)
      }.padding(.vertical, 5)
     }
    }
    HStack(spacing: 8) {
     Image(systemName: "info.circle").foregroundStyle(.white)
     Text("В v1.3.0 добавлены индивидуальные профили графики и производительности для PSP и PS1, расширенный редактор управления и новые системы Sega. Настройки применяются только там, где их поддерживает ядро.")
      .font(.system(size: 11)).foregroundStyle(.secondary)
    }.padding(14).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
    Text("POCKETSTATION 1.3.0 • UPDATE").font(.system(size: 9, weight: .bold)).tracking(1.5).foregroundStyle(.tertiary).frame(maxWidth: .infinity).padding(.bottom, 20)
   }.padding(.horizontal, 20).padding(.top, 8)
  }
  .fileImporter(isPresented: $importingPS2BIOS, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
   switch result {
   case .success(let urls):
    if let url = urls.first { importPS2BIOS(from: url) }
   case .failure(let error):
    ps2BIOSMessage = "Ошибка импорта: \(error.localizedDescription)"
   }
  }
  .onAppear { refreshPS2BIOSStatus() }
 }
 private var ps2BIOSFolder: URL {
  FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
   .appendingPathComponent("POCKETSTATION", isDirectory: true)
   .appendingPathComponent("PS2", isDirectory: true)
   .appendingPathComponent("BIOS", isDirectory: true)
 }
 private func refreshPS2BIOSStatus() {
  let files = (try? FileManager.default.contentsOfDirectory(at: ps2BIOSFolder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
  let biosFiles = files.filter { url in
   let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
   return size >= 512 * 1024 && size <= 16 * 1024 * 1024
  }
  if let bios = biosFiles.first {
   let mb = Double((try? bios.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) / 1_048_576
   ps2BIOSMessage = String(format: "BIOS найден: %@ (%.1f MB)", bios.lastPathComponent, mb)
  } else {
   ps2BIOSMessage = "BIOS PS2 не добавлен"
  }
 }
 private func importPS2BIOS(from source: URL) {
  let hasAccess = source.startAccessingSecurityScopedResource()
  defer { if hasAccess { source.stopAccessingSecurityScopedResource() } }
  do {
   let extensionName = source.pathExtension.lowercased()
   guard extensionName == "bin" || extensionName == "rom" else {
    ps2BIOSMessage = "BIOS PS2 должен иметь расширение .bin или .rom."
    return
   }
   let attributes = try FileManager.default.attributesOfItem(atPath: source.path)
   guard let size = (attributes[.size] as? NSNumber)?.intValue,
         size >= 512 * 1024, size <= 16 * 1024 * 1024 else {
    ps2BIOSMessage = "Файл не похож на BIOS PS2: допустимый размер 512 КБ–16 МБ."
    return
   }
   let biosData = try Data(contentsOf: source, options: [.mappedIfSafe])
   let signatures = ["ROMDIR", "ROMVER", "RESET"]
   let found = signatures.filter { biosData.range(of: Data($0.utf8)) != nil }
   guard found.count >= 2 else {
    ps2BIOSMessage = "В файле не найдены сигнатуры BIOS PS2 (ROMDIR/ROMVER/RESET). Импорт отменён."
    return
   }
   try FileManager.default.createDirectory(at: ps2BIOSFolder, withIntermediateDirectories: true)
   let rawName = source.lastPathComponent.isEmpty ? "ps2-bios.bin" : source.lastPathComponent
   let safeName = URL(fileURLWithPath: rawName).lastPathComponent
   let destination = ps2BIOSFolder.appendingPathComponent(safeName)
   let temporary = ps2BIOSFolder.appendingPathComponent(".\(UUID().uuidString).import")
   try biosData.write(to: temporary, options: [.atomic])
   if FileManager.default.fileExists(atPath: destination.path) {
    _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
   } else {
    try FileManager.default.moveItem(at: temporary, to: destination)
   }
   let mb = Double(size) / 1_048_576
   ps2BIOSMessage = String(format: "BIOS импортирован: %@ (%.1f MB), сигнатур найдено: %d/3.", safeName, mb, found.count)
  } catch {
   ps2BIOSMessage = "Не удалось импортировать BIOS: \(error.localizedDescription)"
  }
 }
 private func systemStatus(_ system: String) -> String {
  switch system {
  case "Game Boy", "Game Boy Color", "Game Boy Advance": return "mGBA • встроено"
  case "NES": return "FCEUmm • встроено"
  case "SNES": return "Snes9x • встроено"
  case "Sega Mega Drive", "Game Gear", "Sega Master System", "SG-1000": return "Genesis Plus GX • встроено"
  case "PlayStation 2": return "PCSX2 arm64 • сборка проверяется"
  case "PlayStation Vita": return "No-JIT backend • исследуется"
  default: return "Libretro • встроено"
  }
 }
 private func section<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
  VStack(alignment: .leading, spacing: 12) {
   HStack(spacing: 9) {
    Image(systemName: icon).foregroundStyle(.white)
    Text(LocalizedStringKey(title)).font(.system(size: 15, weight: .bold))
   }
   content()
  }.padding(15).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 17))
 }
 private func toggleRow(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
  HStack(spacing: 10) {
   VStack(alignment: .leading, spacing: 3) {
    Text(LocalizedStringKey(title)).font(.system(size: 12, weight: .semibold))
    Text(LocalizedStringKey(detail)).font(.system(size: 10)).foregroundStyle(.secondary)
   }
   Spacer(minLength: 4)
   Toggle("", isOn: value).labelsHidden().tint(accent).scaleEffect(0.88, anchor: .trailing)
  }.padding(.vertical, 3)
 }
 private func pickerRow(_ title: String, selection: Binding<String>, options: [String]) -> some View {
  HStack {
   Text(LocalizedStringKey(title)).font(.system(size: 12, weight: .semibold))
   Spacer()
   Menu {
    ForEach(options, id: \.self) { option in Button(option) { selection.wrappedValue = option } }
   } label: {
    HStack(spacing: 5) {
     Text(LocalizedStringKey(selection.wrappedValue)).foregroundStyle(.white)
     Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
    }.font(.system(size: 11, weight: .semibold))
   }
  }.padding(.vertical, 5)
 }
 private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, valueText: String) -> some View {
  VStack(alignment: .leading, spacing: 5) {
   HStack {
    Text(title).font(.system(size: 12, weight: .semibold))
    Spacer()
    Text(valueText).font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(.white)
   }
   Slider(value: value, in: range).tint(accent)
  }.padding(.vertical, 3)
 }
}


struct GameSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    let game: PocketGame
    @State private var profile: GameSettingsProfile
    @State private var editingControls = false
    private var profileKey: String { "ps_game_profile_\(game.id.uuidString)" }

    init(game: PocketGame) {
        self.game = game
        _profile = State(initialValue: GameSettingsProfile.defaults(for: game.system))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(game.title).font(.system(size: 21, weight: .bold))
                        Text("\(game.system.uppercased()) · ИНДИВИДУАЛЬНЫЙ ПРОФИЛЬ")
                            .font(.system(size: 10, weight: .bold)).tracking(1.2).foregroundStyle(.secondary)
                        Text("Эти параметры сохраняются только для этой игры.")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("ПРОИЗВОДИТЕЛЬНОСТЬ И ГРАФИКА").font(.system(size: 11, weight: .black)).tracking(1)
                        profilePicker("Профиль производительности", value: Binding(
                            get: { profile.performancePreset },
                            set: { applyPerformancePreset($0) }
                        ), options: ["Качество", "Баланс", "Производительность", "Суперпроизводительность"])
                        profilePicker("Внутреннее разрешение PSP", value: $profile.internalResolution,
                                      options: (1...10).map { "\($0)x" })
                            .disabled(game.system != "PSP")
                        profilePicker("Формат экрана", value: $profile.aspectRatio,
                                      options: ["Оригинал", "4:3", "16:9", "16:10", "Растянуть"])
                        profilePicker("Фильтр изображения", value: $profile.displayFilter,
                                      options: ["Пиксельная", "Сглаживание", "Высокое качество"])
                        profilePicker("Пропуск кадров", value: $profile.frameSkip,
                                      options: ["Выкл.", "Авто", "1", "2", "3"])
                            .disabled(!["PSP", "PlayStation"].contains(game.system))
                        profilePicker("Фильтрация изображения", value: $profile.textureFilter,
                                      options: ["Авто", "Ближайший", "Линейный"])
                        profilePicker("Масштабирование текстур", value: $profile.textureScale,
                                      options: ["Выкл.", "2x", "3x", "4x", "5x"])
                            .disabled(game.system != "PSP")
                        Toggle("Умная фильтрация 2D", isOn: $profile.smart2DFiltering)
                            .disabled(game.system != "PSP")
                        Toggle("Fast Memory", isOn: $profile.fastMemory)
                            .disabled(game.system != "PSP")
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: "display").foregroundStyle(.white)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(game.system == "PSP" ? "OpenGL ES 2.0" : "Графический backend ядра")
                                    .font(.system(size: 12, weight: .semibold))
                                Text(game.system == "PSP"
                                     ? "Эта сборка PPSSPP использует OpenGL ES 2.0. Vulkan и Metal backend в текущую сборку не включены."
                                     : "Выбор OpenGL/Metal зависит от конкретного ядра. Не поддерживаемые ядром backend не показываются как переключатели.")
                                    .font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        }
                        if game.system != "PSP" && game.system != "PlayStation" {
                            Text("Разрешение самого кадра задаётся ядром консоли. Формат экрана и фильтр применяются на уровне вывода POCKETSTATION.")
                                .font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                    .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("РАСКЛАДКА КНОПОК").font(.system(size: 11, weight: .black)).tracking(1)
                            Spacer()
                            Toggle("Перемещение", isOn: $editingControls).labelsHidden()
                        }
                        Text(editingControls ? "Перетаскивай кнопки, чтобы менять их положение." : "Включи переключатель, чтобы перемещать кнопки.")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                        CustomTouchController(
                            controls: profile.controls,
                            opacity: profile.opacity,
                            editing: editingControls,
                            onButton: { _, _ in },
                            onAnalog: { _, _ in },
                            onChange: { profile.controls = $0 }
                        )
                        .frame(height: 220)
                        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 16))
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        HStack {
                            Text("Добавить кнопку")
                            Spacer()
                            Menu {
                                ForEach(TouchControlButton.choices.indices, id: \.self) { index in
                                    let choice = TouchControlButton.choices[index]
                                    Button(choice.1) {
                                        guard !profile.controls.contains(where: { $0.buttonID == choice.0 }) else { return }
                                        profile.controls.append(TouchControlButton(
                                            id: UUID().uuidString, buttonID: choice.0, label: choice.1,
                                            x: 0.5, y: 0.5, size: 0.09
                                        ))
                                    }
                                }
                            } label: {
                                Label("Добавить", systemImage: "plus.circle.fill").foregroundStyle(.white)
                            }
                        }
                    }
                    .padding(14)
                    .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))

                    VStack(alignment: .leading, spacing: 12) {
                        Text("ВИД И УПРАВЛЕНИЕ").font(.system(size: 11, weight: .black)).tracking(1)
                        Toggle("Экранное управление", isOn: $profile.virtualPad)
                        Toggle("Показывать кнопки в игре", isOn: $profile.showControls)
                        Toggle("Показывать FPS", isOn: $profile.showFPS)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack { Text("Прозрачность кнопок"); Spacer(); Text("\(Int(profile.opacity * 100))%").foregroundStyle(.secondary) }
                            Slider(value: $profile.opacity, in: 0.25...1, step: 0.05).tint(.white)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            HStack { Text("Масштаб управления"); Spacer(); Text("\(Int(profile.buttonScale * 100))%").foregroundStyle(.secondary) }
                            Slider(value: $profile.buttonScale, in: 0.7...1.5, step: 0.05).tint(.white)
                        }
                    }
                    .padding(14)
                    .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("РАЗМЕР ОТДЕЛЬНЫХ КНОПОК").font(.system(size: 11, weight: .black)).tracking(1)
                        ForEach($profile.controls) { $control in
                            VStack(spacing: 5) {
                                HStack {
                                    Text(control.label).font(.system(size: 13, weight: .semibold))
                                    Spacer()
                                    Text("\(Int(control.size * 1000))").font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                                    Button(role: .destructive) {
                                        let id = control.id
                                        profile.controls.removeAll { $0.id == id }
                                    } label: { Image(systemName: "trash") }
                                }
                                Slider(value: $control.size, in: 0.055...0.20, step: 0.005).tint(.white)
                            }
                            .padding(10)
                            .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 11))
                        }
                    }

                    Button(role: .destructive) {
                        profile = GameSettingsProfile.defaults(for: game.system)
                        editingControls = false
                    } label: {
                        Label("Сбросить настройки этой игры", systemImage: "arrow.counterclockwise")
                            .frame(maxWidth: .infinity).padding(13)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(18)
            }
            .navigationTitle("Настройки игры")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { saveProfile(); dismiss() }.foregroundStyle(.white)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: loadProfile)
        .onChange(of: profile.controls) { _ in saveProfile() }
        .onChange(of: profile.opacity) { _ in saveProfile() }
        .onChange(of: profile.buttonScale) { _ in saveProfile() }
        .onChange(of: profile.virtualPad) { _ in saveProfile() }
        .onChange(of: profile.showControls) { _ in saveProfile() }
        .onChange(of: profile.showFPS) { _ in saveProfile() }
        .onChange(of: profile.performancePreset) { _ in saveProfile() }
        .onChange(of: profile.internalResolution) { _ in saveProfile() }
        .onChange(of: profile.frameSkip) { _ in saveProfile() }
        .onChange(of: profile.textureFilter) { _ in saveProfile() }
        .onChange(of: profile.textureScale) { _ in saveProfile() }
        .onChange(of: profile.smart2DFiltering) { _ in saveProfile() }
        .onChange(of: profile.vsync) { _ in saveProfile() }
        .onChange(of: profile.threadedVideo) { _ in saveProfile() }
        .onChange(of: profile.fastMemory) { _ in saveProfile() }
        .onChange(of: profile.aspectRatio) { _ in saveProfile() }
        .onChange(of: profile.displayFilter) { _ in saveProfile() }
        .onDisappear(perform: saveProfile)
    }

    private func applyPerformancePreset(_ preset: String) {
        profile.performancePreset = preset
        switch preset {
        case "Качество":
            profile.internalResolution = "10x"
            profile.frameSkip = "Выкл."
            profile.textureFilter = "Линейный"
            profile.textureScale = "5x"
            profile.smart2DFiltering = true
            profile.fastMemory = true
            profile.vsync = true
            profile.threadedVideo = true
            profile.displayFilter = "Высокое качество"
        case "Баланс":
            profile.internalResolution = "2x"
            profile.frameSkip = "Выкл."
            profile.textureFilter = "Авто"
            profile.textureScale = "Выкл."
            profile.smart2DFiltering = true
            profile.fastMemory = true
            profile.vsync = true
            profile.threadedVideo = true
            profile.displayFilter = "Пиксельная"
        case "Производительность":
            profile.internalResolution = "1x"
            profile.frameSkip = "Авто"
            profile.textureFilter = "Ближайший"
            profile.textureScale = "Выкл."
            profile.smart2DFiltering = false
            profile.fastMemory = true
            profile.vsync = false
            profile.threadedVideo = true
            profile.displayFilter = "Пиксельная"
        default:
            profile.performancePreset = "Суперпроизводительность"
            profile.internalResolution = "1x"
            profile.frameSkip = "3"
            profile.textureFilter = "Ближайший"
            profile.textureScale = "Выкл."
            profile.smart2DFiltering = false
            profile.fastMemory = true
            profile.vsync = false
            profile.threadedVideo = true
            profile.displayFilter = "Пиксельная"
        }
    }

    private func profilePicker(_ title: String, value: Binding<String>, options: [String]) -> some View {
        HStack {
            Text(title).font(.system(size: 12, weight: .semibold))
            Spacer()
            Menu {
                ForEach(options, id: \.self) { option in
                    Button(option) { value.wrappedValue = option }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(value.wrappedValue).foregroundStyle(.white)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                }.font(.system(size: 11, weight: .semibold))
            }
        }.padding(.vertical, 4)
    }

    private func loadProfile() {
        guard let data = UserDefaults.standard.data(forKey: profileKey),
              let saved = try? JSONDecoder().decode(GameSettingsProfile.self, from: data) else { return }
        profile = saved
    }

    private func saveProfile() {
        guard let data = try? JSONEncoder().encode(profile) else { return }
        UserDefaults.standard.set(data, forKey: profileKey)
    }
}

struct EmulatorLaunchView: View {
    @EnvironmentObject var library: GameLibrary
    @Environment(\.dismiss) private var dismiss
    let game: PocketGame
    @State private var coreProbe = "Проверка не выполнена"
    @State private var showingPlayer = false
    @State private var showingGameSettings = false
    @AppStorage("ps_accent") private var accentName = "Красный"
    private var accent: Color { Color(red: 0.94, green: 0.12, blue: 0.16) }

    private var fileURL: URL { library.fileURL(for: game) }
    private var fileExists: Bool { FileManager.default.fileExists(atPath: fileURL.path) }
    private var fileSize: String {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path), let bytes = attributes[.size] as? NSNumber else { return "Неизвестно" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes.int64Value)
    }
    private var core: EmulatorSystemInfo? { EmulatorCoreCatalog.info(for: game.system) }
    private var detected: String? { EmulatorCoreCatalog.detectedSystem(for: game.filename) }
    private var coreResourceName: String {
        switch game.system {
        case "PlayStation": return "pcsx_rearmed_libretro_ios"
        case "Game Boy", "Game Boy Color", "Game Boy Advance": return "mgba_libretro_ios"
        case "NES": return "fceumm_libretro_ios"
        case "SNES": return "snes9x_libretro_ios"
        case "Sega Mega Drive", "Game Gear", "Sega Master System", "SG-1000": return "genesis_plus_gx_libretro_ios"
        case "Nintendo DS": return "melondsds_libretro_ios"
        case "PSP": return "ppsspp_libretro_ios"
        case "Nintendo 64": return "mupen64plus_next_libretro_ios"
        case "Atari 2600": return "stella2014_libretro_ios"
        case "PC Engine": return "mednafen_pce_fast_libretro_ios"
        case "Atari Lynx": return "handy_libretro_ios"
        default: return ""
        }
    }
    private var coreBinaryAvailable: Bool {
        !coreResourceName.isEmpty && Bundle.main.url(forResource: coreResourceName, withExtension: "dylib", subdirectory: "Frameworks") != nil
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color(red: 0.045, green: 0.047, blue: 0.055).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 17) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("EMULATION CENTER").font(.system(size: 10, weight: .black)).tracking(2).foregroundStyle(.white)
                            Text(game.title).font(.system(size: 25, weight: .bold))
                            Text(game.system.uppercased()).font(.system(size: 10, weight: .bold)).tracking(2).foregroundStyle(.secondary)
                        }
                        statusCard
                        if ["PlayStation", "PSP", "Game Boy", "Game Boy Color", "Game Boy Advance", "NES", "SNES", "Sega Mega Drive", "Game Gear", "Sega Master System", "SG-1000", "Nintendo DS", "Atari 2600", "Atari Lynx"].contains(game.system), coreBinaryAvailable, fileExists {
                            Button { showingPlayer = true } label: {
                                Label("Запустить игру", systemImage: "play.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity).padding(16)
                                    .background(accent, in: RoundedRectangle(cornerRadius: 14))
                            }
                            .tint(.white)
                            .buttonStyle(.plain)
                        }
                        Button { showingGameSettings = true } label: {
                            Label("Настройки игры", systemImage: "slider.horizontal.3")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity).padding(14)
                                .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.09), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        infoCard("Файл игры", icon: "doc", rows: [
                            ("Имя", game.filename),
                            ("Размер", fileSize),
                            ("Локальная копия", fileExists ? "Найдена" : "Не найдена"),
                            ("Формат определён как", detected ?? "Неоднозначный формат")
                        ])
                        if let core {
                            infoCard("Эмуляторное ядро", icon: "cpu", rows: [
                                ("Кандидат", core.coreName),
                                ("Состояние", core.status.rawValue),
                                ("Бинарник ядра в приложении", coreBinaryAvailable ? "Встроен" : "Не найден"),
                                ("Проверка Libretro API", coreBinaryAvailable ? coreProbe : "Не выполнена")
                            ])
                            Text(core.note).font(.system(size: 12)).foregroundStyle(.secondary).padding(14).frame(maxWidth: .infinity, alignment: .leading).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 13))
                            if game.system == "PlayStation 2" {
                                VStack(alignment: .leading, spacing: 9) {
                                    Label("PS2 Metal Host", systemImage: "display")
                                        .font(.system(size: 13, weight: .bold))
                                    PS2MetalHostView()
                                        .frame(height: 190)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.1), lineWidth: 1))
                                    Text("Поверхность Metal и SwiftUI-мост подготовлены. Нативное ядро ещё не подключено к IPA, поэтому это окно пока не запускает игру.")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(13)
                                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                            }
                            if game.system == "PlayStation 2" {
                                VStack(alignment: .leading, spacing: 9) {
                                    Label("PS2 Metal Host", systemImage: "display")
                                        .font(.system(size: 13, weight: .bold))
                                    PS2MetalHostView()
                                        .frame(height: 190)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.1), lineWidth: 1))
                                    Text("Поверхность Metal и SwiftUI-мост подготовлены. Нативное ядро ещё не подключено к IPA, поэтому это окно пока не запускает игру.")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(13)
                                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                            }
                            if game.system == "Xbox (2001)" || game.system == "Xbox" {
                                VStack(alignment: .leading, spacing: 8) {
                                    Label("Xbox пока не поддерживается без JIT", systemImage: "info.circle").font(.system(size: 13, weight: .bold))
                                    Text("Есть отдельный экспериментальный iOS-порт DukeX на базе xemu. Это самостоятельное приложение, не встроенное в POCKETSTATION. DukeX требует JIT и поэтому не соответствует главному требованию POCKETSTATION. Встроенного эмулятора Xbox без JIT пока нет.")
                                        .font(.system(size: 11)).foregroundStyle(.secondary)
                                    Link(destination: URL(string: "https://github.com/MaftyManicEMU/DukeX/releases")!) {
                                        Label("Открыть релизы DukeX", systemImage: "arrow.up.right.square")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.white)
                                    }
                                }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
                            }
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Что дальше", systemImage: "hammer").font(.system(size: 14, weight: .bold))
                            Text(["Game Boy", "Game Boy Color", "Game Boy Advance", "NES", "SNES", "Sega Mega Drive", "Game Gear", "Sega Master System", "SG-1000", "Nintendo DS", "PSP", "PlayStation"].contains(game.system)
                                 ? "Для этой платформы встроено Libretro-ядро и используется общий игровой frontend: загрузка ROM, игровой цикл, вывод кадров, экранное управление, физические контроллеры и сохранение/загрузка состояния. Реальную совместимость конкретных ROM и работу звука нужно проверить на устройстве."
                                 : game.system == "PlayStation Vita"
                                   ? "Подготовлен каталог и импорт форматов VPK/PKG/ZIP. Vita3K пока не встроен: основной Dynarmic backend требует JIT, а альтернативный ARM interpreter ещё неполный. Исследуется отдельный No-JIT CPU backend; запуск игр пока недоступен."
                                   : game.system == "PlayStation 2"
                                     ? "Подготовлен импорт образов ISO/CHD и комплектов CUE/BIN или M3U. Отдельно собирается iPSX2/PCSX2 с принудительным IV2 Interpreter для EE, IOP, VU0 и VU1; JIT отключён на уровне выбора CPU-режимов. Ядро ещё не встроено и игры не запускаются. Следующие этапы — получить arm64-библиотеки, адаптировать host bridge, Metal, аудио, управление и BIOS. Скорость interpreter пока не подтверждена."
                                     : (game.system == "Xbox (2001)" || game.system == "Xbox")
                                   ? "Xbox добавлен в библиотеку, но xemu пока не встроен. Для iPhone есть отдельный экспериментальный проект DukeX; интеграция его ядра требует отдельной сборки и адаптации."
                                   : "Файл уже хранится в библиотеке. Для реального запуска нужно собрать и встроить ядро этой платформы, а затем подключить его к frontend. Этот экран пока не запускает эмуляцию.")
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }.padding(15).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 15))
                    }.padding(20)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Готово") { dismiss() }.foregroundStyle(.white) }
            }
            .toolbarBackground(Color.black, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        .fullScreenCover(isPresented: $showingPlayer) {
            MGBAPlayerView(game: game, romURL: fileURL)
        }
        .sheet(isPresented: $showingGameSettings) {
            GameSettingsView(game: game)
        }
        .onAppear {
            guard ["PlayStation", "PSP", "Game Boy", "Game Boy Color", "Game Boy Advance", "NES", "SNES", "Sega Mega Drive", "Nintendo DS", "Atari 2600", "Atari Lynx"].contains(game.system) else { return }
            guard let url = Bundle.main.url(forResource: coreResourceName, withExtension: "dylib", subdirectory: "Frameworks") else {
                coreProbe = "Бинарник не найден в Frameworks"
                return
            }
            coreProbe = LibretroCoreInspector.inspect(at: url).summary
        }
    }

    private var statusCard: some View {
        HStack(spacing: 12) {
            Image(systemName: fileExists ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 25)).foregroundStyle(fileExists ? .green : .orange)
            VStack(alignment: .leading, spacing: 4) {
                Text(fileExists ? "Игра импортирована" : "Файл не найден").font(.system(size: 14, weight: .bold))
                Text(fileExists ? "Файл доступен приложению" : "Импортируй игру заново из Файлов")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
        }.padding(15).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 15))
    }

    private func infoCard(_ title: String, icon: String, rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon).font(.system(size: 14, weight: .bold))
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top) {
                    Text(row.0).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(row.1).multilineTextAlignment(.trailing)
                }.font(.system(size: 11))
            }
        }.padding(15).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 15))
    }
}
