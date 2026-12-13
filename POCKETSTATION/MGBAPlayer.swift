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

private typealias RetroDiskSetEject = @convention(c) (Bool) -> Bool
private typealias RetroDiskGetEject = @convention(c) () -> Bool
private typealias RetroDiskGetIndex = @convention(c) () -> UInt32
private typealias RetroDiskSetIndex = @convention(c) (UInt32) -> Bool
private typealias RetroDiskGetCount = @convention(c) () -> UInt32
private typealias RetroDiskReplace = @convention(c) (UInt32, UnsafeRawPointer?) -> Bool
private typealias RetroDiskAdd = @convention(c) () -> Bool

private struct RetroDiskControlCallbacks {
    var setEjectState: RetroDiskSetEject?
    var getEjectState: RetroDiskGetEject?
    var getImageIndex: RetroDiskGetIndex?
    var setImageIndex: RetroDiskSetIndex?
    var getNumImages: RetroDiskGetCount?
    var replaceImageIndex: RetroDiskReplace?
    var addImageIndex: RetroDiskAdd?
}
private enum RetroDiskControl {
    static var callbacks = RetroDiskControlCallbacks(
        setEjectState: nil, getEjectState: nil, getImageIndex: nil,
        setImageIndex: nil, getNumImages: nil, replaceImageIndex: nil, addImageIndex: nil
    )
    static func reset() {
        callbacks = RetroDiskControlCallbacks(
            setEjectState: nil, getEjectState: nil, getImageIndex: nil,
            setImageIndex: nil, getNumImages: nil, replaceImageIndex: nil, addImageIndex: nil
        )
    }
}

private struct RetroVariable {
    var key: UnsafePointer<CChar>?
    var value: UnsafePointer<CChar>?
}
private struct RetroVariableValue {
    var key: UnsafePointer<CChar>?
    var value: UnsafePointer<CChar>?
}
private enum PCSXPreset {
    static var selected = "Баланс"
    static let frameskipKey = strdup("pcsx_rearmed_frameskip_type")!
    static let threadingKey = strdup("pcsx_rearmed_gpu_thread_rendering")!
    static let ditheringKey = strdup("pcsx_rearmed_dithering")!
    static let rgb32Key = strdup("pcsx_rearmed_rgb32_output")!
    static let intervalKey = strdup("pcsx_rearmed_frameskip_interval")!
    static let frameskipDescription = strdup("Frameskip; disabled|Auto|Fixed Interval")!
    static let threadingDescription = strdup("Threaded Rendering; Auto|disabled|enabled")!
    static let ditheringDescription = strdup("Dithering Pattern; disabled|enabled|Force")!
    static let rgb32Description = strdup("RGB32 output; disabled|enabled")!
    static let intervalDescription = strdup("Frameskip Interval; 1|2|3|4|5|6|7|8|9|10")!
    static let variables: [RetroVariable] = [
        RetroVariable(key: UnsafePointer(frameskipKey), value: UnsafePointer(frameskipDescription)),
        RetroVariable(key: UnsafePointer(threadingKey), value: UnsafePointer(threadingDescription)),
        RetroVariable(key: UnsafePointer(ditheringKey), value: UnsafePointer(ditheringDescription)),
        RetroVariable(key: UnsafePointer(rgb32Key), value: UnsafePointer(rgb32Description)),
        RetroVariable(key: UnsafePointer(intervalKey), value: UnsafePointer(intervalDescription)),
        RetroVariable(key: nil, value: nil)
    ]
    // Keep a permanently allocated C-compatible array. A pointer obtained from
    // Array.withUnsafeBufferPointer must never escape that closure.
    static let variablesPointer: UnsafePointer<RetroVariable> = {
        let values = variables
        let storage = UnsafeMutablePointer<RetroVariable>.allocate(capacity: values.count)
        for index in values.indices {
            storage.advanced(by: index).initialize(to: values[index])
        }
        return UnsafePointer(storage)
    }()
    static let disabled = strdup("disabled")!
    static let auto = strdup("Auto")!
    static let fixed = strdup("Fixed Interval")!
    static let enabled = strdup("enabled")!
    static let force = strdup("Force")!
    static let one = strdup("1")!
    static let two = strdup("2")!
    static func value(for key: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
        guard let key else { return nil }
        let name = String(cString: key)
        switch name {
        case "pcsx_rearmed_frameskip_type":
            return UnsafePointer(selected == "Максимальная скорость" ? fixed : disabled)
        case "pcsx_rearmed_gpu_thread_rendering":
            return UnsafePointer(selected == "Максимальная скорость" ? enabled : auto)
        case "pcsx_rearmed_dithering":
            return UnsafePointer(selected == "Качество" ? force : (selected == "Максимальная скорость" ? disabled : enabled))
        case "pcsx_rearmed_rgb32_output":
            return UnsafePointer(selected == "Качество" ? enabled : disabled)
        case "pcsx_rearmed_frameskip_interval":
            return UnsafePointer(selected == "Максимальная скорость" ? two : one)
        default: return nil
        }
    }
}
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
// Standard Libretro system descriptor. Read before retro_init so the frontend
// knows whether the core expects a file path or in-memory ROM bytes.
private struct RetroSystemInfo {
    var libraryName: UnsafePointer<CChar>?
    var libraryVersion: UnsafePointer<CChar>?
    var validExtensions: UnsafePointer<CChar>?
    var needFullPath: Bool
    var blockExtract: Bool
}


private enum MGBAAudio {
    static let lock = NSLock()
    static let capacity = 131072
    static var samples = [Int16](repeating: 0, count: capacity * 2)
    static var readIndex = 0
    static var writeIndex = 0
    static var available = 0
    static func push(_ pointer: UnsafePointer<Int16>?, _ frames: size_t) -> size_t {
        guard let pointer, frames > 0 else { return 0 }
        lock.lock(); defer { lock.unlock() }
        let incoming = min(Int(frames), capacity)
        let sourceStart = max(0, Int(frames) - capacity)
        let overflow = max(0, available + incoming - capacity)
        if overflow > 0 {
            readIndex = (readIndex + overflow) % capacity
            available -= overflow
        }
        for i in 0..<incoming {
            let destination = (writeIndex + i) % capacity
            let source = (sourceStart + i) * 2
            samples[destination * 2] = pointer[source]
            samples[destination * 2 + 1] = pointer[source + 1]
        }
        writeIndex = (writeIndex + incoming) % capacity
        available += incoming
        return size_t(incoming)
    }
    static func push(left: Int16, right: Int16) {
        lock.lock(); defer { lock.unlock() }
        if available == capacity {
            readIndex = (readIndex + 1) % capacity
            available -= 1
        }
        samples[writeIndex * 2] = left
        samples[writeIndex * 2 + 1] = right
        writeIndex = (writeIndex + 1) % capacity
        available += 1
    }
    static func pull(_ left: UnsafeMutablePointer<Int16>, _ right: UnsafeMutablePointer<Int16>, _ frames: Int) {
        lock.lock(); defer { lock.unlock() }
        for i in 0..<frames {
            if available > 0 {
                left[i] = samples[readIndex * 2]
                right[i] = samples[readIndex * 2 + 1]
                readIndex = (readIndex + 1) % capacity
                available -= 1
            } else {
                left[i] = 0; right[i] = 0
            }
        }
    }
    static func reset() {
        lock.lock(); readIndex = 0; writeIndex = 0; available = 0; lock.unlock()
    }
}

@MainActor
final class MGBAAudioOutput {
    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    func start(sampleRate: Double = 32768) {
        guard source == nil else { return }
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 2, interleaved: false) else { return }
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count >= 2, let l = buffers[0].mData, let r = buffers[1].mData else { return noErr }
            MGBAAudio.pull(l.assumingMemoryBound(to: Int16.self), r.assumingMemoryBound(to: Int16.self), Int(frameCount))
            buffers[0].mDataByteSize = frameCount * 2
            buffers[1].mDataByteSize = frameCount * 2
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
            source = node
        } catch { engine.detach(node) }
    }
    func stop() {
        engine.stop()
        if let source { engine.detach(source); self.source = nil }
        MGBAAudio.reset()
    }
}

private enum MGBAInput {
    static let lock = NSLock()
    static var buttons: UInt16 = 0
    // Libretro analog device: left/right sticks, X/Y axes in signed 16-bit range.
    static var analog = [Int16](repeating: 0, count: 4)
    static var pointerX: Int16 = 0
    static var pointerY: Int16 = 0
    static var pointerPressed = false
    static var frame: CGImage?
    static var frameGeneration: UInt64 = 0
    static var frameSize = CGSize(width: 240, height: 160)
    static var pixelFormat: Int32 = 1
    static var message = "Подготовка ядра…"
    // Callers pass Libretro button IDs (0...15), not bit masks.
    static func set(_ id: UInt16, _ pressed: Bool) {
        guard id < 16 else { return }
        let mask = UInt16(1) << id
        lock.lock(); defer { lock.unlock() }
        if pressed { buttons |= mask } else { buttons &= ~mask }
    }
    static func setPointer(x: Int16, y: Int16, pressed: Bool) {
        lock.lock(); defer { lock.unlock() }
        pointerX = x; pointerY = y; pointerPressed = pressed
    }
    static func setAnalog(stick: Int, x: Float, y: Float) {
        guard (0...1).contains(stick) else { return }
        lock.lock(); defer { lock.unlock() }
        let offset = stick * 2
        analog[offset] = Int16(max(-1, min(1, x)) * 32767)
        analog[offset + 1] = Int16(max(-1, min(1, y)) * 32767)
    }
    static func image(_ pointer: UnsafeRawPointer?, _ width: UInt32, _ height: UInt32, _ pitch: size_t) {
        guard let pointer, width > 0, height > 0, width <= 1024, height <= 1024 else { return }
        let format = pixelFormat
        let sourceBytesPerPixel = format == 1 ? 4 : 2
        let minimumPitch = Int(width) * sourceBytesPerPixel
        guard (0...2).contains(format), pitch >= minimumPitch else { return }
        let outputPitch = Int(width) * 4
        let outputSize = outputPitch * Int(height)
        guard outputSize > 0, outputSize <= 16 * 1024 * 1024, let copied = malloc(outputSize) else { return }
        let output = copied.assumingMemoryBound(to: UInt8.self)
        if format == 1 {
            for row in 0..<Int(height) {
                memcpy(output.advanced(by: row * outputPitch), pointer.advanced(by: row * pitch), outputPitch)
            }
        } else {
            for y in 0..<Int(height) {
                let sourceRow = pointer.advanced(by: y * pitch)
                for x in 0..<Int(width) {
                    let value = sourceRow.load(fromByteOffset: x * 2, as: UInt16.self)
                    let red: UInt8
                    let green: UInt8
                    let blue: UInt8
                    if format == 0 {
                        red = UInt8(((value >> 10) & 0x1F) * 255 / 31)
                        green = UInt8(((value >> 5) & 0x1F) * 255 / 31)
                        blue = UInt8((value & 0x1F) * 255 / 31)
                    } else {
                        red = UInt8(((value >> 11) & 0x1F) * 255 / 31)
                        green = UInt8(((value >> 5) & 0x3F) * 255 / 63)
                        blue = UInt8((value & 0x1F) * 255 / 31)
                    }
                    let offset = y * outputPitch + x * 4
                    output[offset] = blue
                    output[offset + 1] = green
                    output[offset + 2] = red
                    output[offset + 3] = 255
                }
            }
        }
        let provider = CGDataProvider(dataInfo: nil, data: copied, size: outputSize, releaseData: { _, data, _ in
            free(UnsafeMutableRawPointer(mutating: data))
        })
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let provider, let image = CGImage(width: Int(width), height: Int(height), bitsPerComponent: 8, bitsPerPixel: 32,
                                                bytesPerRow: outputPitch, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo,
                                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        lock.lock()
        frame = image
        frameGeneration &+= 1
        frameSize = CGSize(width: CGFloat(width), height: CGFloat(height))
        lock.unlock()
    }
}

private enum RetroCoreDirectories {
    static let system: URL = {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("BIOS", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    static let saves: URL = {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("SaveRAM", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    static let systemCString = strdup(system.path)!
    static let savesCString = strdup(saves.path)!
}
private let mgbaEnvironmentCallback: RetroEnvironment = { command, data in
    // Experimental environment commands carry the 0x10000 flag.
    let commandID = command & 0xFFFF
    // GET_JIT_CAPABLE=74: POCKETSTATION never grants dynamic-code execution on iOS.
    if commandID == 74, let data {
        data.assumingMemoryBound(to: Bool.self).pointee = false
        return true
    }
    // Libretro: SET_DISK_CONTROL_INTERFACE=13, GET_DISK_CONTROL_INTERFACE_VERSION=57,
    // SET_DISK_CONTROL_EXT_INTERFACE=58.
    if commandID == 57, let data {
        data.assumingMemoryBound(to: UInt32.self).pointee = 1
        return true
    }
    if (commandID == 13 || commandID == 58), let data {
        RetroDiskControl.callbacks = data.assumingMemoryBound(to: RetroDiskControlCallbacks.self).pointee
        return true
    }
    // GET_SYSTEM_DIRECTORY=9, SET_PIXEL_FORMAT=10, GET_VARIABLE=15,
    // SET_VARIABLES=16, GET_VARIABLE_UPDATE=17, GET_SAVE_DIRECTORY=31.
    if commandID == 16, let data {
        data.assumingMemoryBound(to: UnsafePointer<RetroVariable>?.self).pointee = PCSXPreset.variablesPointer
        return true
    }
    if commandID == 15, let data {
        let variable = data.assumingMemoryBound(to: RetroVariableValue.self)
        guard let value = PCSXPreset.value(for: variable.pointee.key) else { return false }
        variable.pointee.value = value
        return true
    }
    if commandID == 17, let data {
        data.assumingMemoryBound(to: Bool.self).pointee = false
        return true
    }
    if commandID == 9, let data {
        data.assumingMemoryBound(to: UnsafePointer<CChar>?.self).pointee = UnsafePointer(RetroCoreDirectories.systemCString)
        return true
    }
    if commandID == 31, let data {
        data.assumingMemoryBound(to: UnsafePointer<CChar>?.self).pointee = UnsafePointer(RetroCoreDirectories.savesCString)
        return true
    }
    guard commandID == 10, let data else { return false }
    let requestedFormat = data.assumingMemoryBound(to: Int32.self).pointee
    guard (0...2).contains(requestedFormat) else { return false }
    MGBAInput.pixelFormat = requestedFormat
    return true
}
private let mgbaVideoCallback: RetroVideo = { data, width, height, pitch in MGBAInput.image(data, width, height, pitch) }
private let mgbaAudioCallback: RetroAudioSample = { left, right in MGBAAudio.push(left: left, right: right) }
private let mgbaAudioBatchCallback: RetroAudioBatch = { samples, frames in MGBAAudio.push(samples, frames) }
private let mgbaInputPollCallback: RetroInputPoll = {}
private let mgbaInputStateCallback: RetroInputState = { _, device, index, id in
    MGBAInput.lock.lock(); defer { MGBAInput.lock.unlock() }
    // RETRO_DEVICE_JOYPAD = 1, RETRO_DEVICE_ANALOG = 5.
    if device == 1, index == 0, id < 16 {
        return (MGBAInput.buttons & (1 << id)) != 0 ? 1 : 0
    }
    if device == 5, index < 2, id < 2 {
        return MGBAInput.analog[Int(index * 2 + id)]
    }
    // RETRO_DEVICE_POINTER = 6; X=0, Y=1, PRESSED=2.
    if device == 6, index == 0 {
        switch id {
        case 0: return MGBAInput.pointerX
        case 1: return MGBAInput.pointerY
        case 2: return MGBAInput.pointerPressed ? 1 : 0
        default: return 0
        }
    }
    return 0
}

@MainActor
final class MGBAEmulator: ObservableObject {
    @Published var frame: CGImage?
    @Published var status = "Загрузка mGBA…"
    @Published var fps = 0
    @Published var frameTimeMs = 0.0
    @Published var isPaused = false
    @Published var discCount = 0
    @Published var discIndex = 0
    @Published var discEjected = false
    private var handle: UnsafeMutableRawPointer?
    private var runCore: (() -> Void)?
    private var unloadCore: (() -> Void)?
    private var deinitCore: (() -> Void)?
    private var serializeSize: (() -> size_t)?
    private var serialize: ((UnsafeMutableRawPointer?, size_t) -> Bool)?
    private var unserialize: ((UnsafeRawPointer?, size_t) -> Bool)?
    private var saveStateURL: URL?
    private let audioOutput = MGBAAudioOutput()
    private var controllerObservers: [NSObjectProtocol] = []
    private var displayLink: CADisplayLink?
    private var autoSaveTimer: Timer?
    private var frameCounter = 0
    private var lastFPS = CACurrentMediaTime()
    private var lastStepTime = CACurrentMediaTime()
    private var frameAccumulator = 0.0
    private var coreFPS = 60.0
    private var frameTimeSamples: [Double] = []
    private var frameTimeSampleIndex = 0
    private var frameTimeSampleSum = 0.0
    private var lastPresentedFrameGeneration: UInt64 = 0
    private var isLoaded = false
    private var gameData: Data?
    private var gamePath: UnsafePointer<CChar>?

    func start(romURL: URL, system: String) {
        stop()
        let ext = romURL.pathExtension.lowercased()
        let coreName: String
        switch system {
        case "PlayStation": coreName = "pcsx_rearmed_libretro_ios"
        case "Game Boy", "Game Boy Color", "Game Boy Advance": coreName = "mgba_libretro_ios"
        case "NES": coreName = "fceumm_libretro_ios"
        case "SNES": coreName = "snes9x_libretro_ios"
        case "Sega Mega Drive": coreName = "genesis_plus_gx_libretro_ios"
        case "Nintendo DS": coreName = "melondsds_libretro_ios"
        default:
            switch ext {
            case "gba", "gb", "gbc": coreName = "mgba_libretro_ios"
            case "cue", "iso", "chd", "pbp", "m3u": coreName = "pcsx_rearmed_libretro_ios"
            case "nes": coreName = "fceumm_libretro_ios"
            case "smc", "sfc": coreName = "snes9x_libretro_ios"
            case "md", "gen", "bin": coreName = "genesis_plus_gx_libretro_ios"
            case "nds", "dsi", "ids": coreName = "melondsds_libretro_ios"
            default: status = "Для этой системы ядро пока не подключено"; return
            }
        }
        guard let coreURL = Bundle.main.url(forResource: coreName, withExtension: "dylib", subdirectory: "Frameworks") else {
            status = "Ядро \(coreName) не найдено в приложении"; return
        }
        let isPlayStation = system == "PlayStation"
        gameData = nil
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

        // Ask the core for its loading contract before initializing it. Cores
        // that require_fullpath must receive a path, not a transient Data buffer.
        var systemInfo = RetroSystemInfo(libraryName: nil, libraryVersion: nil,
                                         validExtensions: nil, needFullPath: isPlayStation,
                                         blockExtract: false)
        if let getSystemInfo = symbol("retro_get_system_info", as: (@convention(c) (UnsafeMutableRawPointer?) -> Void).self) {
            withUnsafeMutablePointer(to: &systemInfo) { getSystemInfo(UnsafeMutableRawPointer($0)) }
        }
        if !systemInfo.needFullPath {
            do {
                gameData = try Data(contentsOf: romURL, options: .mappedIfSafe)
            } catch {
                status = "Не удалось прочитать ROM: \(error.localizedDescription)"
                dlclose(handle); self.handle = nil
                return
            }
            guard let data = gameData, !data.isEmpty else {
                status = "ROM пустой"
                dlclose(handle); self.handle = nil
                return
            }
        } else {
            gameData = nil
        }

        PCSXPreset.selected = UserDefaults.standard.string(forKey: "ps_ps1Performance") ?? "Баланс"
        RetroDiskControl.reset()
        MGBAInput.lock.lock()
        MGBAInput.frame = nil
        MGBAInput.frameGeneration = 0
        MGBAInput.pixelFormat = 1
        MGBAInput.lock.unlock()
        setEnv(mgbaEnvironmentCallback)
        setVideo(mgbaVideoCallback)
        setAudio(mgbaAudioCallback)
        setAudioBatch(mgbaAudioBatchCallback)
        setPoll(mgbaInputPollCallback)
        setInput(mgbaInputStateCallback)
        initialize()

        // Libretro lifecycle: retro_get_system_av_info must not be called
        // until retro_load_game succeeds. mGBA dereferences its active core
        // instance here; querying it immediately after retro_init can crash.
        var avInfo = RetroAVInfo(
            geometry: RetroGeometry(baseWidth: 0, baseHeight: 0, maxWidth: 0, maxHeight: 0, aspectRatio: 0),
            timing: RetroTiming(fps: 60, sampleRate: isPlayStation ? 44100 : 32768)
        )
        let getAVInfo = symbol("retro_get_system_av_info", as: (@convention(c) (UnsafeMutableRawPointer?) -> Void).self)

        guard let path = strdup(romURL.path) else {
            deinitialize()
            dlclose(handle); self.handle = nil
            status = "Не удалось подготовить путь к ROM"
            return
        }
        gamePath = UnsafePointer(path)
        let loaded: Bool
        if systemInfo.needFullPath {
            var game = RetroGameInfo(path: gamePath, data: nil, size: 0, meta: nil)
            loaded = withUnsafePointer(to: &game) { load(UnsafeRawPointer($0)) }
        } else if let data = gameData {
            loaded = data.withUnsafeBytes { bytes -> Bool in
                var game = RetroGameInfo(path: gamePath, data: bytes.baseAddress, size: data.count, meta: nil)
                return withUnsafePointer(to: &game) { load(UnsafeRawPointer($0)) }
            }
        } else {
            loaded = false
        }
        guard loaded else {
            deinitialize(); free(path); gamePath = nil; dlclose(handle); self.handle = nil
            status = isPlayStation ? "PCSX-ReARMed не смог открыть образ. Для диска импортируй CUE и связанные BIN-файлы." : "Ядро не смогло загрузить этот ROM"; return
        }
        // Refresh region timing after content load; some cores only know the
        // selected PAL/NTSC mode once the disc or ROM has been opened.
        if let getAVInfo {
            withUnsafeMutablePointer(to: &avInfo) { pointer in
                getAVInfo(UnsafeMutableRawPointer(pointer))
            }
        }
        coreFPS = (avInfo.timing.fps.isFinite && avInfo.timing.fps >= 20 && avInfo.timing.fps <= 120) ? avInfo.timing.fps : 60

        runCore = run; unloadCore = unload; deinitCore = deinitialize
        serializeSize = getSerializeSize; serialize = serializeState; unserialize = unserializeState
        let states = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("SaveStates", isDirectory: true)
        try? FileManager.default.createDirectory(at: states, withIntermediateDirectories: true)
        let gameIdentity = "\(system)_\(romURL.deletingLastPathComponent().lastPathComponent)_\(romURL.lastPathComponent)"
        let safeIdentity = gameIdentity.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: " ", with: "_")
        saveStateURL = states.appendingPathComponent(safeIdentity + ".state")
        isLoaded = true
        refreshDiskStatus()
        audioOutput.start(sampleRate: avInfo.timing.sampleRate.isFinite && avInfo.timing.sampleRate >= 8000 && avInfo.timing.sampleRate <= 96000 ? avInfo.timing.sampleRate : (isPlayStation ? 44100 : 32768))
        connectControllers()
        startAutoSaveTimer()
        status = "Игра запущена"
        lastStepTime = CACurrentMediaTime(); frameAccumulator = 0
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFramesPerSecond = 60
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func step() {
        guard isLoaded, !isPaused else { lastStepTime = CACurrentMediaTime(); return }
        let now = CACurrentMediaTime()
        let delta = min(max(0, now - lastStepTime), 0.1)
        lastStepTime = now
        frameAccumulator = min(frameAccumulator + delta * coreFPS, 2.0)
        let framesToRun = min(Int(frameAccumulator), 2)
        guard framesToRun > 0 else { return }
        frameAccumulator -= Double(framesToRun)
        let emulationStart = CACurrentMediaTime()
        for _ in 0..<framesToRun { runCore?() }
        let elapsedMs = (CACurrentMediaTime() - emulationStart) * 1000
        let frameSample = elapsedMs / Double(framesToRun)
        if frameTimeSamples.count < 30 {
            frameTimeSamples.append(frameSample)
            frameTimeSampleSum += frameSample
        } else {
            frameTimeSampleSum -= frameTimeSamples[frameTimeSampleIndex]
            frameTimeSamples[frameTimeSampleIndex] = frameSample
            frameTimeSampleSum += frameSample
            frameTimeSampleIndex = (frameTimeSampleIndex + 1) % 30
        }
        frameTimeMs = frameTimeSampleSum / Double(frameTimeSamples.count)
        MGBAInput.lock.lock()
        let image = MGBAInput.frame
        let generation = MGBAInput.frameGeneration
        MGBAInput.lock.unlock()
        if generation != lastPresentedFrameGeneration {
            lastPresentedFrameGeneration = generation
            if let image { frame = image }
        }
        frameCounter += framesToRun
        if now - lastFPS >= 1 { fps = frameCounter; frameCounter = 0; lastFPS = now }
    }

    func setButton(_ id: UInt16, pressed: Bool) { MGBAInput.set(id, pressed) }

    func refreshDiskStatus() {
        let callbacks = RetroDiskControl.callbacks
        discCount = Int(callbacks.getNumImages?() ?? 0)
        discIndex = Int(callbacks.getImageIndex?() ?? 0)
        discEjected = callbacks.getEjectState?() ?? false
    }

    func selectDisc(_ index: Int) {
        let callbacks = RetroDiskControl.callbacks
        guard index >= 0, index < Int(callbacks.getNumImages?() ?? 0),
              let eject = callbacks.setEjectState,
              let setIndex = callbacks.setImageIndex else {
            status = "Смена диска этим ядром не поддерживается"
            return
        }
        let wasEjected = callbacks.getEjectState?() ?? false
        guard (wasEjected || eject(true)) else {
            status = "Не удалось открыть виртуальный привод"
            refreshDiskStatus()
            return
        }
        guard setIndex(UInt32(index)) else {
            if !wasEjected { _ = eject(false) }
            status = "Ядро не смогло выбрать диск"
            refreshDiskStatus()
            return
        }
        if !wasEjected, !eject(false) {
            status = "Диск выбран, но привод остался открыт"
        } else {
            status = "Выбран диск \(index + 1) из \(discCount)"
        }
        refreshDiskStatus()
    }

    func togglePause() { isPaused.toggle(); status = isPaused ? "Пауза" : "Игра запущена" }

    private func connectControllers() {
        let center = NotificationCenter.default
        controllerObservers.append(center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.bindController() }
        })
        controllerObservers.append(center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.bindController() }
        })
        controllerObservers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isLoaded,
                      UserDefaults.standard.object(forKey: "ps_autoSave") as? Bool ?? true else { return }
                self.saveGameState(slot: 1, updateStatus: false)
            }
        })
        bindController()
    }

    private func bindController() {
        guard let pad = GCController.controllers().first?.extendedGamepad else {
            MGBAInput.lock.lock()
            MGBAInput.buttons = 0
            MGBAInput.lock.unlock()
            return
        }
        pad.dpad.up.valueChangedHandler = { [weak self] _, value, _ in Task { @MainActor in self?.setButton(4, pressed: value > 0.5) } }
        pad.dpad.down.valueChangedHandler = { [weak self] _, value, _ in Task { @MainActor in self?.setButton(5, pressed: value > 0.5) } }
        pad.dpad.left.valueChangedHandler = { [weak self] _, value, _ in Task { @MainActor in self?.setButton(6, pressed: value > 0.5) } }
        pad.dpad.right.valueChangedHandler = { [weak self] _, value, _ in Task { @MainActor in self?.setButton(7, pressed: value > 0.5) } }
        pad.leftThumbstick.valueChangedHandler = { [weak self] _, x, y in
            Task { @MainActor in
                self?.setButton(6, pressed: x < -0.55)
                self?.setButton(7, pressed: x > 0.55)
                self?.setButton(4, pressed: y > 0.55)
                self?.setButton(5, pressed: y < -0.55)
                MGBAInput.setAnalog(stick: 0, x: x, y: -y)
            }
        }
        pad.rightThumbstick.valueChangedHandler = { _, x, y in
            MGBAInput.setAnalog(stick: 1, x: x, y: -y)
        }
        pad.buttonB.valueChangedHandler = { [weak self] _, _, pressed in Task { @MainActor in self?.setButton(0, pressed: pressed) } }
        pad.buttonA.valueChangedHandler = { [weak self] _, _, pressed in Task { @MainActor in self?.setButton(8, pressed: pressed) } }
        pad.buttonX.valueChangedHandler = { [weak self] _, _, pressed in Task { @MainActor in self?.setButton(9, pressed: pressed) } }
        pad.buttonY.valueChangedHandler = { [weak self] _, _, pressed in Task { @MainActor in self?.setButton(1, pressed: pressed) } }
        pad.leftShoulder.valueChangedHandler = { [weak self] _, _, pressed in Task { @MainActor in self?.setButton(10, pressed: pressed) } }
        pad.rightShoulder.valueChangedHandler = { [weak self] _, _, pressed in Task { @MainActor in self?.setButton(11, pressed: pressed) } }
        pad.leftTrigger.valueChangedHandler = { [weak self] _, value, _ in Task { @MainActor in self?.setButton(12, pressed: value > 0.45) } }
        pad.rightTrigger.valueChangedHandler = { [weak self] _, value, _ in Task { @MainActor in self?.setButton(13, pressed: value > 0.45) } }
        pad.leftThumbstickButton?.valueChangedHandler = { [weak self] _, _, pressed in Task { @MainActor in self?.setButton(14, pressed: pressed) } }
        pad.rightThumbstickButton?.valueChangedHandler = { [weak self] _, _, pressed in Task { @MainActor in self?.setButton(15, pressed: pressed) } }
        pad.buttonOptions?.valueChangedHandler = { [weak self] _, _, pressed in Task { @MainActor in self?.setButton(3, pressed: pressed) } }
        pad.buttonMenu.valueChangedHandler = { [weak self] _, _, pressed in Task { @MainActor in self?.setButton(2, pressed: pressed) } }
    }

    private func stateURL(slot: Int) -> URL? {
        guard let base = saveStateURL else { return nil }
        return base.deletingPathExtension().appendingPathExtension("slot\(slot)").appendingPathExtension("state")
    }

    private func stateBackupURL(slot: Int) -> URL? {
        stateURL(slot: slot)?.appendingPathExtension("previous")
    }

    private func startAutoSaveTimer() {
        autoSaveTimer?.invalidate()
        guard UserDefaults.standard.object(forKey: "ps_autoSave") as? Bool ?? true else { return }
        let minutes = UserDefaults.standard.object(forKey: "ps_saveInterval") as? Double ?? 5.0
        let interval = max(60, min(900, minutes * 60))
        autoSaveTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self, self.isLoaded, !self.isPaused else { return }
            self.saveGameState(slot: 1, updateStatus: false)
        }
    }

    func saveGameState(slot: Int = 1) {
        saveGameState(slot: slot, updateStatus: true)
    }

    private func saveGameState(slot: Int, updateStatus: Bool) {
        guard isLoaded, let size = serializeSize?(), size > 0, size <= 64 * 1024 * 1024,
              let serialize, let url = stateURL(slot: slot) else {
            if updateStatus { status = "Сохранение состояния недоступно" }
            return
        }
        var data = Data(count: size)
        let success = data.withUnsafeMutableBytes { bytes in serialize(bytes.baseAddress, size) }
        guard success else {
            if updateStatus { status = "Не удалось сохранить состояние" }
            return
        }
        do {
            try data.write(to: url, options: .atomic)
            if updateStatus { status = "Слот \(slot) сохранён" }
        } catch {
            if updateStatus { status = "Ошибка сохранения: \(error.localizedDescription)" }
        }
    }

    func loadGameState(slot: Int = 1) {
        guard (1...5).contains(slot), isLoaded, let unserialize,
              let expectedSize = serializeSize?(), expectedSize > 0,
              expectedSize <= 64 * 1024 * 1024,
              let url = stateURL(slot: slot),
              let data = try? Data(contentsOf: url), !data.isEmpty else {
            status = "Слот \(slot) пуст или недоступен"; return
        }
        guard data.count == expectedSize else {
            status = "Слот \(slot) несовместим с текущей версией ядра"
            return
        }
        // Keep the current progress so a mistaken load can be undone.
        if let serialize, let backupURL = stateBackupURL(slot: slot) {
            var backup = Data(count: expectedSize)
            let backedUp = backup.withUnsafeMutableBytes { bytes in serialize(bytes.baseAddress, expectedSize) }
            if backedUp { try? backup.write(to: backupURL, options: .atomic) }
        }
        let success = data.withUnsafeBytes { bytes in unserialize(bytes.baseAddress, data.count) }
        status = success ? "Загружен слот \(slot). Предыдущее состояние сохранено" : "Файл сохранения повреждён или несовместим"
    }

    func restorePreviousState(slot: Int = 1) {
        guard (1...5).contains(slot), isLoaded, let unserialize,
              let expectedSize = serializeSize?(), expectedSize > 0,
              expectedSize <= 64 * 1024 * 1024,
              let url = stateBackupURL(slot: slot),
              let data = try? Data(contentsOf: url), data.count == expectedSize else {
            status = "Предыдущее состояние для слота \(slot) не найдено"
            return
        }
        let success = data.withUnsafeBytes { bytes in unserialize(bytes.baseAddress, data.count) }
        status = success ? "Предыдущее состояние восстановлено" : "Не удалось восстановить предыдущее состояние"
    }
    func stop() {
        autoSaveTimer?.invalidate(); autoSaveTimer = nil
        if isLoaded {
            let autoSave = UserDefaults.standard.object(forKey: "ps_autoSave") as? Bool ?? true
            if autoSave { saveGameState(slot: 1) }
        }
        displayLink?.invalidate(); displayLink = nil
        audioOutput.stop()
        controllerObservers.forEach { NotificationCenter.default.removeObserver($0) }
        controllerObservers.removeAll()
        MGBAInput.lock.lock(); MGBAInput.buttons = 0; MGBAInput.analog = [0, 0, 0, 0]; MGBAInput.pointerPressed = false; MGBAInput.pointerX = 0; MGBAInput.pointerY = 0; MGBAInput.lock.unlock()
        if isLoaded { unloadCore?(); deinitCore?() }
        RetroDiskControl.reset()
        discCount = 0; discIndex = 0; discEjected = false
        isLoaded = false; runCore = nil; unloadCore = nil; deinitCore = nil
        serializeSize = nil; serialize = nil; unserialize = nil; saveStateURL = nil
        if let path = gamePath { free(UnsafeMutablePointer(mutating: path)); gamePath = nil }
        gameData = nil
        if let handle { dlclose(handle); self.handle = nil }
        frame = nil; lastPresentedFrameGeneration = 0; fps = 0; frameTimeMs = 0; frameTimeSamples.removeAll(keepingCapacity: true); frameTimeSampleIndex = 0; frameTimeSampleSum = 0; isPaused = false; status = "Эмулятор остановлен"
    }

    deinit { displayLink?.invalidate() }
}

struct MGBAPlayerView: View {
    let game: PocketGame
    let romURL: URL
    @Environment(\.dismiss) private var dismiss
    @StateObject private var emulator = MGBAEmulator()
    @State private var showControls = true
    @State private var showControlSettings = false
    @State private var useAnalogTouch = false
    @State private var analogTouchPosition = CGSize.zero
    @AppStorage("ps_virtualPad") private var virtualPad = true
    @AppStorage("ps_opacity") private var padOpacity = 0.75
    @AppStorage("ps_buttonScale") private var buttonScale = 1.0
    @AppStorage("ps_fps") private var showFPS = true
    @AppStorage("ps_accent") private var accentName = "Красный"
    private var accent: Color {
        switch accentName {
        case "Синий": return Color(red: 0.20, green: 0.55, blue: 1.0)
        case "Фиолетовый": return Color(red: 0.67, green: 0.38, blue: 1.0)
        case "Зелёный": return Color(red: 0.20, green: 0.78, blue: 0.48)
        default: return Color(red: 0.94, green: 0.12, blue: 0.16)
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { geometry in
            let isLandscape = geometry.size.width > geometry.size.height
            let isGBA = game.system == "Game Boy Advance" || romURL.pathExtension.lowercased() == "gba"
            let screenHeight = isLandscape
                ? max(180, geometry.size.height - 88)
                : min(geometry.size.width / screenAspect, geometry.size.height * 0.40)
            VStack(spacing: isLandscape ? 5 : 8) {
                HStack {
                    Button { emulator.stop(); dismiss() } label: { Label("Назад", systemImage: "chevron.left").font(.system(size: 13, weight: .semibold)) }
                    Spacer()
                    Text(game.title).font(.system(size: 14, weight: .bold)).lineLimit(1)
                    Spacer()
                    Menu {
                        ForEach(1...5, id: \.self) { slot in
                            Button("Сохранить в слот \(slot)") { emulator.saveGameState(slot: slot) }
                        }
                    } label: { Image(systemName: "square.and.arrow.down").font(.system(size: 16)) }
                    Menu {
                        ForEach(1...5, id: \.self) { slot in
                            Button("Загрузить слот \(slot)") { emulator.loadGameState(slot: slot) }
                        }
                        Divider()
                        Button("Отменить последнюю загрузку") { emulator.restorePreviousState(slot: 1) }
                    } label: { Image(systemName: "arrow.down.to.line").font(.system(size: 16)) }
                    Button { showControlSettings = true } label: {
                        Image(systemName: "slider.horizontal.3").font(.system(size: 16))
                    }
                    .accessibilityLabel("Настроить управление")
                    if game.system == "PlayStation", emulator.discCount > 1 {
                        Menu {
                            ForEach(0..<emulator.discCount, id: \.self) { index in
                                Button {
                                    emulator.selectDisc(index)
                                } label: {
                                    if index == emulator.discIndex {
                                        Label("Диск \(index + 1)", systemImage: "checkmark.circle.fill")
                                    } else {
                                        Text("Диск \(index + 1)")
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "opticaldiscdrive").font(.system(size: 16))
                        }
                    }
                    Button { emulator.togglePause() } label: { Image(systemName: emulator.isPaused ? "play.fill" : "pause.fill").font(.system(size: 16)) }
                    Button { showControls.toggle() } label: { Image(systemName: "gamecontroller").font(.system(size: 17)) }
                }.foregroundStyle(.white).padding(.horizontal, 16).padding(.top, 10)
                ZStack {
                    Color(red: 0.04, green: 0.04, blue: 0.05)
                    if let frame = emulator.frame {
                        Image(decorative: frame, scale: 1).resizable().interpolation(.none)
                            .aspectRatio(screenAspect, contentMode: .fit)
                            .overlay {
                                if game.system == "Nintendo DS" {
                                    GeometryReader { geometry in
                                        Color.clear.contentShape(Rectangle())
                                            .gesture(DragGesture(minimumDistance: 0)
                                                .onChanged { value in
                                                    let width = max(geometry.size.width, 1)
                                                    let height = max(geometry.size.height, 1)
                                                    let x = Int16(max(-32767, min(32767, (value.location.x / width * 2 - 1) * 32767)))
                                                    let y = Int16(max(-32767, min(32767, (value.location.y / height * 2 - 1) * 32767)))
                                                    MGBAInput.setPointer(x: x, y: y, pressed: true)
                                                }
                                                .onEnded { _ in MGBAInput.setPointer(x: 0, y: 0, pressed: false) })
                                    }
                                }
                            }
                    } else {
                        VStack(spacing: 8) { Image(systemName: "gameboy").font(.system(size: 42)); Text(emulator.status).font(.system(size: 12)).multilineTextAlignment(.center) }
                            .foregroundStyle(.white.opacity(0.65)).padding()
                    }
                    // Landscape GBA controls are layered over the game viewport,
                    // like PPSSPP. They never consume a separate row below it.
                    if isLandscape && isGBA && showControls && virtualPad {
                        GBATouchController(opacity: padOpacity, scale: buttonScale)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.horizontal, 8)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: screenHeight)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                if showControls && virtualPad {
                    if isGBA {
                        if !isLandscape { gbaControls }
                    } else {
                        HStack(alignment: .center, spacing: 8) {
                            VStack(spacing: 7) {
                                if useAnalogTouch { virtualAnalogStick }
                                else {
                                    padRow([("arrow.up", 4)])
                                    HStack(spacing: 18) { padButton("arrow.left", 6); padButton("arrow.right", 7) }
                                    padRow([("arrow.down", 5)])
                                }
                                Button { useAnalogTouch.toggle(); analogTouchPosition = .zero; MGBAInput.setAnalog(stick: 0, x: 0, y: 0) } label: {
                                    Label(useAnalogTouch ? "ANALOG" : "D-PAD", systemImage: "arrow.left.arrow.right").font(.system(size: 9, weight: .bold))
                                }.foregroundStyle(.white.opacity(0.75))
                            }
                            Spacer(minLength: 4)
                            HStack(spacing: 8) { padButton("minus", 2); padButton("plus", 3) }
                            Spacer(minLength: 4)
                            HStack(spacing: 10) { padButton("b", 0); padButton("a", 8) }
                        }.padding(.horizontal, 12).padding(.vertical, 8).opacity(padOpacity)
                    }
                }
                HStack { Text(emulator.status); Spacer(); if showFPS { Text("\(emulator.fps) FPS · \(emulator.frameTimeMs, specifier: "%.1f") ms") } }.font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.5)).padding(.horizontal, 16).padding(.bottom, 8)
            }
            }
        }
        .statusBarHidden()
        .onAppear { emulator.start(romURL: romURL, system: game.system) }
        .onDisappear { emulator.stop() }
        .sheet(isPresented: $showControlSettings) { controlSettingsSheet }
    }

    private var controlSettingsSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Размер кнопок").font(.system(size: 15, weight: .semibold))
                    Slider(value: $buttonScale, in: 0.65...1.35, step: 0.05)
                    Text("\(Int(buttonScale * 100))%").font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Прозрачность").font(.system(size: 15, weight: .semibold))
                    Slider(value: $padOpacity, in: 0.25...1.0, step: 0.05)
                    Text("\(Int(padOpacity * 100))%").font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                }
                Toggle("Показывать экранное управление", isOn: $virtualPad)
                Toggle("Показывать кнопки во время игры", isOn: $showControls)
                Button("Сбросить настройки") {
                    buttonScale = 1.0
                    padOpacity = 0.75
                    virtualPad = true
                    showControls = true
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(accent)
                Spacer()
            }
            .padding(20)
            .navigationTitle("Управление")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { showControlSettings = false }.foregroundStyle(accent)
                }
            }
        }
        .presentationDetents([.medium])
        .preferredColorScheme(.dark)
    }

    private var screenAspect: CGFloat {
        let ext = romURL.pathExtension.lowercased()
        if game.system == "Nintendo DS" { return 2.0 / 3.0 }
        if ext == "gba" { return 3.0 / 2.0 }
        if ext == "gb" || ext == "gbc" { return 10.0 / 9.0 }
        return 4.0 / 3.0
    }

    private var gbaControls: some View {
        GBATouchController(opacity: padOpacity, scale: buttonScale)
            .frame(maxWidth: .infinity)
            .frame(height: 176 * buttonScale)
            .padding(.horizontal, 8)
    }

    private var virtualAnalogStick: some View {
        GeometryReader { geometry in
            let diameter = min(geometry.size.width, geometry.size.height)
            let radius = diameter * 0.34
            ZStack {
                Circle().fill(.white.opacity(0.10)).overlay(Circle().stroke(.white.opacity(0.22), lineWidth: 1))
                Circle().fill(.white.opacity(0.32)).frame(width: diameter * 0.42, height: diameter * 0.42)
                    .overlay(Circle().stroke(.white.opacity(0.45), lineWidth: 1))
                    .offset(analogTouchPosition)
            }
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let vector = CGVector(dx: value.translation.width, dy: value.translation.height)
                    let length = hypot(vector.dx, vector.dy)
                    let scale = length > radius ? radius / length : 1
                    let point = CGSize(width: vector.dx * scale, height: vector.dy * scale)
                    analogTouchPosition = point
                    MGBAInput.setAnalog(stick: 0, x: Float(point.width / radius), y: Float(-point.height / radius))
                }
                .onEnded { _ in
                    analogTouchPosition = .zero
                    MGBAInput.setAnalog(stick: 0, x: 0, y: 0)
                })
        }
        .frame(width: 92 * buttonScale, height: 92 * buttonScale)
    }

    private func padRow(_ items: [(String, UInt16)]) -> some View { HStack { ForEach(items, id: \.1) { item in padButton(item.0, item.1) } } }
    private func padButton(_ symbol: String, _ id: UInt16) -> some View {
        let isLabel = ["l", "r", "l1", "l2", "r1", "r2"].contains(symbol) || symbol.count == 1
        let title = isLabel ? symbol.uppercased() : ""
        let imageName = isLabel ? "" : symbol
        return ZStack {
            Circle().fill(.white.opacity(0.15))
                .overlay(Circle().stroke(.white.opacity(0.20), lineWidth: 1))
            if isLabel {
                Text(title).font(.system(size: 16, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
            } else {
                Image(systemName: imageName).font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: (symbol == "minus" || symbol == "plus" ? 43 : 54) * buttonScale,
               height: (symbol == "minus" || symbol == "plus" ? 43 : 54) * buttonScale)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in emulator.setButton(id, pressed: true) }
            .onEnded { _ in emulator.setButton(id, pressed: false) })
        .accessibilityLabel(title.isEmpty ? symbol : title)
        .accessibilityAddTraits(.isButton)
    }
}


// A single UIKit touch surface is used for the GBA pad. Unlike independent
// SwiftUI DragGesture instances, UIView receives all simultaneous fingers and
// keeps each finger's button state until that finger leaves the control.
private struct GBATouchController: UIViewRepresentable {
    let opacity: Double
    let scale: Double

    func makeUIView(context: Context) -> GBATouchPadUIKitView {
        let view = GBATouchPadUIKitView()
        view.onButton = { id, pressed in MGBAInput.set(id, pressed) }
        view.isMultipleTouchEnabled = true
        return view
    }

    func updateUIView(_ uiView: GBATouchPadUIKitView, context: Context) {
        uiView.opacityLevel = CGFloat(opacity)
        uiView.scale = CGFloat(scale)
        uiView.setNeedsDisplay()
    }

    static func dismantleUIView(_ uiView: GBATouchPadUIKitView, coordinator: ()) {
        uiView.releaseAllTouches()
        uiView.onButton = nil
    }
}

private final class GBATouchPadUIKitView: UIView {
    var onButton: ((UInt16, Bool) -> Void)?
    var opacityLevel: CGFloat = 0.75
    var scale: CGFloat = 1.0
    private var touchMap: [ObjectIdentifier: Set<UInt16>] = [:]
    private var activeButtons: Set<UInt16> = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        accessibilityLabel = "Экранный геймпад Game Boy Advance"
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isOpaque = false
    }

    func releaseAllTouches() {
        for id in activeButtons { onButton?(id, false) }
        touchMap.removeAll()
        activeButtons.removeAll()
    }

    private func buttons(at point: CGPoint) -> Set<UInt16> {
        let w = max(bounds.width, 1)
        let h = max(bounds.height, 1)
        let x = point.x / w
        let y = point.y / h
        var result = Set<UInt16>()

        // D-pad: directional sectors around the left thumb area.
        let dx = x - 0.19
        let dy = y - 0.59
        let distance = hypot(dx / 0.19, dy / 0.31)
        if distance <= 1.18 {
            if dy < -0.16 { result.insert(4) } // Up
            if dy > 0.16 { result.insert(5) }  // Down
            if dx < -0.10 { result.insert(6) } // Left
            if dx > 0.10 { result.insert(7) }  // Right
        }

        // Action buttons.
        if hypot((x - 0.73) / 0.12, (y - 0.68) / 0.22) <= 1 { result.insert(0) } // B
        if hypot((x - 0.88) / 0.12, (y - 0.48) / 0.22) <= 1 { result.insert(8) } // A

        // Shoulder buttons.
        if y < 0.25 && x < 0.36 { result.insert(10) } // L
        if y < 0.25 && x > 0.64 { result.insert(11) } // R

        // Select / Start.
        if y > 0.79 && x > 0.31 && x < 0.49 { result.insert(2) }
        if y > 0.79 && x >= 0.51 && x < 0.69 { result.insert(3) }
        return result
    }

    private func updateTouch(_ touch: UITouch) {
        let key = ObjectIdentifier(touch)
        let point = touch.location(in: self)
        let next = buttons(at: point)
        if next.isEmpty { touchMap.removeValue(forKey: key) }
        else { touchMap[key] = next }

        var combined = Set<UInt16>()
        for values in touchMap.values { combined.formUnion(values) }
        for id in activeButtons.subtracting(combined) { onButton?(id, false) }
        for id in combined.subtracting(activeButtons) { onButton?(id, true) }
        activeButtons = combined
    }

    private func removeTouch(_ touch: UITouch) {
        touchMap.removeValue(forKey: ObjectIdentifier(touch))
        var combined = Set<UInt16>()
        for values in touchMap.values { combined.formUnion(values) }
        for id in activeButtons.subtracting(combined) { onButton?(id, false) }
        for id in combined.subtracting(activeButtons) { onButton?(id, true) }
        activeButtons = combined
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { updateTouch(touch) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { updateTouch(touch) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { removeTouch(touch) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { removeTouch(touch) }
    }

    private func drawButton(_ context: CGContext, center: CGPoint, radius: CGFloat, label: String) {
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        context.setFillColor(UIColor.white.withAlphaComponent(0.19 * opacityLevel).cgColor)
        context.fillEllipse(in: rect)
        context.setStrokeColor(UIColor.white.withAlphaComponent(0.55 * opacityLevel).cgColor)
        context.setLineWidth(1.4)
        context.strokeEllipse(in: rect)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: radius * 0.88, weight: .heavy),
            .foregroundColor: UIColor.white.withAlphaComponent(opacityLevel)
        ]
        let size = (label as NSString).size(withAttributes: attributes)
        (label as NSString).draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), withAttributes: attributes)
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let w = bounds.width
        let h = bounds.height
        let unit = min(w, h) * 0.105 * scale
        let dpadCenter = CGPoint(x: w * 0.19, y: h * 0.59)
        let dpadRect = CGRect(x: dpadCenter.x - unit * 1.35, y: dpadCenter.y - unit * 1.35, width: unit * 2.7, height: unit * 2.7)
        context.setFillColor(UIColor.white.withAlphaComponent(0.10 * opacityLevel).cgColor)
        context.fillEllipse(in: dpadRect)
        context.setStrokeColor(UIColor.white.withAlphaComponent(0.35 * opacityLevel).cgColor)
        context.setLineWidth(1.2)
        context.strokeEllipse(in: dpadRect)
        drawButton(context, center: CGPoint(x: w * 0.73, y: h * 0.68), radius: unit * 0.78, label: "B")
        drawButton(context, center: CGPoint(x: w * 0.88, y: h * 0.48), radius: unit * 0.78, label: "A")
        drawButton(context, center: CGPoint(x: w * 0.17, y: h * 0.13), radius: unit * 0.55, label: "L")
        drawButton(context, center: CGPoint(x: w * 0.83, y: h * 0.13), radius: unit * 0.55, label: "R")

        let smallAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: max(9, unit * 0.38), weight: .bold),
            .foregroundColor: UIColor.white.withAlphaComponent(opacityLevel)
        ]
        for (label, x) in [("SELECT", 0.40), ("START", 0.60)] {
            let size = (label as NSString).size(withAttributes: smallAttributes)
            (label as NSString).draw(at: CGPoint(x: w * x - size.width / 2, y: h * 0.88 - size.height / 2), withAttributes: smallAttributes)
            let pill = CGRect(x: w * x - unit * 0.72, y: h * 0.88 - unit * 0.25, width: unit * 1.44, height: unit * 0.5)
            context.setStrokeColor(UIColor.white.withAlphaComponent(0.28 * opacityLevel).cgColor)
            context.stroke(pill)
        }
    }
}
