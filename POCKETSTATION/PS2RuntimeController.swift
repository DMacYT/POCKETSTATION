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

    private var cancelRequested = false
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

        cancelRequested = false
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
            func wasCancelled() async -> Bool {
                await MainActor.run { self?.cancelRequested ?? false }
            }
            func finishCancelled(startedVM: Bool) async {
                if startedVM {
                    ps2_host_request_stop()
                    ps2_host_join()
                }
                await MainActor.run {
                    ps2_host_shutdown_platform()
                    self?.cancelRequested = false
                    self?.isStarting = false
                    self?.isRunning = false
                    self?.operationTask = nil
                    self?.status = "Запуск PS2 отменён, ресурсы освобождены."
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

            if await wasCancelled() { await finishCancelled(startedVM: false); return }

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

            if await wasCancelled() { await finishCancelled(startedVM: false); return }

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

            if await wasCancelled() { await finishCancelled(startedVM: false); return }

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

            if await wasCancelled() { await finishCancelled(startedVM: false); return }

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

            if await wasCancelled() { await finishCancelled(startedVM: true); return }

            await MainActor.run {
                self?.isStarting = false
                self?.isRunning = true
                self?.status = "PCSX2 запущен. Ожидание состояния виртуальной машины…"
            }
            if await wasCancelled() { await finishCancelled(startedVM: true); return }

            while !Task.isCancelled {
                await MainActor.run { ps2_host_pump_events() }
                let state = ps2_host_state()
                if state == PS2_HOST_STOPPED || state == PS2_HOST_FAILED {
                    break
                }
                try? await Task.sleep(for: .milliseconds(16))
            }

            let finalState = ps2_host_state()
            ps2_host_join()
            await MainActor.run {
                ps2_host_shutdown_platform()
                self?.isRunning = false
                self?.isStarting = false
                self?.operationTask = nil
                self?.status = finalState == PS2_HOST_FAILED
                    ? "PCSX2 не смог запустить или продолжить игру. Проверь BIOS, образ и журнал приложения."
                    : "Эмуляция остановлена, SDL3 и аудиосессия освобождены."
            }
        }
    }

    func stopGame() {
        guard isStarting || isRunning else { return }
        if isStarting && !isRunning {
            cancelRequested = true
            status = "Отмена запуска PS2…"
            return
        }
        status = "Остановка PS2 и освобождение ресурсов…"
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
    @State private var showingGameScreen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(controller.status)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            Toggle("Быстрый запуск", isOn: $fastBoot)
                .font(.system(size: 12, weight: .medium))
                .tint(.red)

            Button {
                showingGameScreen = true
            } label: {
                Label("Открыть игровой экран PS2", systemImage: "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(14)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 12))
            }
            .disabled(!FileManager.default.fileExists(atPath: gameURL.path))
        }
        .fullScreenCover(isPresented: $showingGameScreen) {
            PS2GameScreen(title: gameURL.deletingPathExtension().lastPathComponent,
                          gameURL: gameURL, fastBoot: fastBoot, controller: controller)
        }
    }
}

private struct PS2GameScreen: View {
    let title: String
    let gameURL: URL
    let fastBoot: Bool
    @ObservedObject var controller: PS2RuntimeController
    @Environment(\.dismiss) private var dismiss
    @State private var shouldDismissAfterStop = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 10) {
                HStack {
                    Text(title)
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(1)
                    Spacer()
                    Button("Закрыть") {
                        if controller.isStarting || controller.isRunning {
                            shouldDismissAfterStop = true
                            controller.stopGame()
                        } else {
                            dismiss()
                        }
                    }
                    .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)

                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.10, green: 0.12, blue: 0.17),
                                    Color(red: 0.035, green: 0.045, blue: 0.065)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    if !controller.isRunning {
                        VStack(spacing: 10) {
                            Image(systemName: "opticaldisc.fill")
                                .font(.system(size: 38, weight: .light))
                                .foregroundStyle(.white.opacity(0.78))
                            Text("PLAYSTATION 2")
                                .font(.system(size: 13, weight: .black, design: .rounded))
                                .tracking(2.4)
                                .foregroundStyle(.white)
                            Text(controller.status)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.62))
                                .multilineTextAlignment(.center)
                                .lineLimit(3)
                                .padding(.horizontal, 22)
                        }
                        .padding(20)
                    }
                    PS2MetalHostView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.12), lineWidth: 1))

                Text(controller.status)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(2)

                PS2TouchControllerView(isEnabled: controller.isRunning)

                if controller.isStarting || controller.isRunning {
                    Button(role: .destructive) {
                        controller.stopGame()
                    } label: {
                        Label(controller.isStarting ? "Отменить запуск" : "Остановить игру",
                              systemImage: "stop.fill")
                            .font(.system(size: 13, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(12)
                            .background(Color.red.opacity(0.18), in: RoundedRectangle(cornerRadius: 11))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(controller.isStarting || controller.isRunning)
        .onAppear { controller.startGame(at: gameURL, fastBoot: fastBoot) }
        .onChange(of: controller.isRunning) { _ in
            if shouldDismissAfterStop && !controller.isRunning && !controller.isStarting {
                dismiss()
            }
        }
        .onChange(of: controller.isStarting) { _ in
            if shouldDismissAfterStop && !controller.isRunning && !controller.isStarting {
                dismiss()
            }
        }
        .onDisappear {
            if controller.isStarting || controller.isRunning {
                controller.stopGame()
            }
        }
    }
}

private struct PS2TouchControllerView: View {
    let isEnabled: Bool

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                PS2TouchButton(label: "L1", button: 6, isEnabled: isEnabled)
                PS2TouchTrigger(label: "L2", axis: 4, isEnabled: isEnabled)
                Spacer(minLength: 4)
                PS2TouchTrigger(label: "R2", axis: 5, isEnabled: isEnabled)
                PS2TouchButton(label: "R1", button: 7, isEnabled: isEnabled)
            }

            HStack(alignment: .center, spacing: 10) {
                VStack(spacing: 4) {
                    PS2TouchButton(label: "↑", button: 10, isEnabled: isEnabled)
                    HStack(spacing: 4) {
                        PS2TouchButton(label: "←", button: 12, isEnabled: isEnabled)
                        PS2TouchButton(label: "↓", button: 11, isEnabled: isEnabled)
                        PS2TouchButton(label: "→", button: 13, isEnabled: isEnabled)
                    }
                }
                Spacer(minLength: 2)
                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        PS2TouchButton(label: "△", button: 3, isEnabled: isEnabled)
                        PS2TouchButton(label: "○", button: 1, isEnabled: isEnabled)
                    }
                    HStack(spacing: 4) {
                        PS2TouchButton(label: "□", button: 2, isEnabled: isEnabled)
                        PS2TouchButton(label: "×", button: 0, isEnabled: isEnabled)
                    }
                }
            }

            HStack(spacing: 8) {
                PS2TouchStick(title: "L-STICK", xAxis: 0, yAxis: 1, isEnabled: isEnabled)
                PS2TouchButton(label: "L3", button: 8, isEnabled: isEnabled, compact: true)
                PS2TouchButton(label: "SELECT", button: 4, isEnabled: isEnabled, compact: true)
                PS2TouchButton(label: "START", button: 5, isEnabled: isEnabled, compact: true)
                PS2TouchButton(label: "R3", button: 9, isEnabled: isEnabled, compact: true)
                PS2TouchStick(title: "R-STICK", xAxis: 2, yAxis: 3, isEnabled: isEnabled)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 13))
        .opacity(isEnabled ? 1 : 0.42)
        .disabled(!isEnabled)
        .onDisappear {
            for button in 0...14 { _ = ps2_host_touch_button(Int32(button), false) }
            for axis in 0...5 { _ = ps2_host_touch_axis(Int32(axis), 0) }
        }
    }
}

private struct PS2TouchButton: View {
    let label: String
    let button: Int
    let isEnabled: Bool
    var compact = false
    @State private var pressed = false

    var body: some View {
        Text(label)
            .font(.system(size: compact ? 8 : 13, weight: .heavy, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: compact ? 43 : 38, height: compact ? 32 : 38)
            .background(pressed ? Color.red.opacity(0.75) : Color.white.opacity(0.12), in: Circle())
            .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: 1))
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard isEnabled, !pressed else { return }
                    pressed = true
                    _ = ps2_host_touch_button(Int32(button), true)
                }
                .onEnded { _ in
                    pressed = false
                    _ = ps2_host_touch_button(Int32(button), false)
                })
            .onDisappear {
                if pressed { _ = ps2_host_touch_button(Int32(button), false) }
                pressed = false
            }
    }
}

private struct PS2TouchTrigger: View {
    let label: String
    let axis: Int
    let isEnabled: Bool
    @State private var pressed = false

    var body: some View {
        Text(label)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(pressed ? Color.red.opacity(0.75) : Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(RoundedRectangle(cornerRadius: 9))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard isEnabled, !pressed else { return }
                    pressed = true
                    _ = ps2_host_touch_axis(Int32(axis), 1)
                }
                .onEnded { _ in
                    pressed = false
                    _ = ps2_host_touch_axis(Int32(axis), 0)
                })
            .onDisappear {
                if pressed { _ = ps2_host_touch_axis(Int32(axis), 0) }
                pressed = false
            }
    }
}

private struct PS2TouchStick: View {
    let title: String
    let xAxis: Int
    let yAxis: Int
    let isEnabled: Bool

    var body: some View {
        VStack(spacing: 3) {
            Text(title).font(.system(size: 7, weight: .bold)).foregroundStyle(.secondary)
            GeometryReader { geometry in
                Circle()
                    .fill(Color.white.opacity(0.10))
                    .overlay(Circle().stroke(.white.opacity(0.16), lineWidth: 1))
                    .overlay(Circle().fill(Color.white.opacity(0.45)).frame(width: 19, height: 19))
                    .contentShape(Circle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard isEnabled else { return }
                            let x = max(-1.0, min(1.0, (value.location.x / geometry.size.width - 0.5) * 2.0))
                            let y = max(-1.0, min(1.0, (value.location.y / geometry.size.height - 0.5) * 2.0))
                            _ = ps2_host_touch_axis(Int32(xAxis), Float(x))
                            _ = ps2_host_touch_axis(Int32(yAxis), Float(y))
                        }
                        .onEnded { _ in
                            _ = ps2_host_touch_axis(Int32(xAxis), 0)
                            _ = ps2_host_touch_axis(Int32(yAxis), 0)
                        })
            }
            .frame(width: 54, height: 54)
        }
        .frame(maxWidth: .infinity)
        .onDisappear {
            _ = ps2_host_touch_axis(Int32(xAxis), 0)
            _ = ps2_host_touch_axis(Int32(yAxis), 0)
        }
    }
}
