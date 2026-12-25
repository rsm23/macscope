import AppKit
import SwiftUI

enum QuickShortcut: String, CaseIterable, Identifiable {
    case desktop, hidden, appearance, lock, cleanLink, sound, displays, keyboard, nextOutput, notes, shelf

    var id: String { rawValue }
    static let defaults: [Self] = [.desktop, .hidden, .appearance, .lock, .cleanLink, .sound]

    var title: String {
        switch self {
        case .desktop: "Desktop icons"
        case .hidden: "Hidden files"
        case .appearance: "Appearance"
        case .lock: "Lock screen"
        case .cleanLink: "Clean link"
        case .sound: "Sound settings"
        case .displays: "Displays"
        case .keyboard: "Keyboard"
        case .nextOutput: "Next output"
        case .notes: "Scratchpads"
        case .shelf: "File shelf"
        }
    }

    var icon: String {
        switch self {
        case .desktop: "desktopcomputer"
        case .hidden: "eye"
        case .appearance: "circle.lefthalf.filled"
        case .lock: "lock"
        case .cleanLink: "link"
        case .sound: "speaker.wave.2"
        case .displays: "display"
        case .keyboard: "keyboard"
        case .nextOutput: "hifispeaker"
        case .notes: "note.text"
        case .shelf: "tray"
        }
    }

    var module: UtilityFeatureModule? {
        switch self {
        case .cleanLink, .shelf: .clipboard
        case .notes: .notes
        default: nil
        }
    }

    static func pins(from stored: String) -> [Self] {
        var seen = Set<Self>()
        let pins = stored.split(separator: "|").compactMap { Self(rawValue: String($0)) }
            .filter { seen.insert($0).inserted }
        return pins.isEmpty ? defaults : pins
    }

    static func available(disabled: String) -> [Self] {
        let hidden = UtilityFeatureStore.disabledModules(from: disabled)
        return allCases.filter { action in action.module.map { !hidden.contains($0) } ?? true }
    }
}

struct MenuBarQuickPanel: View {
    let model: AppModel
    let openUtilities: () -> Void
    @Environment(\.openWindow) private var openWindow
    @State private var confirmation: Confirmation?
    @AppStorage(UtilityFeatureStore.disabledKey) private var disabledModules = ""
    @AppStorage("quickPanel.shortcuts") private var storedPins = ""

    private enum Confirmation { case trash, volumes }
    private var toggles: QuickToggleService { model.quickToggles }
    private var available: [QuickShortcut] { QuickShortcut.available(disabled: disabledModules) }
    private var pins: [QuickShortcut] {
        let saved = QuickShortcut.pins(from: storedPins)
        return saved.contains(where: available.contains) ? saved : saved + QuickShortcut.defaults.filter(available.contains)
    }
    private var visible: [QuickShortcut] { pins.filter(available.contains) }
    private var hasCapture: Bool { UtilityFeatureStore.isEnabled(.capture, stored: disabledModules) }
    private var hasPower: Bool { UtilityFeatureStore.isEnabled(.power, stored: disabledModules) }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                QuickTimerControl(timer: model.quickTimer)
                if hasPower {
                    QuickAwakeControl(
                        service: model.keepAwake,
                        charge: model.menuBarPresentation.batteryPercent,
                        health: model.menuBarPresentation.batteryHealthPercent
                    )
                }
            }
            if let update = model.appUpdater.availableUpdate {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(MacScopeTheme.accent)
                    Text("MacScope \(update.version) available")
                        .font(.caption.weight(.semibold))
                    Spacer(minLength: 4)
                    Button("Update") {
                        Task { await model.appUpdater.downloadAndVerifyUpdate() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
                .padding(8)
                .background(MacScopeTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }
            if hasCapture {
                VStack(spacing: 6) {
                    HStack {
                        Text("Capture & copy").font(.headline)
                        Spacer()
                        allUtilities
                    }
                    QuickCaptureRow(model: model)
                }
            }
            VStack(spacing: 6) {
                HStack(spacing: 12) {
                    Text("Shortcuts").font(.headline)
                    Spacer()
                    if !hasCapture { allUtilities }
                    editMenu
                    moreMenu
                }
                if let message = toggles.statusMessage {
                    HStack {
                        Text(message).font(.caption).textSelection(.enabled)
                        Spacer(minLength: 0)
                        Button("Dismiss", systemImage: "xmark") { toggles.report(nil) }
                            .labelStyle(.iconOnly).buttonStyle(.plain)
                    }
                    .padding(7)
                    .background(.quaternary, in: .rect(cornerRadius: 8))
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 6) {
                    ForEach(visible) { action in
                        shortcut(action)
                    }
                }
            }
        }
        .onAppear { toggles.refresh() }
        .confirmationDialog(
            confirmation == .trash ? "Permanently empty the Trash?" : "Eject all removable volumes?",
            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            titleVisibility: .visible
        ) {
            if confirmation == .trash {
                Button("Empty Trash", role: .destructive) { toggles.emptyTrash() }
            } else if confirmation == .volumes {
                Button("Eject Removable Volumes") { toggles.ejectRemovableVolumes() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmation == .trash
                 ? "Items in the Trash cannot be recovered after this action."
                 : "Save any open files on external volumes before ejecting them.")
        }
    }

    private var allUtilities: some View {
        Button("All utilities", systemImage: "arrow.up.right", action: openUtilities)
            .buttonStyle(.link).font(.caption.weight(.medium))
    }

    private var editMenu: some View {
        Menu {
            ForEach(available) { action in
                Toggle(action.title, isOn: Binding(
                    get: { pins.contains(action) },
                    set: { pinned in
                        let updated = pinned ? pins + [action] : pins.filter { $0 != action }
                        storedPins = updated.map(\.rawValue).joined(separator: "|")
                    }
                ))
                .disabled(visible == [action])
            }
            Divider()
            Button("Restore defaults") { storedPins = "" }
        } label: {
            Label("Edit", systemImage: "slider.horizontal.3")
        }
        .quickMenu()
        .help("Choose shortcuts to show")
    }

    private var moreMenu: some View {
        Menu {
            ForEach(available.filter { !pins.contains($0) }) { action in
                Button(action.title, systemImage: action.icon) { run(action) }
                    .disabled(isBusy(action))
            }
            Divider()
            Button("Eject all volumes…", systemImage: "eject") { confirmation = .volumes }
                .disabled(toggles.isApplying)
            Button("Empty Trash…", systemImage: "trash", role: .destructive) { confirmation = .trash }
                .disabled(toggles.isApplying)
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .quickMenu()
    }

    @ViewBuilder private func shortcut(_ action: QuickShortcut) -> some View {
        let isFinder = action == .hidden || action == .desktop
        let isOn = action == .hidden ? toggles.showsHiddenFiles : toggles.showsDesktopIcons
        if isFinder {
            Toggle(isOn: Binding(get: { isOn }, set: { _ in run(action) })) {
                shortcutLabel(action)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .tint(MacScopeTheme.accent)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 33)
            .background(.primary.opacity(0.055), in: .rect(cornerRadius: 9))
            .disabled(isBusy(action))
            .help("Toggle \(action.title.lowercased()) and restart Finder")
        } else {
            Button {
                run(action)
            } label: {
                HStack(spacing: 0) {
                    shortcutLabel(action)
                    if [.sound, .displays, .keyboard, .notes, .shelf].contains(action) {
                        Image(systemName: "arrow.up.right").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 33)
                .contentShape(Rectangle())
            }
            .buttonStyle(QuickButtonStyle())
            .disabled(isBusy(action))
            .help(action.title)
        }
    }

    private func shortcutLabel(_ action: QuickShortcut) -> some View {
        HStack(spacing: 8) {
            Image(systemName: action.icon)
                .font(.body)
                .foregroundStyle(MacScopeTheme.accent).frame(width: 17)
            Text(action.title).font(.callout.weight(.medium)).lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private func isBusy(_ action: QuickShortcut) -> Bool {
        switch action {
        case .hidden, .desktop: toggles.isRefreshing || toggles.isApplying
        case .appearance, .lock: toggles.isApplying
        default: false
        }
    }

    private func run(_ action: QuickShortcut) {
        toggles.report(nil)
        switch action {
        case .hidden: toggles.setShowsHiddenFiles(!toggles.showsHiddenFiles)
        case .desktop: toggles.setShowsDesktopIcons(!toggles.showsDesktopIcons)
        case .appearance: toggles.toggleAppearance()
        case .lock: toggles.lockScreen()
        case .cleanLink:
            model.clipboard.cleanCurrentURL()
            toggles.report(model.clipboard.statusMessage)
        case .nextOutput:
            model.audioMixer.cycleOutput()
            toggles.report(model.audioMixer.errorMessage)
        case .sound: openSettings("Sound")
        case .displays: openSettings("Displays")
        case .keyboard: openSettings("Keyboard")
        case .notes:
            model.selectedUtilityTab = .notes
            openUtilities()
        case .shelf: openWindow(id: "session-shelf")
        }
    }

    private func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.\(pane)-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct QuickButtonStyle: ButtonStyle {
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.primary.opacity(configuration.isPressed ? 0.14 : hovered ? 0.10 : 0.055),
                        in: .rect(cornerRadius: 9))
            .onHover { hovered = $0 }
    }
}

private extension View {
    func quickMenu() -> some View {
        menuStyle(.borderlessButton).menuIndicator(.hidden)
            .font(.caption.weight(.medium)).fixedSize()
    }
}

private struct QuickCaptureRow: View {
    let model: AppModel
    @State private var anchor = PanelAnchor.WindowReference()

    var body: some View {
        HStack(spacing: 6) {
            capture("Screen", "rectangle.inset.filled", "Copy the full screen") { screenshot(.fullScreen) }
            capture("Window", "macwindow", "Copy a window") { screenshot(.window) }
            capture("Area", "viewfinder", "Copy a screen selection") { screenshot(.selection) }
            capture("Text", "text.viewfinder", "Copy text from a selection") { recognize(.text) }
            capture("QR", "qrcode.viewfinder", "Copy the first QR code from a selection") { recognize(.qrCode) }
            capture("Color", "eyedropper", "Copy a color as hex") { model.colorPicker.pick(copyHex: true) }
        }
        .background(PanelAnchor(reference: anchor))
        .disabled(model.screenshots.isCapturing || model.screenOCR.isRecognizing)
    }

    private func capture(_ title: String, _ symbol: String, _ hint: String,
                         action: @escaping @MainActor () -> Void) -> some View {
        Button {
            model.quickToggles.report(nil)
            // Dismiss only the panel that initiated the action, before selecting pixels.
            anchor.window?.close()
            Task {
                try? await Task.sleep(for: .milliseconds(200))
                action()
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                    .foregroundStyle(MacScopeTheme.accent).frame(height: 19)
                Text(title).font(.caption.weight(.medium)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(QuickButtonStyle())
        .accessibilityLabel(hint).help(hint)
    }

    private func screenshot(_ mode: ScreenshotMode) {
        Task {
            do {
                _ = try await model.screenshots.captureAndWait(mode, copyToClipboard: true)
            } catch let error as ScreenshotFailure where error.message == "cancelled" {
                return
            } catch {
                model.quickToggles.report(error.localizedDescription)
            }
        }
    }

    private func recognize(_ target: ScreenOCRService.CopyTarget) {
        model.screenOCR.recognizeSelection(copy: target) { [toggles = model.quickToggles] error in
            toggles.report(error)
        }
    }

    private struct PanelAnchor: NSViewRepresentable {
        final class WindowReference { weak var window: NSWindow? }
        final class AnchorView: NSView {
            var reference: WindowReference?
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                reference?.window = window
            }
        }

        let reference: WindowReference
        func makeNSView(context: Context) -> AnchorView {
            let view = AnchorView()
            view.reference = reference
            return view
        }
        func updateNSView(_ nsView: AnchorView, context: Context) {}
    }
}

private struct QuickTimerControl: View {
    let timer: QuickTimer

    var body: some View {
        QuickSessionControl(
            icon: timer.isRunning ? "pause.fill" : timer.isFinished ? "checkmark" : "timer",
            color: .orange,
            title: timer.phase == .idle ? "Focus timer" : timer.mode.title,
            hint: timer.isRunning ? "Pause" : timer.phase == .paused ? "Resume" :
                timer.isFinished ? "Dismiss timer" : "Start 25-minute focus session"
        ) {
            if timer.isRunning {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(timer.readout()).monospacedDigit()
                }
            } else if timer.phase == .paused {
                Text("Paused · \(timer.readout())").monospacedDigit()
            } else {
                Text(timer.isFinished ? "Done" : "25 minutes")
            }
        } action: {
            switch timer.phase {
            case .idle: timer.start(.focus)
            case .running: timer.pause()
            case .paused: timer.resume()
            case .finished: timer.reset()
            }
        } options: {
            if timer.phase != .idle {
                Button("Reset", systemImage: "stop.fill") { timer.reset() }
                Divider()
            }
            Button("Focus · 25 minutes") { timer.start(.focus) }
            Button("Break · 5 minutes") { timer.start(.shortBreak) }
            Button("Stopwatch") { timer.start(.stopwatch) }
            Divider()
            ForEach([1, 5, 10, 15, 30, 45, 60], id: \.self) { minutes in
                Button(minutes == 1 ? "1 minute" : "\(minutes) minutes") {
                    timer.start(.countdown(minutes))
                }
            }
        }
    }
}

private struct QuickAwakeControl: View {
    let service: KeepAwakeService
    let charge: Double?
    let health: Double?

    var body: some View {
        QuickSessionControl(
            icon: service.isActive ? "cup.and.saucer.fill" : "cup.and.saucer",
            color: .teal, title: "Keep Awake",
            hint: service.isActive ? "Stop keeping awake" : "Keep Mac awake until stopped"
        ) {
            if let error = service.errorMessage {
                Text("Unavailable").help(error)
            } else if let end = service.endsAt {
                Text("\(service.includesDisplay ? "Display" : "Mac") · \(end.formatted(date: .omitted, time: .shortened))")
            } else if service.isActive {
                Text(service.includesDisplay ? "Mac + display on" : "Until stopped")
            } else {
                Text("Off")
            }
        } action: {
            if service.isActive { service.stop() }
            else { service.start(duration: nil, includesDisplay: false) }
        } options: {
            if service.isActive {
                Button("Stop") { service.stop() }
            }
            if let charge {
                Text("Battery charge · \(Int(charge.rounded()))%")
                if let health { Text("Estimated health · \(Int(health.rounded()))%") }
                Divider()
            }
            ForEach([false, true], id: \.self) { display in
                Section(display ? "Mac and display" : "Mac only") {
                    ForEach([15, 30, 60, 120], id: \.self) { minutes in
                        Button("\(minutes) minutes") {
                            service.start(duration: TimeInterval(minutes * 60), includesDisplay: display)
                        }
                    }
                    Button("Until stopped") { service.start(duration: nil, includesDisplay: display) }
                }
            }
        }
    }
}

private struct QuickSessionControl<Detail: View, Options: View>: View {
    let icon: String
    let color: Color
    let title: String
    let hint: String
    @ViewBuilder let detail: Detail
    let action: () -> Void
    @ViewBuilder let options: Options

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(color)
                        .frame(width: 31, height: 31)
                        .background(color.opacity(0.14), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.callout.weight(.semibold))
                        detail.font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 9)
                .frame(maxWidth: .infinity, minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(hint).accessibilityHint(hint)
            Divider().frame(height: 22)
            Menu {
                options
            } label: {
                Image(systemName: "chevron.down")
                    .frame(width: 30, height: 38)
                    .contentShape(Rectangle())
            }
            .quickMenu()
            .padding(.horizontal, 5)
            .accessibilityLabel("\(title) options")
            .help("\(title) options")
        }
        .background(color.opacity(0.09), in: .rect(cornerRadius: 11))
    }
}
