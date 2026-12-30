import AppKit
import Carbon.HIToolbox
import SwiftUI

struct HotkeyRecorder: View {
    /// The setting's name, which VoiceOver says before the keys.
    let name: Text
    @Binding var keyCode: Int
    @Binding var modifierRawValue: Int
    var allowsLoneModifier = false
    /// Records any key, Escape and bare keys too, for a key that is only watched for and never registered with the system.
    var acceptsAnyKey = false
    var otherShortcuts: [StoredShortcut] = []
    /// For the dictation key: the combination with Shift added, which edits, must not belong to another shortcut.
    var checksShiftedCombination = false
    var onRecordingChanged: ((Bool) -> Void)? = nil
    @State private var recording = false
    @State private var monitor: Any?
    @State private var rejection: HotkeyRejection?

    private var modifiers: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: UInt(modifierRawValue))
            .intersection(.deviceIndependentFlagsMask)
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            recorderButton
            if let rejection {
                hint(rejection.message)
            } else if !recording, let refusal = CarbonHotkeyRegistry.shared.health.refusal(keyCode: keyCode, modifiers: modifiers) {
                hint(refusal.message)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var value: Text {
        if recording { return Text("Press a key…") }
        return keyCode < 0 ? Text("Record Shortcut") : Text(verbatim: HotkeyDisplay.description(keyCode: keyCode, modifiers: modifiers))
    }

    private var recorderButton: some View {
        Button {
            if recording {
                stop()
            } else {
                start()
            }
        } label: {
            HStack(spacing: 8) {
                value
                    .fontWeight(recording || keyCode < 0 ? nil : .medium)
                    .foregroundStyle(recording ? AnyShapeStyle(.secondary) : AnyShapeStyle(DS.Color.primaryText))
                Image(systemName: recording ? "stop.circle.fill" : "record.circle")
                    .foregroundStyle(recording ? .red : .secondary)
            }
            .foregroundStyle(DS.Color.primaryText)
            .padding(.horizontal, DS.Spacing.regular)
            .frame(height: 24)
            .background(Capsule(style: .continuous).fill(DS.Palette.pillFill))
            .overlay {
                if recording { Capsule(style: .continuous).strokeBorder(DS.Color.accent, lineWidth: 1.5) }
            }
        }
        .buttonStyle(WashOverButtonStyle(tinted: false, isChosen: recording))
        .accessibilityLabel(name)
        .accessibilityValue(value)
        .onDisappear { stop() }
    }

    private func start() {
        guard !recording else { return }
        recording = true
        rejection = nil
        CarbonHotkeyRegistry.shared.suspend()
        onRecordingChanged?(true)
        var modifiers = LoneModifierRecording()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            if event.type == .flagsChanged {
                guard allowsLoneModifier else { return event }
                switch modifiers.flagsChanged(keyCode: event.keyCode, flags: event.modifierFlags) {
                case .record(let key):
                    keyCode = key.rawValue
                    modifierRawValue = 0
                    stop()
                case .reject:
                    rejection = .loneModifier
                case nil:
                    break
                }
                return event
            }
            guard event.type == .keyDown else { return event }
            modifiers.keyDown()
            let pressedFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let code = Int(event.keyCode)
            if acceptsAnyKey {
                let pressed = pressedFlags.intersection([.command, .control, .option, .shift])
                if let owner = otherShortcuts.first(where: { $0.keyCode == code && $0.modifiers.intersection([.command, .control, .option, .shift]) == pressed }) {
                    rejection = .takenBy(owner.name)
                    return nil
                }
                keyCode = code
                modifierRawValue = Int(pressed.rawValue)
                stop()
                return nil
            }
            if code == kVK_Escape, pressedFlags.intersection([.command, .control, .option, .shift]).isEmpty {
                stop()
                return nil
            }
            if let reason = HotkeyRules.rejection(keyCode: code, modifiers: pressedFlags, others: otherShortcuts)
                ?? (checksShiftedCombination ? HotkeyRules.shiftedClash(keyCode: code, modifiers: pressedFlags, others: otherShortcuts) : nil) {
                rejection = reason
                return nil
            }
            keyCode = code
            modifierRawValue = Int(pressedFlags.rawValue)
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        guard recording else { return }
        rejection = nil
        recording = false
        CarbonHotkeyRegistry.shared.resume()
        onRecordingChanged?(false)
    }
}
