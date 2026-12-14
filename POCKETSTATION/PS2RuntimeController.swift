// SPDX-License-Identifier: GPL-3.0-or-later
// Native PCSX2 runtime lifecycle for POCKETSTATION. BIOS and game images remain
// user-supplied; the app never bundles copyrighted firmware or game data.
import Foundation
import SwiftUI

@MainActor
final class PS2RuntimeController: ObservableObject {
    @Published private(set) var status = "PCSX2 готов к инициализации."
    @Published private(set) var isStarting = false
    @Published private(set) var isRunning = false

    private var didInitialize = false
    private var operationTask: Task<Void, Never>?

    private var dataRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("POCKETSTATION", isDirectory: true)
            .appendingPathComponent("PS2", isDirectory: true)
    }

    private var biosFolder: URL {
        dataRoot.appendingPathComponent("BIOS", isDirectory: true)
    }

    private var resourcesRoot: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("PS2", isDirectory: true)
    }

    func startGame(at discURL: URL, fastBoot: Bool) {
        guard !isStarting, !isRunning, operationTask == nil else { return }
        guard let resourcesRoot else {
            status = "В IPA отсутствует папка ресурсов PCSX2."
            return
        }
        let biosFiles = ((try? FileManager.default.contentsOfDirectory(
            at: biosFolder, includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []).filter {
            let size = (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return ($0.pathExtension.lowercased() == "bin" || $0.pathExtension.lowercased() == "rom")
                && size >= 512 * 1024 && size <= 16 * 1024 * 1024
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        guard let bios = biosFiles.first else {
            status = "Сначала импортируй собственный BIOS PS2 в Настройки → PlayStation 2 BIOS."
            return
        }

        isStarting = true
        status = "Запуск SDL3, подготовка PCSX2 и проверка BIOS…"
        let dataPath = dataRoot.path
        let resourcePath = resourcesRoot.path
        let biosName = bios.lastPathComponent
        let discPath = discURL.path

        operationTask = Task.detached(priority: .userInitiated) { [weak self] in
            var errorBuffer = [CChar](repeating: 0, count: 2048)
            func errorText() -> String {
                errorBuffer.withUnsafeBufferPointer { buffer in
                    guard let base = buffer.baseAddress, base.pointee != 0 else {
                        return "Неизвестная ошибка нативного ядра."
                    }
                    return String(cString: base)
                }
            }

            if ps2_host_initialize_platform(errorBuffer.withUnsafeMutableBufferPointer { $0.baseAddress }, errorBuffer.count) == 0 {
                let message = errorText()
                await MainActor.run {
                    self?.status = "Ошибка SDL3/AVAudioSession: \(message)"
                    self?.isStarting = false
                    self?.operationTask = nil
                }
                return
            }

            let initialized = dataPath.withCString { data in
                resourcePath.withCString { resources in
                    ps2_host_initialize(data, resources, errorBuffer.withUnsafeMutableBufferPointer { $0.baseAddress }, errorBuffer.count)
                }
            }
            guard initialized != 0 else {
                let message = errorText()
                ps2_host_shutdown_platform()
                await MainActor.run {
                    self?.status = "Ошибка инициализации PCSX2: \(message)"
                    self?.isStarting = false
                    self?.operationTask = nil
                }
                return
            }

            let prepared = ps2_host_prepare_runtime(errorBuffer.withUnsafeMutableBufferPointer { $0.baseAddress }, errorBuffer.count)
            guard prepared != 0 else {
                let message = errorText()
                ps2_host_shutdown_platform()
                await MainActor.run {
                    self?.status = "Не удалось подготовить PCSX2: \(message)"
                    self?.isStarting = false
                    self?.operationTask = nil
                }
                return
            }

            let selectedBIOS = biosName.withCString { name in
                ps2_host_select_bios(name, errorBuffer.withUnsafeMutableBufferPointer { $0.baseAddress }, errorBuffer.count)
            }
            guard selectedBIOS != 0 else {
                let message = errorText()
                ps2_host_shutdown_platform()
                await MainActor.run {
                    self?.status = "BIOS не принят PCSX2: \(message)"
                    self?.isStarting = false
                    self?.operationTask = nil
                }
                return
            }

            let started = discPath.withCString { path in
                ps2_host_start_game(path, fastBoot, errorBuffer.withUnsafeMutableBufferPointer { $0.baseAddress }, errorBuffer.count)
            }
            guard started != 0 else {
                let message = errorText()
                ps2_host_shutdown_platform()
                await MainActor.run {
                    self?.status = "Не удалось запустить игру: \(message)"
                    self?.isStarting = false
                    self?.operationTask = nil
                }
                return
            }

            await MainActor.run {
                self?.isStarting = false
                self?.isRunning = true
                self?.status = "PCSX2 запущен. Ожидание состояния виртуальной машины…"
            }

            while !Task.isCancelled {
                await MainActor.run { ps2_host_pump_events() }
                let state = ps2_host_state()
                if state == PS2_HOST_STOPPED || state == PS2_HOST_FAILED {
                    break
                }
                try? await Task.sleep(for: .milliseconds(16))
            }

            await MainActor.run {
                ps2_host_shutdown_platform()
                self?.isRunning = false
                self?.isStarting = false
                self?.operationTask = nil
                self?.status = "Эмуляция остановлена, SDL3 и аудиосессия освобождены."
            }
        }
    }

    func stopGame() {
        guard isStarting || isRunning else { return }
        status = "Остановка PS2 и освобождение ресурсов…"
        isStarting = false
        let task = Task.detached(priority: .userInitiated) {
            ps2_host_request_stop()
            ps2_host_join()
            await MainActor.run {
                ps2_host_shutdown_platform()
                self.isRunning = false
                self.isStarting = false
                self.operationTask = nil
                self.status = "PS2 остановлена. Ресурсы освобождены."
            }
        }
        operationTask = task
    }
}

struct PS2RuntimePanel: View {
    let gameURL: URL
    @AppStorage("ps_fastBoot") private var fastBoot = true
    @StateObject private var controller = PS2RuntimeController()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PS2MetalHostView()
                .frame(height: 210)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.1), lineWidth: 1))

            Text(controller.status)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            Toggle("Быстрый запуск", isOn: $fastBoot)
                .font(.system(size: 12, weight: .medium))
                .tint(.red)
                .disabled(controller.isStarting || controller.isRunning)

            if controller.isRunning || controller.isStarting {
                Button(role: .destructive) {
                    controller.stopGame()
                } label: {
                    Label(controller.isStarting ? "Отменить / остановить" : "Остановить игру", systemImage: "stop.fill")
                        .font(.system(size: 14, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(13)
                        .background(Color.red.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
                }
                .disabled(controller.isStarting && !controller.isRunning)
            } else {
                Button {
                    controller.startGame(at: gameURL, fastBoot: fastBoot)
                } label: {
                    Label("Запустить PS2", systemImage: "play.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(14)
                        .background(Color.red, in: RoundedRectangle(cornerRadius: 12))
                }
                .disabled(!FileManager.default.fileExists(atPath: gameURL.path))
            }
        }
        .onDisappear {
            if controller.isRunning {
                controller.stopGame()
            }
        }
    }
}
