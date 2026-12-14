// SPDX-License-Identifier: GPL-3.0-or-later
// First real Swift-to-PCSX2 calls: AVAudioSession + SDL3 audio/gamepad, then
// the app-owned PCSX2 filesystem bootstrap. VM/game boot remains intentionally gated.
import Foundation
import SwiftUI

@MainActor
final class PS2RuntimeController: ObservableObject {
    @Published private(set) var status = "Подготовка нативного ядра PS2…"
    private var didStart = false

    func initializeIfNeeded() {
        guard !didStart else { return }
        didStart = true

        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0]
        let dataRoot = applicationSupport
            .appendingPathComponent("POCKETSTATION", isDirectory: true)
            .appendingPathComponent("PS2", isDirectory: true)
        guard let resourcesRoot = Bundle.main.resourceURL?
            .appendingPathComponent("PS2", isDirectory: true) else {
            status = "Не найдена папка ресурсов PCSX2 в приложении."
            return
        }

        status = "Проверка нативной библиотеки и ресурсов PCSX2…"
        Task.detached(priority: .userInitiated) {
            var errorBuffer = [CChar](repeating: 0, count: 1024)
            let platformResult = errorBuffer.withUnsafeMutableBufferPointer { buffer in
                ps2_host_initialize_platform(buffer.baseAddress, buffer.count)
            }
            if platformResult == 0 {
                let platformError = errorBuffer.withUnsafeBufferPointer { buffer in
                    guard let base = buffer.baseAddress, base.pointee != 0 else { return "SDL3/AVAudioSession initialization failed." }
                    return String(cString: base)
                }
                await MainActor.run {
                    self.status = "Ошибка запуска аудиохоста PS2: \(platformError)"
                }
                return
            }

            let result = dataRoot.path.withCString { dataPath in
                resourcesRoot.path.withCString { resourcePath in
                    errorBuffer.withUnsafeMutableBufferPointer { buffer in
                        ps2_host_initialize(dataPath, resourcePath, buffer.baseAddress, buffer.count)
                    }
                }
            }
            let detail = errorBuffer.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress, base.pointee != 0 else { return "" }
                return String(cString: base)
            }

            await MainActor.run {
                if result != 0 {
                    self.status = "Нативное ядро и SDL3 audio/gamepad инициализированы; папки PCSX2 готовы. Запуск игры пока закрыт — обработка контроллера и VM lifecycle ещё не подключены."
                } else {
                    self.status = detail.isEmpty
                        ? "Не удалось инициализировать нативное ядро PS2."
                        : "Ошибка инициализации PS2: \(detail)"
                }
            }
        }
    }
}

struct PS2NativeBootstrapStatusView: View {
    @StateObject private var controller = PS2RuntimeController()

    var body: some View {
        Text(controller.status)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onAppear { controller.initializeIfNeeded() }
    }
}
