import Foundation
import SwiftUI
import UIKit
import AVFoundation
import GameController
import Darwin

// Minimal software-rendered Libretro frontend for mGBA.
// Libretro callbacks are C ABI entry points and must remain non-capturing.
private typealias RetroEnvironment = @convention(c) (UInt32, UnsafeMutableRawPointer?) -> Bool
private typealias RetroVideo = @convention(c) (UnsafeRawPointer?, UInt32, UInt32, size_t) -> Void
private typealias RetroAudioSample = @convention(c) (Int16, Int16) -> Void
private typealias RetroAudioBatch = @convention(c) (UnsafePointer<Int16>?, size_t) -> size_t
private typealias RetroInputPoll = @convention(c) () -> Void
private typealias RetroInputState = @convention(c) (UInt32, UInt32, UInt32, UInt32) -> Int16

private struct RetroGameInfo {
    var path: UnsafePointer<CChar>?
    var data: UnsafeRawPointer?
    var size: size_t
    var meta: UnsafePointer<CChar>?
}
private struct RetroGeometry {
    var baseWidth: UInt32
    var baseHeight: UInt32
    var maxWidth: UInt32
    var maxHeight: UInt32
    var aspectRatio: Float
}
private struct RetroTiming { var fps: Double; var sampleRate: Double }
private struct RetroAVInfo { var geometry: RetroGeometry; var timing: RetroTiming }

private enum MGBAInput {
    static let lock = NSLock()
    static var buttons: UInt16 = 0
    static var frame: CGImage?
    static var frameSize = CGSize(width: 240, height: 160)
    static var message = "Подготовка ядра…"
    static func set(_ bit: UInt16, _ pressed: Bool) {
        lock.lock(); defer { lock.unlock() }
        if pressed { buttons |= bit } else { buttons &= ~bit }
    }
    static func image(_ pointer: UnsafeRawPointer?, _ width: UInt32, _ height: UInt32, _ pitch: size_t) {
        guard let pointer, width > 0, height > 0, width <= 1024, height <= 1024, pitch >= width * 4 else { return }
        let count = pitch * Int(height)
        let data = Data(bytes: pointer, count: count)
        let provider = CGDataProvider(data: data as CFData)
        guard let provider, let image = CGImage(width: Int(width), height: Int(height), bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: Int(pitch), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        lock.lock(); frame = image; frameSize = CGSize(width: CGFloat(width), height: CGFloat(height)); lock.unlock()
    }
}

private let mgbaEnvironmentCallback: RetroEnvironment = { command, data in
    // RETRO_ENVIRONMENT_SET_PIXEL_FORMAT = 10; XRGB8888 = 1.
    guard command == 10, let data else { return false }
    return data.assumingMemoryBound(to: Int32.self).pointee == 1
}
private let mgbaVideoCallback: RetroVideo = { data, width, height, pitch in MGBAInput.image(data, width, height, pitch) }
private let mgbaAudioCallback: RetroAudioSample = { _, _ in }
private let mgbaAudioBatchCallback: RetroAudioBatch = { _, frames in frames }
private let mgbaInputPollCallback: RetroInputPoll = {}
private let mgbaInputStateCallback: RetroInputState = { _, device, index, id in
    guard device == 1, index == 0, id < 16 else { return 0 }
    MGBAInput.lock.lock(); defer { MGBAInput.lock.unlock() }
    return (MGBAInput.buttons & (1 << id)) != 0 ? 1 : 0
}

@MainActor
final class MGBAEmulator: ObservableObject {
    @Published var frame: CGImage?
    @Published var status = "Загрузка mGBA…"
    @Published var fps = 0
    private var handle: UnsafeMutableRawPointer?
    private var runCore: (() -> Void)?
    private var unloadCore: (() -> Void)?
    private var deinitCore: (() -> Void)?
    private var serializeSize: (() -> size_t)?
    private var serialize: ((UnsafeMutableRawPointer?, size_t) -> Bool)?
    private var unserialize: ((UnsafeRawPointer?, size_t) -> Bool)?
    private var saveStateURL: URL?
    private var displayLink: CADisplayLink?
    private var frameCounter = 0
    private var lastFPS = CACurrentMediaTime()
    private var isLoaded = false
    private var gameData: Data?
    private var gamePath: UnsafePointer<CChar>?

    func start(romURL: URL) {
        stop()
        guard ["gba", "gb", "gbc"].contains(romURL.pathExtension.lowercased()) else { status = "Формат ROM не поддерживается"; return }
        guard let coreURL = Bundle.main.url(forResource: "mgba_libretro_ios", withExtension: "dylib", subdirectory: "Frameworks") else {
            status = "Ядро mGBA не найдено в приложении"; return
        }
        do { gameData = try Data(contentsOf: romURL, options: .mappedIfSafe) }
        catch { status = "Не удалось прочитать ROM: \(error.localizedDescription)"; return }
        guard let data = gameData, !data.isEmpty else { status = "ROM пустой"; return }
        handle = dlopen(coreURL.path, RTLD_NOW | RTLD_LOCAL)
        guard let handle else { status = "Ошибка загрузки ядра: \(dlerror().map { String(cString: $0) } ?? "unknown")"; return }

        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            guard let pointer = name.withCString({ dlsym(handle, $0) }) else { return nil }
            return unsafeBitCast(pointer, to: type)
        }
        guard let api = symbol("retro_api_version", as: (@convention(c) () -> UInt32).self),
              let setEnv = symbol("retro_set_environment", as: (@convention(c) (RetroEnvironment?) -> Void).self),
              let setVideo = symbol("retro_set_video_refresh", as: (@convention(c) (RetroVideo?) -> Void).self),
              let setAudio = symbol("retro_set_audio_sample", as: (@convention(c) (RetroAudioSample?) -> Void).self),
              let setAudioBatch = symbol("retro_set_audio_sample_batch", as: (@convention(c) (RetroAudioBatch?) -> Void).self),
              let setPoll = symbol("retro_set_input_poll", as: (@convention(c) (RetroInputPoll?) -> Void).self),
              let setInput = symbol("retro_set_input_state", as: (@convention(c) (RetroInputState?) -> Void).self),
              let initialize = symbol("retro_init", as: (@convention(c) () -> Void).self),
              let load = symbol("retro_load_game", as: (@convention(c) (UnsafeRawPointer?) -> Bool).self),
              let run = symbol("retro_run", as: (@convention(c) () -> Void).self),
              let unload = symbol("retro_unload_game", as: (@convention(c) () -> Void).self),
              let deinitialize = symbol("retro_deinit", as: (@convention(c) () -> Void).self),
              let getSerializeSize = symbol("retro_serialize_size", as: (@convention(c) () -> size_t).self),
              let serializeState = symbol("retro_serialize", as: (@convention(c) (UnsafeMutableRawPointer?, size_t) -> Bool).self),
              let unserializeState = symbol("retro_unserialize", as: (@convention(c) (UnsafeRawPointer?, size_t) -> Bool).self) else {
            status = "В ядре отсутствуют необходимые функции Libretro"; dlclose(handle); self.handle = nil; return
        }
        guard api() == 1 else { status = "Несовместимая версия Libretro API"; dlclose(handle); self.handle = nil; return }

        setEnv(mgbaEnvironmentCallback)
        setVideo(mgbaVideoCallback)
        setAudio(mgbaAudioCallback)
        setAudioBatch(mgbaAudioBatchCallback)
        setPoll(mgbaInputPollCallback)
        setInput(mgbaInputStateCallback)
        initialize()

        let path = strdup(romURL.path)
        gamePath = UnsafePointer(path)
        let loaded = data.withUnsafeBytes { bytes -> Bool in
            var game = RetroGameInfo(path: gamePath, data: bytes.baseAddress, size: data.count, meta: nil)
            return withUnsafePointer(to: &game) { load(UnsafeRawPointer($0)) }
        }
        guard loaded else {
            deinitialize(); free(path); gamePath = nil; dlclose(handle); self.handle = nil
            status = "mGBA не смог загрузить этот ROM"; return
        }
        runCore = run; unloadCore = unload; deinitCore = deinitialize
        serializeSize = getSerializeSize; serialize = serializeState; unserialize = unserializeState
        let states = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("SaveStates", isDirectory: true)
        try? FileManager.default.createDirectory(at: states, withIntermediateDirectories: true)
        saveStateURL = states.appendingPathComponent(romURL.deletingPathExtension().lastPathComponent + ".state")
        isLoaded = true
        status = "Игра запущена"
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFramesPerSecond = 60
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func step() {
        guard isLoaded else { return }
        runCore?()
        MGBAInput.lock.lock(); let image = MGBAInput.frame; MGBAInput.lock.unlock()
        if let image { frame = image }
        frameCounter += 1
        let now = CACurrentMediaTime()
        if now - lastFPS >= 1 { fps = frameCounter; frameCounter = 0; lastFPS = now }
    }

    func setButton(_ id: UInt16, pressed: Bool) { MGBAInput.set(id, pressed) }

    func saveGameState() {
        guard isLoaded, let size = serializeSize?(), size > 0, size <= 64 * 1024 * 1024,
              let serialize, let saveStateURL else { status = "Сохранение состояния недоступно"; return }
        var data = Data(count: size)
        let success = data.withUnsafeMutableBytes { bytes in serialize(bytes.baseAddress, size) }
        guard success else { status = "Не удалось сохранить состояние"; return }
        do { try data.write(to: saveStateURL, options: .atomic); status = "Состояние сохранено" }
        catch { status = "Ошибка сохранения: \(error.localizedDescription)" }
    }

    func loadGameState() {
        guard isLoaded, let unserialize, let saveStateURL,
              let data = try? Data(contentsOf: saveStateURL), !data.isEmpty else {
            status = "Файл сохранения состояния не найден"; return
        }
        let success = data.withUnsafeBytes { bytes in unserialize(bytes.baseAddress, data.count) }
        status = success ? "Состояние загружено" : "Не удалось загрузить состояние"
    }

    func stop() {
        displayLink?.invalidate(); displayLink = nil
        if isLoaded { unloadCore?(); deinitCore?() }
        isLoaded = false; runCore = nil; unloadCore = nil; deinitCore = nil
        serializeSize = nil; serialize = nil; unserialize = nil; saveStateURL = nil
        if let path = gamePath { free(UnsafeMutablePointer(mutating: path)); gamePath = nil }
        gameData = nil
        if let handle { dlclose(handle); self.handle = nil }
        frame = nil; fps = 0; status = "Эмулятор остановлен"
    }

    deinit { displayLink?.invalidate() }
}

struct MGBAPlayerView: View {
    let game: PocketGame
    let romURL: URL
    @Environment(\.dismiss) private var dismiss
    @StateObject private var emulator = MGBAEmulator()
    @State private var showControls = true
    private let accent = Color(red: 0.94, green: 0.12, blue: 0.16)

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 10) {
                HStack {
                    Button { emulator.stop(); dismiss() } label: { Label("Назад", systemImage: "chevron.left").font(.system(size: 13, weight: .semibold)) }
                    Spacer()
                    Text(game.title).font(.system(size: 14, weight: .bold)).lineLimit(1)
                    Spacer()
                    Button { emulator.saveGameState() } label: { Image(systemName: "square.and.arrow.down").font(.system(size: 16)) }
                    Button { emulator.loadGameState() } label: { Image(systemName: "arrow.down.to.line").font(.system(size: 16)) }
                    Button { showControls.toggle() } label: { Image(systemName: "gamecontroller").font(.system(size: 17)) }
                }.foregroundStyle(.white).padding(.horizontal, 16).padding(.top, 10)
                ZStack {
                    Color(red: 0.04, green: 0.04, blue: 0.05)
                    if let frame = emulator.frame {
                        Image(decorative: frame, scale: 1).resizable().interpolation(.none).aspectRatio(3/2, contentMode: .fit)
                    } else {
                        VStack(spacing: 8) { Image(systemName: "gameboy").font(.system(size: 42)); Text(emulator.status).font(.system(size: 12)).multilineTextAlignment(.center) }
                            .foregroundStyle(.white.opacity(0.65)).padding()
                    }
                }.frame(maxHeight: .infinity).clipShape(RoundedRectangle(cornerRadius: 10))
                if showControls {
                    HStack(alignment: .center) {
                        VStack(spacing: 7) {
                            padRow([("arrow.up", 4)])
                            HStack(spacing: 22) { padButton("arrow.left", 6); padButton("arrow.right", 7) }
                            padRow([("arrow.down", 5)])
                        }
                        Spacer()
                        HStack(spacing: 12) { padButton("minus", 2); padButton("plus", 3) }
                        Spacer()
                        HStack(spacing: 12) { padButton("b", 0); padButton("a", 8) }
                    }.padding(.horizontal, 18).padding(.vertical, 12)
                }
                HStack { Text(emulator.status); Spacer(); Text("\(emulator.fps) FPS") }.font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.5)).padding(.horizontal, 16).padding(.bottom, 8)
            }
        }
        .statusBarHidden()
        .onAppear { emulator.start(romURL: romURL) }
        .onDisappear { emulator.stop() }
    }

    private func padRow(_ items: [(String, UInt16)]) -> some View { HStack { ForEach(items, id: \.1) { item in padButton(item.0, item.1) } } }
    private func padButton(_ symbol: String, _ id: UInt16) -> some View {
        Button {} label: { Text(symbol.count == 1 ? symbol.uppercased() : "").overlay(Image(systemName: symbol.count == 1 ? "" : symbol)).font(.system(size: 15, weight: .bold)).foregroundStyle(.white).frame(width: 48, height: 48).background(.white.opacity(0.13), in: Circle()) }
            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in emulator.setButton(id, pressed: true) }.onEnded { _ in emulator.setButton(id, pressed: false) })
    }
}
