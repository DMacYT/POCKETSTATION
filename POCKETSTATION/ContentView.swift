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
    private let accent = Color(red: 0.94, green: 0.12, blue: 0.16)
    private var visible: [PocketGame] { library.games.filter { (filter == "Все системы" || $0.system == filter) && (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search)) } }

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
        .sheet(item: $selected) { GameDetail(game: $0).environmentObject(library) }
        .confirmationDialog("Выбери платформу", isPresented: $choosingSystem, titleVisibility: .visible) {
            ForEach(library.systems.dropFirst(), id: \\.self) { s in Button(s) { importSystem = s; importing = true } }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { library.importFiles(urls, system: importSystem) }
        }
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
                    Text("\\(library.games.count) игр").font(.system(size: 24, weight: .bold))
                }
                Spacer()
                Menu { ForEach(library.systems, id: \\.self) { s in Button(s) { filter = s } } } label: {
                    Label(filter == "Все системы" ? "Платформы" : filter, systemImage: "chevron.down").font(.system(size: 11, weight: .semibold)).padding(11).background(.white.opacity(0.07), in: Capsule())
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
                ScrollView { LazyVStack(spacing: 9) {
                    ForEach(visible) { game in
                        Button { selected = game } label: { GameRow(game: game, accent: accent) }.buttonStyle(.plain)
                            .contextMenu {
                                Button(game.isFavorite ? "Убрать из избранного" : "В избранное", systemImage: "star") { library.toggleFavorite(game) }
                                Button("Удалить", systemImage: "trash", role: .destructive) { library.delete(game) }
                            }
                    }
                }.padding(.horizontal, 22).padding(.bottom, 20) }
            }
        }.padding(.top, 4)
    }

    private var settingsView: some View {
        ScrollView { VStack(alignment: .leading, spacing: 16) {
            Text("НАСТРОЙКИ").font(.system(size: 10, weight: .bold)).tracking(2).foregroundStyle(.secondary)
            Text("Параметры").font(.system(size: 26, weight: .bold))
            setting("Внешний вид", "Тёмная тема · красный акцент", "paintpalette")
            setting("Библиотека", "Файлы хранятся локально", "internaldrive")
            setting("Эмуляторные ядра", "Будут подключены на следующем этапе", "cpu")
            setting("Версия", "POCKETSTATION 0.1 · Early build", "info.circle")
            Text("Игры и BIOS не входят в приложение. Используй собственные законно полученные копии.").font(.system(size: 12)).foregroundStyle(.secondary)
        }.padding(22) }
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
    @Environment(\\.dismiss) var dismiss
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
