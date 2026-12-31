import AppKit
import Observation
import SwiftUI

@Observable
final class SettingsModel {
    var corner = Settings.corner
    var dwell = Settings.dwell
    var showsInDock = Settings.showsInDock
    var showsInMenuBar = Settings.showsInMenuBar
    var pendingFocusDwell = false
    var focusDwellTrigger = 0

    var onChange: (() -> Void)?

    func sync() {
        corner = Settings.corner
        dwell = Settings.dwell
        showsInDock = Settings.showsInDock
        showsInMenuBar = Settings.showsInMenuBar
    }

    func setCorner(_ newCorner: Corner) {
        guard corner != newCorner else { return }
        corner = newCorner
        Settings.corner = newCorner
        onChange?()
    }

    func setDwell(_ seconds: TimeInterval) {
        let clamped = Dwell.clamp(seconds)
        guard !Dwell.matches(dwell, clamped) else { return }
        dwell = clamped
        Settings.dwell = clamped
        onChange?()
    }

    func setEndless(_ isEndless: Bool) {
        setDwell(isEndless ? 0 : Settings.lastTimedDwell)
    }

    func setShowsInDock(_ shown: Bool) {
        guard showsInDock != shown else { return }
        showsInDock = shown
        Settings.showsInDock = shown
        onChange?()
    }

    func setShowsInMenuBar(_ shown: Bool) {
        guard showsInMenuBar != shown else { return }
        showsInMenuBar = shown
        Settings.showsInMenuBar = shown
        onChange?()
    }
}

/// Native Settings window, opened from the Dock icon, menu bar, or Custom duration.
final class SettingsWindowController {
    private let model = SettingsModel()
    private var window: NSWindow?

    init(onChange: @escaping () -> Void) {
        model.onChange = onChange
    }

    var isVisible: Bool { window?.isVisible == true }

    func bringToFrontIfVisible() {
        guard let window, window.isVisible else { return }
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    func sync() {
        model.sync()
    }

    func show(focusDwell: Bool = false) {
        model.sync()
        model.pendingFocusDwell = focusDwell
        if focusDwell {
            if model.dwell <= 0 { model.setEndless(false) }
            model.focusDwellTrigger += 1
        }
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let controller = NSHostingController(rootView: SettingsView(model: model))
        controller.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: controller)
        window.title = "Splay Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.center()
        return window
    }
}

private struct SettingsView: View {
    let model: SettingsModel

    @State private var secondsText = ""
    @FocusState private var isSecondsFocused: Bool

    private var isEndless: Bool { model.dwell <= 0 }
    private var timedDwell: TimeInterval { model.dwell > 0 ? model.dwell : Settings.lastTimedDwell }

    var body: some View {
        Form {
            Section("Position") {
                CornerPicker(selection: model.corner) { model.setCorner($0) }
                    .padding(.vertical, 4)
            }

            Section("Stay on Screen") {
                Toggle("Until Dismissed", isOn: Binding(
                    get: { isEndless },
                    set: { model.setEndless($0) }
                ))

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("Duration")
                        Spacer()
                        HStack(spacing: 4) {
                            TextField("", text: $secondsText)
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                                .frame(width: 58)
                                .focused($isSecondsFocused)
                                .onChange(of: secondsText) { _, newValue in
                                    applyLiveText(newValue)
                                }
                                .onSubmit { commitText() }
                                .onChange(of: isSecondsFocused) { _, focused in
                                    if !focused { commitText() }
                                }
                            Text("s")
                                .foregroundStyle(.secondary)
                        }
                        Stepper(
                            "",
                            value: Binding(
                                get: { timedDwell },
                                set: { model.setDwell($0) }
                            ),
                            in: Dwell.minCustomSeconds...Dwell.maxCustomSeconds,
                            step: 1
                        )
                        .labelsHidden()
                    }

                    VStack(spacing: 4) {
                        Slider(
                            value: Binding(
                                get: { min(Dwell.sliderRange.upperBound, max(Dwell.sliderRange.lowerBound, timedDwell)) },
                                set: { model.setDwell($0.rounded()) }
                            ),
                            in: Dwell.sliderRange,
                            step: 1
                        )
                        HStack {
                            Text("3s")
                            Spacer()
                            Text("60s")
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    }
                }
                .disabled(isEndless)
                .opacity(isEndless ? 0.45 : 1)
            }

            Section {
                Toggle("Show in Dock", isOn: Binding(
                    get: { model.showsInDock },
                    set: { model.setShowsInDock($0) }
                ))
                Toggle("Show in Menu Bar", isOn: Binding(
                    get: { model.showsInMenuBar },
                    set: { model.setShowsInMenuBar($0) }
                ))
            }
        }
        .formStyle(.grouped)
        .frame(width: 360)
        .fixedSize(horizontal: true, vertical: true)
        .onAppear {
            syncText()
            consumeFocusIfNeeded()
        }
        .onChange(of: model.dwell) { _, _ in
            if !isSecondsFocused || parsedText(secondsText).map({ !Dwell.matches($0, timedDwell) }) ?? true {
                syncText()
            }
        }
        .onChange(of: model.focusDwellTrigger) { _, _ in
            consumeFocusIfNeeded()
        }
    }

    private func syncText() {
        let formatted = Dwell.inputText(for: timedDwell)
        if secondsText != formatted { secondsText = formatted }
    }

    private func consumeFocusIfNeeded() {
        guard model.pendingFocusDwell else { return }
        model.pendingFocusDwell = false
        Task {
            try? await Task.sleep(for: .milliseconds(30))
            isSecondsFocused = true
            NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
        }
    }

    private func parsedText(_ text: String) -> TimeInterval? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasSuffix("s") {
            trimmed = String(trimmed.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let value = Double(trimmed), value.isFinite, value >= 0 else { return nil }
        return value
    }

    private func applyLiveText(_ text: String) {
        guard isSecondsFocused, !isEndless, let value = parsedText(text), value >= Dwell.minCustomSeconds else {
            return
        }
        model.setDwell(value)
    }

    private func commitText() {
        guard let value = parsedText(secondsText) else {
            syncText()
            return
        }
        model.setDwell(value)
        syncText()
    }
}

/// A small desktop frame with four clickable corners.
private struct CornerPicker: View {
    let selection: Corner
    let onSelect: (Corner) -> Void

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.22))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                    )

                VStack(spacing: 0) {
                    // Subtle menu bar hint at the top edge.
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor).opacity(0.45))
                        .frame(height: 1)
                        .padding(.top, 10)
                    Spacer()
                    // Subtle Dock hint at the bottom edge.
                    Capsule()
                        .fill(Color(nsColor: .tertiaryLabelColor).opacity(0.4))
                        .frame(width: 54, height: 4)
                        .padding(.bottom, 6)
                }

                VStack {
                    HStack {
                        cornerTile(.topLeft)
                        Spacer()
                        cornerTile(.topRight)
                    }
                    Spacer()
                    HStack {
                        cornerTile(.bottomLeft)
                        Spacer()
                        cornerTile(.bottomRight)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.top, 10)
                .padding(.bottom, 8)
            }
            .frame(height: 118)

            Text(selection.title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func cornerTile(_ corner: Corner) -> some View {
        let isSelected = selection == corner
        return Button {
            onSelect(corner)
        } label: {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(isSelected ? Color.accentColor : Color(nsColor: .controlBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.accentColor : Color(nsColor: .separatorColor),
                            lineWidth: 1
                        )
                )
                .frame(width: 34, height: 24)
                .padding(8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(corner.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
