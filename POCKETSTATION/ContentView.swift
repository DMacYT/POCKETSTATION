import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var library: GameLibrary
    @State private var filter = "Все системы"
    @State private var search = ""
    @State private var importing = false
    @State private var choosingSystem = false
    @State private var importSystem = "PlayStation"
    @State private var tab = 0
    @State private var selected: PocketGame?
    @State private var favoritesOnly = false
    @AppStorage("ps_grid") private var gridLayout = false
    @AppStorage("ps_confirmDelete") private var confirmDelete = true
    @State private var pendingDelete: PocketGame?
    private let accent = Color(red: 0.94, green: 0.12, blue: 0.16)
    private var visible: [PocketGame] {
        library.games.filter {
            (filter == "Все системы" || $0.system == filter) &&
            (!favoritesOnly || $0.isFavorite) &&
            (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        ZStack {
            Color(red: 0.045, green: 0.047, blue: 0.055).ignoresSafeArea()
            VStack(spacing: 0) {
                header
                if tab == 0 { libraryView } else { settingsView }
                HStack {
                    tabButton("square.grid.2x2.fill", "Библиотека", 0)
                    Spacer()
                    tabButton("gearshape.fill", "Настройки", 1)
                }.padding(.horizontal, 55).padding(.vertical, 14).background(.black.opacity(0.35))
            }
        }
        .sheet(item: $selected) { EmulatorLaunchView(game: $0).environmentObject(library) }
        .confirmationDialog("Выбери платформу", isPresented: $choosingSystem, titleVisibility: .visible) {
            ForEach(library.systems.dropFirst(), id: \.self) { s in Button(s) { importSystem = s; importing = true } }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { library.importFiles(urls, system: importSystem) }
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

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("POCKET").font(.system(size: 11, weight: .black)).tracking(4).foregroundStyle(accent)
                Text("STATION").font(.system(size: 28, weight: .heavy, design: .rounded)).tracking(1)
            }
            Spacer()
            Button { choosingSystem = true } label: { Image(systemName: "plus").font(.title3.bold()).foregroundStyle(.white).frame(width: 45, height: 45).background(accent, in: RoundedRectangle(cornerRadius: 14)) }
        }.padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 20)
    }

    private var libraryView: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("ТВОЯ КОЛЛЕКЦИЯ").font(.system(size: 10, weight: .bold)).tracking(2).foregroundStyle(.secondary)
                    Text("\(library.games.count) игр").font(.system(size: 24, weight: .bold))
                }
                Spacer()
                Menu { ForEach(library.systems, id: \.self) { s in Button(s) { filter = s } } } label: {
                    Label(filter == "Все системы" ? "Платформы" : filter, systemImage: "chevron.down").font(.system(size: 11, weight: .semibold)).padding(11).background(.white.opacity(0.07), in: Capsule())
                }
                Button { favoritesOnly.toggle() } label: {
                    Image(systemName: favoritesOnly ? "star.fill" : "star").foregroundStyle(favoritesOnly ? .yellow : .secondary)
                        .frame(width: 38, height: 38).background(.white.opacity(0.07), in: Circle())
                }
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
                    Image(systemName: "gamecontroller").font(.system(size: 50, weight: .light)).foregroundStyle(accent)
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
        }.padding(.top, 4)
    }

    private var settingsView: some View {
        SettingsPanel(accent: accent)
    }
    private func setting(_ title: String, _ detail: String, _ icon: String) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon).foregroundStyle(accent).frame(width: 42, height: 42).background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) { Text(title).font(.system(size: 14, weight: .semibold)); Text(detail).font(.system(size: 11)).foregroundStyle(.secondary) }
            Spacer()
        }.padding(13).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 15))
    }
    private func tabButton(_ icon: String, _ title: String, _ index: Int) -> some View {
        Button { tab = index } label: { VStack(spacing: 5) { Image(systemName: icon).font(.system(size: 18)); Text(title).font(.system(size: 10, weight: .semibold)) }.foregroundStyle(tab == index ? accent : .secondary) }
    }
}

struct GameGridCard: View {
    let game: PocketGame
    let accent: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 14).fill(accent.opacity(0.13))
                Image(systemName: "gamecontroller.fill").font(.system(size: 34)).foregroundStyle(accent)
                if game.isFavorite { Image(systemName: "star.fill").font(.system(size: 11)).foregroundStyle(.yellow).padding(9) }
            }.frame(height: 92)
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
            Image(systemName: "gamecontroller.fill").font(.system(size: 23)).foregroundStyle(accent).frame(width: 57, height: 57).background(accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 4) {
                Text(game.title).font(.system(size: 14, weight: .bold)).lineLimit(1)
                Text(game.system.uppercased()).font(.system(size: 9, weight: .bold)).tracking(1).foregroundStyle(.secondary)
                Text(game.filename).font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(1)
            }
            Spacer()
            if game.isFavorite { Image(systemName: "star.fill").foregroundStyle(.yellow).font(.system(size: 11)) }
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.tertiary)
        }.padding(11).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))
    }
}

struct GameDetail: View {
    @EnvironmentObject var library: GameLibrary
    @Environment(\.dismiss) var dismiss
    let game: PocketGame
    @State private var alert = false
    private let accent = Color(red: 0.94, green: 0.12, blue: 0.16)
    var body: some View {
        ZStack {
            Color(red: 0.045, green: 0.047, blue: 0.055).ignoresSafeArea()
            VStack(spacing: 17) {
                HStack { Button("Закрыть") { dismiss() }.foregroundStyle(.white); Spacer(); Button { library.toggleFavorite(game) } label: { Image(systemName: game.isFavorite ? "star.fill" : "star").foregroundStyle(.yellow) } }
                Spacer()
                Image(systemName: "gamecontroller.fill").font(.system(size: 70)).foregroundStyle(accent).frame(width: 160, height: 160).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 26))
                Text(game.title).font(.system(size: 24, weight: .bold)).multilineTextAlignment(.center)
                Text(game.system.uppercased()).font(.system(size: 11, weight: .bold)).tracking(2).foregroundStyle(.secondary)
                Text(game.filename).font(.system(size: 11)).foregroundStyle(.secondary)
                Button { alert = true } label: { Label("Запустить игру", systemImage: "play.fill").font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity).padding(16).background(accent, in: RoundedRectangle(cornerRadius: 14)) }
                    .alert("Эмуляторные ядра не подключены", isPresented: $alert) { Button("Понятно", role: .cancel) { } } message: { Text("Файл импортирован и хранится на устройстве. Для запуска нужно интегрировать ядро этой платформы.") }
                Spacer()
            }.padding(24)
        }
    }
}


struct SettingsPanel: View {
 let accent: Color
 @State private var importingPS1BIOS = false
 @State private var importingDSFirmware = false
 @State private var dsFirmwareMessage = "Файлы melonDS DS не добавлены"
 @State private var biosMessage = "Проверка BIOS…"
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
     pickerRow("Цвет акцента", selection: $accentName, options: ["Красный", "Синий", "Фиолетовый", "Зелёный"])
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
    section("Библиотека и файлы", icon: "folder") {
     toggleRow("Подтверждать удаление", "Спрашивать перед удалением игры", $confirmDelete)
     toggleRow("Проверять BIOS", "Показывать статус необходимых BIOS", $biosCheck)
     Button { importingPS1BIOS = true } label: {
      Label("Импортировать BIOS PlayStation", systemImage: "opticaldiscdrive")
       .font(.system(size: 12, weight: .semibold)).foregroundStyle(accent)
     }
     Text(biosMessage).font(.system(size: 10)).foregroundStyle(.secondary)
     Button { importingDSFirmware = true } label: {
      Label("Импортировать BIOS / firmware Nintendo DS", systemImage: "rectangle.stack")
       .font(.system(size: 12, weight: .semibold)).foregroundStyle(accent)
     }
     Text(dsFirmwareMessage).font(.system(size: 10)).foregroundStyle(.secondary)
     .fileImporter(isPresented: $importingDSFirmware, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
      switch result {
      case .success(let urls):
       let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("BIOS", isDirectory: true)
        .appendingPathComponent("melonDS DS", isDirectory: true)
       try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
       var copied = 0
       for source in urls {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let destination = root.appendingPathComponent(source.lastPathComponent)
        try? FileManager.default.removeItem(at: destination)
        if (try? FileManager.default.copyItem(at: source, to: destination)) != nil { copied += 1 }
       }
       dsFirmwareMessage = copied > 0 ? "Добавлено файлов Nintendo DS: \\(copied)" : "Файлы не скопированы."
      case .failure(let error):
       dsFirmwareMessage = "Ошибка импорта: \\(error.localizedDescription)"
      }
     }
     .fileImporter(isPresented: $importingPS1BIOS, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
      switch result {
      case .success(let urls):
       let biosFolder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("BIOS", isDirectory: true)
       try? FileManager.default.createDirectory(at: biosFolder, withIntermediateDirectories: true)
       var copied = 0
       for source in urls {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let destination = biosFolder.appendingPathComponent(source.lastPathComponent)
        if !FileManager.default.fileExists(atPath: destination.path), (try? FileManager.default.copyItem(at: source, to: destination)) != nil { copied += 1 }
       }
       refreshPS1BIOSStatus()
      case .failure(let error):
       biosMessage = "Ошибка импорта: \(error.localizedDescription)"
      }
     }
     toggleRow("Автоопределение системы", "По расширению файла", $autoImport)
    }
    section("Режим без JIT", icon: "lock.shield") {
     Text("POCKETSTATION не должен требовать JIT, StikDebug или постоянное подключение к компьютеру. Для PS1 Dynamic Recompiler отключён; используется интерпретатор. PSP и остальные новые платформы будут добавляться только после проверки режима без JIT.")
      .font(.system(size: 11)).foregroundStyle(.secondary)
    }
    section("Системы", icon: "cpu") {
     ForEach(["PlayStation", "PSP", "Game Boy", "Game Boy Color", "Game Boy Advance", "Nintendo DS", "Nintendo 64", "SNES", "NES", "Sega Mega Drive", "Xbox (2001)"], id: \.self) { system in
      HStack {
       Image(systemName: "gamecontroller").foregroundStyle(accent).frame(width: 28)
       Text(system).font(.system(size: 13, weight: .semibold))
       Spacer()
       Text(system == "PlayStation" ? "PCSX-ReARMed Interpreter • без JIT" : (["Game Boy", "Game Boy Color", "Game Boy Advance"].contains(system) ? "mGBA • frontend подключён" : (system == "NES" ? "FCEUmm • ядро встроено" : (system == "SNES" ? "Snes9x • ядро встроено" : (system == "Sega Mega Drive" ? "Genesis Plus GX • ядро встроено" : (system == "Nintendo DS" ? "melonDS DS • без JIT" : (system == "Xbox (2001)" ? "Xbox • не подключено (JIT)" : "Ядро не подключено"))))))).font(.system(size: 10)).foregroundStyle(.secondary)
      }.padding(.vertical, 5)
     }
    }
    HStack(spacing: 8) {
     Image(systemName: "info.circle").foregroundStyle(accent)
     Text("Профиль производительности PlayStation применяется при следующем запуске игры. Остальные графические параметры постепенно подключаются к ядрам.")
      .font(.system(size: 11)).foregroundStyle(.secondary)
    }.padding(14).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
    Text("POCKETSTATION 0.2 • EARLY BUILD").font(.system(size: 9, weight: .bold)).tracking(1.5).foregroundStyle(.tertiary).frame(maxWidth: .infinity).padding(.bottom, 20)
   }.padding(.horizontal, 20).padding(.top, 8)
  }
  .onAppear { refreshPS1BIOSStatus() }
 }
 private func refreshPS1BIOSStatus() {
  let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("BIOS", isDirectory: true)
  let known = ["psxonpsp660.bin", "scph101.bin", "scph7001.bin", "scph5501.bin", "scph1001.bin"]
  let existing = known.filter { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
  biosMessage = existing.isEmpty ? "BIOS не найден — возможно использование HLE BIOS" : "Найдены BIOS: " + existing.joined(separator: ", ")
 }
 private func section<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
  VStack(alignment: .leading, spacing: 12) {
   HStack(spacing: 9) {
    Image(systemName: icon).foregroundStyle(accent)
    Text(title).font(.system(size: 15, weight: .bold))
   }
   content()
  }.padding(15).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 17))
 }
 private func toggleRow(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
  HStack(spacing: 10) {
   VStack(alignment: .leading, spacing: 3) {
    Text(title).font(.system(size: 12, weight: .semibold))
    Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
   }
   Spacer(minLength: 4)
   Toggle("", isOn: value).labelsHidden().tint(accent).scaleEffect(0.88, anchor: .trailing)
  }.padding(.vertical, 3)
 }
 private func pickerRow(_ title: String, selection: Binding<String>, options: [String]) -> some View {
  HStack {
   Text(title).font(.system(size: 12, weight: .semibold))
   Spacer()
   Menu {
    ForEach(options, id: \.self) { option in Button(option) { selection.wrappedValue = option } }
   } label: {
    HStack(spacing: 5) {
     Text(selection.wrappedValue).foregroundStyle(accent)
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
    Text(valueText).font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(accent)
   }
   Slider(value: value, in: range).tint(accent)
  }.padding(.vertical, 3)
 }
}


struct EmulatorLaunchView: View {
    @EnvironmentObject var library: GameLibrary
    @Environment(\.dismiss) private var dismiss
    let game: PocketGame
    @State private var coreProbe = "Проверка не выполнена"
    @State private var showingPlayer = false
    private let accent = Color(red: 0.94, green: 0.12, blue: 0.16)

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
        case "Sega Mega Drive": return "genesis_plus_gx_libretro_ios"
        case "Nintendo DS": return "melondsds_libretro_ios"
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
                            Text("EMULATION CENTER").font(.system(size: 10, weight: .black)).tracking(2).foregroundStyle(accent)
                            Text(game.title).font(.system(size: 25, weight: .bold))
                            Text(game.system.uppercased()).font(.system(size: 10, weight: .bold)).tracking(2).foregroundStyle(.secondary)
                        }
                        statusCard
                        if ["PlayStation", "Game Boy", "Game Boy Color", "Game Boy Advance", "NES", "SNES", "Sega Mega Drive", "Nintendo DS"].contains(game.system), coreBinaryAvailable, fileExists {
                            Button { showingPlayer = true } label: {
                                Label("Запустить игру", systemImage: "play.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .frame(maxWidth: .infinity).padding(16)
                                    .background(accent, in: RoundedRectangle(cornerRadius: 14))
                            }
                        }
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
                            if game.system == "Xbox (2001)" || game.system == "Xbox" {
                                VStack(alignment: .leading, spacing: 8) {
                                    Label("Xbox пока не поддерживается без JIT", systemImage: "info.circle").font(.system(size: 13, weight: .bold))
                                    Text("Есть отдельный экспериментальный iOS-порт DukeX на базе xemu. Это самостоятельное приложение, не встроенное в POCKETSTATION. DukeX требует JIT и поэтому не соответствует главному требованию POCKETSTATION. Встроенного эмулятора Xbox без JIT пока нет.")
                                        .font(.system(size: 11)).foregroundStyle(.secondary)
                                    Link(destination: URL(string: "https://github.com/MaftyManicEMU/DukeX/releases")!) {
                                        Label("Открыть релизы DukeX", systemImage: "arrow.up.right.square")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(accent)
                                    }
                                }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
                            }
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Что дальше", systemImage: "hammer").font(.system(size: 14, weight: .bold))
                            Text(["Game Boy", "Game Boy Color", "Game Boy Advance", "NES", "SNES", "Sega Mega Drive", "Nintendo DS"].contains(game.system)
                                 ? "Для этой платформы встроено Libretro-ядро и используется общий игровой frontend: загрузка ROM, игровой цикл, вывод кадров, экранное управление, физические контроллеры и сохранение/загрузка состояния. Реальную совместимость конкретных ROM и работу звука нужно проверить на устройстве."
                                 : (game.system == "Xbox (2001)" || game.system == "Xbox")
                                   ? "Xbox добавлен в библиотеку, но xemu пока не встроен. Для iPhone есть отдельный экспериментальный проект DukeX; интеграция его ядра требует отдельной сборки и адаптации."
                                   : "Файл уже хранится в библиотеке. Для реального запуска нужно собрать и встроить ядро этой платформы, а затем подключить его к frontend. Этот экран пока не запускает эмуляцию.")
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }.padding(15).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 15))
                    }.padding(20)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Готово") { dismiss() }.foregroundStyle(accent) }
            }
            .toolbarBackground(Color.black, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $showingPlayer) {
            MGBAPlayerView(game: game, romURL: fileURL)
        }
        .onAppear {
            guard ["PlayStation", "Game Boy", "Game Boy Color", "Game Boy Advance", "NES", "SNES", "Sega Mega Drive", "Nintendo DS"].contains(game.system) else { return }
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
