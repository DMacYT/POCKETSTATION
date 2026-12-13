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
    static var frameSkip = "Выкл."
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
    static let three = strdup("3")!
    static func value(for key: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
        guard let key else { return nil }
        let name = String(cString: key)
        switch name {
        case "pcsx_rearmed_frameskip_type":
            return UnsafePointer(frameSkip == "Авто" ? auto : (frameSkip == "Выкл." ? disabled : fixed))
        case "pcsx_rearmed_gpu_thread_rendering":
            return UnsafePointer(["Производительность", "Суперпроизводительность"].contains(selected) ? enabled : auto)
        case "pcsx_rearmed_dithering":
            return UnsafePointer(selected == "Качество" ? force : ((selected == "Производительность" || selected == "Суперпроизводительность") ? disabled : enabled))
        case "pcsx_rearmed_rgb32_output":
            return UnsafePointer(selected == "Качество" || selected == "Баланс" ? enabled : disabled)
        case "pcsx_rearmed_frameskip_interval":
            return UnsafePointer(frameSkip == "3" ? three : (frameSkip == "2" ? two : one))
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

private enum RetroCoreContext {
    static var system = ""
    static var profile = GameSettingsProfile.defaults(for: "Game Boy Advance")
}

private enum PPSSPPOptions {
    static let resolutionKey = strdup("ppsspp_internal_resolution")!
    static let resolutionDescription = strdup("Rendering Resolution; 480x272|960x544|1440x816|1920x1088|2400x1360|2880x1632|3360x1904|3840x2176|4320x2448|4800x2720")!
    static let frameskipKey = strdup("ppsspp_frameskip")!
    static let frameskipDescription = strdup("Frameskip; disabled|1|2|3|4|5|6|7|8")!
    static let textureKey = strdup("ppsspp_texture_filtering")!
    static let textureDescription = strdup("Texture Filtering; Auto|Nearest|Linear")!
    static let autoFrameskipKey = strdup("ppsspp_auto_frameskip")!
    static let autoFrameskipDescription = strdup("Auto Frameskip; enabled|disabled")!
    static let fastMemoryKey = strdup("ppsspp_fast_memory")!
    static let fastMemoryDescription = strdup("Fast Memory; enabled|disabled")!
    static let textureScaleKey = strdup("ppsspp_texture_scaling_level")!
    static let textureScaleDescription = strdup("Texture Upscaling Level; disabled|2x|3x|4x|5x")!
    static let smart2DKey = strdup("ppsspp_smart_2d_texture_filtering")!
    static let smart2DDescription = strdup("Smart 2D Texture Filtering; enabled|disabled")!
    static let variables: [RetroVariable] = [
        RetroVariable(key: UnsafePointer(resolutionKey), value: UnsafePointer(resolutionDescription)),
        RetroVariable(key: UnsafePointer(frameskipKey), value: UnsafePointer(frameskipDescription)),
        RetroVariable(key: UnsafePointer(textureKey), value: UnsafePointer(textureDescription)),
        RetroVariable(key: UnsafePointer(fastMemoryKey), value: UnsafePointer(fastMemoryDescription)),
        RetroVariable(key: UnsafePointer(autoFrameskipKey), value: UnsafePointer(autoFrameskipDescription)),
        RetroVariable(key: UnsafePointer(textureScaleKey), value: UnsafePointer(textureScaleDescription)),
        RetroVariable(key: UnsafePointer(smart2DKey), value: UnsafePointer(smart2DDescription)),
        RetroVariable(key: nil, value: nil)
    ]
    static let variablesPointer: UnsafePointer<RetroVariable> = {
        let storage = UnsafeMutablePointer<RetroVariable>.allocate(capacity: variables.count)
        for index in variables.indices { storage.advanced(by: index).initialize(to: variables[index]) }
        return UnsafePointer(storage)
    }()
    static let resolution1 = strdup("1x")!
    static let resolution2 = strdup("2x")!
    static let resolution3 = strdup("3x")!
    static let resolution4 = strdup("4x")!
    static let resolution5 = strdup("5x")!
    static let resolution6 = strdup("6x")!
    static let resolution7 = strdup("7x")!
    static let resolution8 = strdup("8x")!
    static let resolution9 = strdup("9x")!
    static let resolution10 = strdup("10x")!
    static let off = strdup("disabled")!
    static let one = strdup("1")!
    static let two = strdup("2")!
    static let three = strdup("3")!
    static let auto = strdup("Auto")!
    static let nearest = strdup("Nearest")!
    static let linear = strdup("Linear")!
    static let on = strdup("enabled")!
    static let textureScale2 = strdup("2x")!
    static let textureScale3 = strdup("3x")!
    static let textureScale4 = strdup("4x")!
    static let textureScale5 = strdup("5x")!
    static let values: [String: UnsafePointer<CChar>] = [
        "1x": UnsafePointer(strdup("480x272")!), "2x": UnsafePointer(strdup("960x544")!),
        "3x": UnsafePointer(strdup("1440x816")!), "4x": UnsafePointer(strdup("1920x1088")!),
        "5x": UnsafePointer(strdup("2400x1360")!), "6x": UnsafePointer(strdup("2880x1632")!),
        "7x": UnsafePointer(strdup("3360x1904")!), "8x": UnsafePointer(strdup("3840x2176")!),
        "9x": UnsafePointer(strdup("4320x2448")!), "10x": UnsafePointer(strdup("4800x2720")!),
        "Выкл.": UnsafePointer(off), "0": UnsafePointer(off),
        "1": UnsafePointer(one), "2": UnsafePointer(two), "3": UnsafePointer(three),
        "Авто": UnsafePointer(auto), "Автоматически": UnsafePointer(auto),
        "Ближайший": UnsafePointer(nearest), "Линейный": UnsafePointer(linear),
        "On": UnsafePointer(on), "Off": UnsafePointer(off), "enabled": UnsafePointer(on), "disabled": UnsafePointer(off)
    ]
    static func value(for key: String, profile: GameSettingsProfile) -> UnsafePointer<CChar>? {
        switch key {
        case "ppsspp_internal_resolution":
            return values[profile.internalResolution] ?? values["2x"]
        case "ppsspp_frameskip":
            return values[profile.frameSkip == "Авто" ? "Выкл." : profile.frameSkip] ?? values["Выкл."]
        case "ppsspp_auto_frameskip":
            return values[profile.frameSkip == "Авто" ? "enabled" : "disabled"]
        case "ppsspp_texture_filtering":
            return values[profile.textureFilter] ?? values["Авто"]
        case "ppsspp_fast_memory":
            return values[profile.fastMemory ? "enabled" : "disabled"]
        case "ppsspp_texture_scaling_level":
            switch profile.textureScale {
            case "2x": return UnsafePointer(textureScale2)
            case "3x": return UnsafePointer(textureScale3)
            case "4x": return UnsafePointer(textureScale4)
            case "5x": return UnsafePointer(textureScale5)
            default: return UnsafePointer(off)
            }
        case "ppsspp_smart_2d_texture_filtering":
            return values[profile.smart2DFiltering ? "enabled" : "disabled"]
        default:
            return nil
        }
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
        if RetroCoreContext.system == "PlayStation" {
            data.assumingMemoryBound(to: UnsafePointer<RetroVariable>?.self).pointee = PCSXPreset.variablesPointer
            return true
        }
        if RetroCoreContext.system == "PSP" {
            data.assumingMemoryBound(to: UnsafePointer<RetroVariable>?.self).pointee = PPSSPPOptions.variablesPointer
            return true
        }
    }
    if commandID == 15, let data {
        let variable = data.assumingMemoryBound(to: RetroVariableValue.self)
        guard let keyPointer = variable.pointee.key else { return false }
        let key = String(cString: keyPointer)
        if RetroCoreContext.system == "PlayStation", let value = PCSXPreset.value(for: variable.pointee.key) {
            variable.pointee.value = value
            return true
        }
        if RetroCoreContext.system == "PSP", let value = PPSSPPOptions.value(for: key, profile: RetroCoreContext.profile) {
            variable.pointee.value = value
            return true
        }
        return false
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

    func start(romURL: URL, system: String, gameID: UUID) {
        stop()
        let ext = romURL.pathExtension.lowercased()
        let coreName: String
        switch system {
        case "PlayStation": coreName = "pcsx_rearmed_libretro_ios"
        case "PSP": coreName = "ppsspp_libretro_ios"
        case "Nintendo 64": coreName = "mupen64plus_next_libretro_ios"
        case "Game Boy", "Game Boy Color", "Game Boy Advance": coreName = "mgba_libretro_ios"
        case "NES": coreName = "fceumm_libretro_ios"
        case "SNES": coreName = "snes9x_libretro_ios"
        case "Sega Mega Drive", "Game Gear", "Sega Master System", "SG-1000": coreName = "genesis_plus_gx_libretro_ios"
        case "Nintendo DS": coreName = "melondsds_libretro_ios"
        case "Atari 2600": coreName = "stella2014_libretro_ios"
        case "PC Engine": coreName = "mednafen_pce_fast_libretro_ios"
        case "Atari Lynx": coreName = "handy_libretro_ios"
        default:
            switch ext {
            case "gba", "gb", "gbc": coreName = "mgba_libretro_ios"
            case "cue", "iso", "chd", "pbp", "m3u": coreName = "pcsx_rearmed_libretro_ios"
            case "nes": coreName = "fceumm_libretro_ios"
            case "smc", "sfc": coreName = "snes9x_libretro_ios"
            case "md", "gen", "bin", "gg", "sms", "sg": coreName = "genesis_plus_gx_libretro_ios"
            case "nds", "dsi", "ids": coreName = "melondsds_libretro_ios"
            case "n64", "z64", "v64": coreName = "mupen64plus_next_libretro_ios"
            case "a26": coreName = "stella2014_libretro_ios"
            case "pce": coreName = "mednafen_pce_fast_libretro_ios"
            case "lnx": coreName = "handy_libretro_ios"
            case "cso": coreName = "ppsspp_libretro_ios"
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

        let profileKey = "ps_game_profile_\(gameID.uuidString)"
        let loadedProfile: GameSettingsProfile
        if let data = UserDefaults.standard.data(forKey: profileKey),
           let saved = try? JSONDecoder().decode(GameSettingsProfile.self, from: data) {
            loadedProfile = saved
        } else {
            loadedProfile = GameSettingsProfile.defaults(for: system)
        }
        RetroCoreContext.profile = loadedProfile
        PCSXPreset.selected = loadedProfile.performancePreset
        PCSXPreset.frameSkip = loadedProfile.frameSkip
        RetroCoreContext.system = system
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
        guard (1...10).contains(slot), isLoaded, let unserialize,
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
    @State private var customControls: [TouchControlButton] = []
    @State private var profileLoaded = false
    @State private var profileSaveWorkItem: DispatchWorkItem?
    @State private var isEditingControls = false
    @State private var useAnalogTouch = false
    @State private var analogTouchPosition = CGSize.zero
    @State private var virtualPad = true
    @State private var padOpacity = 0.75
    @State private var buttonScale = 1.0
    @State private var showFPS = true
    @State private var runtimeProfile = GameSettingsProfile.defaults(for: "Game Boy Advance")
    @AppStorage("ps_accent") private var accentName = "Красный"
    private var accent: Color { Color(red: 0.94, green: 0.12, blue: 0.16) }

    var body: some View {
        GeometryReader { geometry in
            let isLandscape = geometry.size.width > geometry.size.height
            let screenHeight = isLandscape
                ? max(150, geometry.size.height - 56)
                : min(geometry.size.width / screenAspect, geometry.size.height * 0.40)
            ZStack {
                Color.black.ignoresSafeArea()
                VStack(spacing: isLandscape ? 2 : 8) {
                    HStack(spacing: 13) {
                        Button { emulator.stop(); dismiss() } label: { Label("Назад", systemImage: "chevron.left").font(.system(size: 13, weight: .semibold)) }
                        Spacer(minLength: 4)
                        Text(game.title).font(.system(size: 14, weight: .bold)).lineLimit(1)
                        Spacer(minLength: 4)
                        Menu { ForEach(1...10, id: \.self) { slot in Button("Сохранить в слот \(slot)") { emulator.saveGameState(slot: slot) } } } label: { Image(systemName: "square.and.arrow.down").font(.system(size: 16)) }
                        Menu { ForEach(1...5, id: \.self) { slot in Button("Загрузить слот \(slot)") { emulator.loadGameState(slot: slot) } }; Divider(); Button("Отменить последнюю загрузку") { emulator.restorePreviousState(slot: 1) } } label: { Image(systemName: "arrow.down.to.line").font(.system(size: 16)) }
                        Button { showControlSettings = true } label: { Image(systemName: "slider.horizontal.3").font(.system(size: 16)) }
                        if game.system == "PlayStation", emulator.discCount > 1 {
                            Menu { ForEach(0..<emulator.discCount, id: \.self) { index in Button("Диск \(index + 1)") { emulator.selectDisc(index) } } } label: { Image(systemName: "opticaldiscdrive").font(.system(size: 16)) }
                        }
                        Button { emulator.togglePause() } label: { Image(systemName: emulator.isPaused ? "play.fill" : "pause.fill").font(.system(size: 16)) }
                        Button { showControls.toggle() } label: { Image(systemName: "gamecontroller").font(.system(size: 17)) }
                    }
                    .foregroundStyle(.white).padding(.horizontal, 14).padding(.top, isLandscape ? 2 : 8)
                    Spacer(minLength: isLandscape ? 0 : 6)
                    ZStack {
                        Color(red: 0.04, green: 0.04, blue: 0.05)
                        if let frame = emulator.frame {
                            Image(decorative: frame, scale: 1).resizable()
                                .interpolation(runtimeProfile.displayFilter == "Высокое качество" ? .high : (runtimeProfile.displayFilter == "Сглаживание" ? .medium : .none))
                                .aspectRatio(runtimeProfile.aspectRatio == "Растянуть" ? nil : screenAspect,
                                             contentMode: runtimeProfile.aspectRatio == "Растянуть" ? .fill : .fit)
                                .overlay {
                                    if game.system == "Nintendo DS" {
                                        GeometryReader { screen in
                                            Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0)
                                                .onChanged { value in
                                                    let x = Int16(max(-32767, min(32767, (value.location.x / max(screen.size.width, 1) * 2 - 1) * 32767)))
                                                    let y = Int16(max(-32767, min(32767, (value.location.y / max(screen.size.height, 1) * 2 - 1) * 32767)))
                                                    MGBAInput.setPointer(x: x, y: y, pressed: true)
                                                }.onEnded { _ in MGBAInput.setPointer(x: 0, y: 0, pressed: false) })
                                        }
                                    }
                                }
                        } else {
                            VStack(spacing: 8) { Image(systemName: "gameboy").font(.system(size: 42)); Text(emulator.status).font(.system(size: 12)).multilineTextAlignment(.center) }.foregroundStyle(.white.opacity(0.65)).padding()
                        }
                    }
                    .frame(maxWidth: .infinity).frame(height: screenHeight)
                    .clipShape(RoundedRectangle(cornerRadius: isLandscape ? 0 : 10))
                    if showControls && virtualPad && !isLandscape {
                        CustomTouchController(controls: customControls, opacity: padOpacity, editing: isEditingControls,
                            onButton: { id, pressed in emulator.setButton(id, pressed: pressed) },
                            onAnalog: { x, y in MGBAInput.setAnalog(stick: 0, x: x, y: y) },
                            onChange: { customControls = $0 })
                            .frame(maxWidth: .infinity).frame(height: 176 * buttonScale).padding(.horizontal, 8)
                    }
                    HStack { Text(emulator.status).lineLimit(1); Spacer(); if showFPS { Text("\(emulator.fps) FPS · \(emulator.frameTimeMs, specifier: "%.1f") ms") } }
                        .font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.5)).padding(.horizontal, 14).padding(.bottom, isLandscape ? 2 : 8)
                }
                if isLandscape && showControls && virtualPad {
                    // The touch layer spans the entire landscape display, not just the game image.
                    // Buttons can be dragged into the left and right side gutters.
                    CustomTouchController(controls: customControls, opacity: padOpacity, editing: isEditingControls,
                        onButton: { id, pressed in emulator.setButton(id, pressed: pressed) },
                        onAnalog: { x, y in MGBAInput.setAnalog(stick: 0, x: x, y: y) },
                        onChange: { customControls = $0 })
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .allowsHitTesting(true)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .ignoresSafeArea()
        .statusBarHidden()
        .onAppear {
            loadGameProfile()
            emulator.start(romURL: romURL, system: game.system, gameID: game.id)
        }
        .onChange(of: customControls) { _ in scheduleProfileSave() }
        .onChange(of: padOpacity) { _ in saveGameProfile() }
        .onChange(of: buttonScale) { _ in saveGameProfile() }
        .onChange(of: virtualPad) { _ in saveGameProfile() }
        .onChange(of: showFPS) { _ in saveGameProfile() }
        .onChange(of: showControls) { _ in saveGameProfile() }
        .onDisappear { profileSaveWorkItem?.cancel(); saveGameProfile(); emulator.stop() }
        .sheet(isPresented: $showControlSettings) { controlSettingsSheet }
    }

    private var gameProfileKey: String { "ps_game_profile_\(game.id.uuidString)" }

    private func loadGameProfile() {
        guard !profileLoaded else { return }
        if let data = UserDefaults.standard.data(forKey: gameProfileKey),
           let saved = try? JSONDecoder().decode(GameSettingsProfile.self, from: data) {
            runtimeProfile = saved
            customControls = saved.controls
            padOpacity = saved.opacity
            buttonScale = saved.buttonScale
            virtualPad = saved.virtualPad
            showFPS = saved.showFPS
            showControls = saved.showControls
        } else if let legacyData = UserDefaults.standard.data(forKey: "ps_custom_controls_\(game.id.uuidString)"),
                  let legacyControls = try? JSONDecoder().decode([TouchControlButton].self, from: legacyData) {
            let defaults = GameSettingsProfile.defaults(for: game.system)
            runtimeProfile = defaults
            customControls = legacyControls
            padOpacity = defaults.opacity
            buttonScale = defaults.buttonScale
            virtualPad = defaults.virtualPad
            showFPS = defaults.showFPS
            showControls = defaults.showControls
        } else {
            let defaults = GameSettingsProfile.defaults(for: game.system)
            runtimeProfile = defaults
            customControls = defaults.controls
            padOpacity = defaults.opacity
            buttonScale = defaults.buttonScale
            virtualPad = defaults.virtualPad
            showFPS = defaults.showFPS
        }
        profileLoaded = true
    }

    private func scheduleProfileSave() {
        profileSaveWorkItem?.cancel()
        let work = DispatchWorkItem { saveGameProfile() }
        profileSaveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func saveGameProfile() {
        guard profileLoaded else { return }
        let profile = GameSettingsProfile(controls: customControls, opacity: padOpacity, buttonScale: buttonScale,
            virtualPad: virtualPad, showFPS: showFPS, showControls: showControls,
            performancePreset: runtimeProfile.performancePreset, internalResolution: runtimeProfile.internalResolution,
            frameSkip: runtimeProfile.frameSkip, textureFilter: runtimeProfile.textureFilter, textureScale: runtimeProfile.textureScale,
            smart2DFiltering: runtimeProfile.smart2DFiltering, vsync: runtimeProfile.vsync, threadedVideo: runtimeProfile.threadedVideo, fastMemory: runtimeProfile.fastMemory,
            aspectRatio: runtimeProfile.aspectRatio, displayFilter: runtimeProfile.displayFilter)
        if let data = try? JSONEncoder().encode(profile) { UserDefaults.standard.set(data, forKey: gameProfileKey) }
    }

    private var controlSettingsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    controlEditingSection
                    controlButtonsSection
                    controlDisplaySection
                }
                .padding(20)
            }
            .navigationTitle("Редактор управления")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { showControlSettings = false }
                        .foregroundStyle(.white)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    private var controlEditingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Режим перемещения кнопок", isOn: $isEditingControls)
            Text("Включи режим перемещения и перетаскивай кнопки прямо на игровом экране. Размер каждой кнопки настраивается отдельно.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private var controlButtonsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Кнопки раскладки")
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                addControlMenu
            }
            ForEach($customControls) { $control in
                controlSizeRow(control: $control)
            }
        }
    }

    private var addControlMenu: some View {
        Menu {
            ForEach(TouchControlButton.choices.indices, id: \.self) { index in
                addControlButton(at: index)
            }
        } label: {
            Label("Добавить", systemImage: "plus.circle.fill")
                .foregroundStyle(.white)
        }
    }

    private func addControlButton(at index: Int) -> some View {
        let item = TouchControlButton.choices[index]
        return Button(item.1) {
            let alreadyExists = customControls.contains { existing in
                existing.buttonID == item.0
            }
            guard !alreadyExists else { return }
            let newControl = TouchControlButton(
                id: UUID().uuidString,
                buttonID: item.0,
                label: item.1,
                x: 0.5,
                y: 0.5,
                size: 0.09
            )
            customControls.append(newControl)
        }
    }

    private func controlSizeRow(control: Binding<TouchControlButton>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(control.wrappedValue.label)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("Размер \(Int(control.wrappedValue.size * 1000))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                Button(role: .destructive) {
                    let controlID = control.wrappedValue.id
                    customControls.removeAll { $0.id == controlID }
                } label: {
                    Image(systemName: "trash")
                }
            }
            Slider(value: control.size, in: 0.055...0.20, step: 0.005)
                .tint(.white)
        }
        .padding(10)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
    }

    private var controlDisplaySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Прозрачность")
                .font(.system(size: 14, weight: .semibold))
            Slider(value: $padOpacity, in: 0.25...1.0, step: 0.05)
                .tint(.white)
            Text("\(Int(padOpacity * 100))%")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
            Toggle("Показывать экранное управление", isOn: $virtualPad)
            Toggle("Показывать кнопки во время игры", isOn: $showControls)
            Button("Вернуть стандартную раскладку") {
                customControls = TouchControlButton.defaults(for: game.system)
                isEditingControls = false
            }
            .foregroundStyle(.white)
            .font(.system(size: 14, weight: .semibold))
        }
    }

    private var screenAspect: CGFloat {
        switch runtimeProfile.aspectRatio {
        case "4:3": return 4.0 / 3.0
        case "16:9": return 16.0 / 9.0
        case "16:10": return 16.0 / 10.0
        default: break
        }
        let ext = romURL.pathExtension.lowercased()
        if game.system == "Nintendo DS" { return 2.0 / 3.0 }
        if game.system == "Game Gear" { return 10.0 / 9.0 }
        if game.system == "PSP" { return 16.0 / 9.0 }
        if ext == "gba" { return 3.0 / 2.0 }
        if ext == "gb" || ext == "gbc" { return 10.0 / 9.0 }
        return 4.0 / 3.0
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


