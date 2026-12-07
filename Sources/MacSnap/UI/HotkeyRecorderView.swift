import AppKit
import MacSnapCore
import SwiftUI

/// Interactive shortcut recorder — click to start recording, press a key combination to set.
/// Adapted from DeskHop's hotkey recording pattern.
struct HotkeyRecorderView: View {
    let shortcut: String
    let onRecord: (String) -> Void
    let onClear: () -> Void

    @State private var isRecording = false
    @State private var localMonitor: Any?

    var body: some View {
        HStack(spacing: 4) {
            recordButton
            if !shortcut.isEmpty && !isRecording {
                clearButton
            }
        }
        // Closing Preferences mid-recording must not leave global hotkeys suspended
        .onDisappear { if isRecording { stopRecording() } }
    }

    private var recordButton: some View {
        Button(action: { toggleRecording() }) {
            if isRecording {
                HStack(spacing: 4) {
                    Image(systemName: "record.circle")
                        .foregroundColor(.red)
                    Text("Type shortcut\u{2026}")
                        .foregroundColor(.secondary)
                }
            } else {
                Text(displayText)
                    .foregroundColor(!shortcut.isEmpty ? .primary : .secondary)
            }
        }
        .buttonStyle(ShortcutButtonStyle(isRecording: isRecording))
        .frame(minWidth: 140)
        .help(isRecording ? "Press a key combination, or Esc to cancel" : "Click to record a new shortcut")
    }

    private var clearButton: some View {
        Button(action: { onClear() }) {
            Image(systemName: "xmark.circle.fill")
                .foregroundColor(.secondary)
                .font(.system(size: 12))
        }
        .buttonStyle(.plain)
        .help("Remove shortcut")
    }

    private var displayText: String {
        guard !shortcut.isEmpty else { return "Not Set" }
        return HotkeyManager.formatShortcut(shortcut)
    }

    // MARK: - Recording

    private func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        isRecording = true
        HotkeyManager.shared.suspendEventTap()

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Escape cancels
            if event.keyCode == 53 {
                stopRecording()
                return nil
            }

            // Delete/Backspace clears
            if event.keyCode == 51 || event.keyCode == 117 {
                onClear()
                stopRecording()
                return nil
            }

            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let hasModifier = mods.contains(.command) || mods.contains(.shift)
                || mods.contains(.option) || mods.contains(.control)

            // Require at least one modifier (except for F-keys)
            if !hasModifier && !isFunctionKey(event.keyCode) {
                return nil
            }

            let result = buildShortcutString(keyCode: event.keyCode, modifiers: mods)
            onRecord(result)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
        HotkeyManager.shared.resumeEventTap()
    }

    // MARK: - Key mapping

    private func isFunctionKey(_ keyCode: UInt16) -> Bool {
        let fKeyCodes: Set<UInt16> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
        return fKeyCodes.contains(keyCode)
    }

    private func buildShortcutString(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> String {
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("ctrl") }
        if modifiers.contains(.option) { parts.append("alt") }
        if modifiers.contains(.shift) { parts.append("shift") }
        if modifiers.contains(.command) { parts.append("cmd") }
        parts.append(keyName(for: keyCode))
        return parts.joined(separator: "+")
    }

    // swiftlint:disable cyclomatic_complexity function_body_length
    private func keyName(for keyCode: UInt16) -> String {
        switch keyCode {
        // Arrow keys
        case 123: return "left"
        case 124: return "right"
        case 125: return "down"
        case 126: return "up"
        // Special keys
        case 36: return "return"
        case 48: return "tab"
        case 49: return "space"
        case 51: return "delete"
        case 53: return "escape"
        case 117: return "delete"
        case 115: return "home"
        case 119: return "end"
        case 116: return "pageup"
        case 121: return "pagedown"
        // F-keys
        case 122: return "f1"
        case 120: return "f2"
        case 99: return "f3"
        case 118: return "f4"
        case 96: return "f5"
        case 97: return "f6"
        case 98: return "f7"
        case 100: return "f8"
        case 101: return "f9"
        case 109: return "f10"
        case 103: return "f11"
        case 111: return "f12"
        // Number row
        case 29: return "0"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 23: return "5"
        case 22: return "6"
        case 26: return "7"
        case 28: return "8"
        case 25: return "9"
        // Letters
        case 0: return "a"
        case 11: return "b"
        case 8: return "c"
        case 2: return "d"
        case 14: return "e"
        case 3: return "f"
        case 5: return "g"
        case 4: return "h"
        case 34: return "i"
        case 38: return "j"
        case 40: return "k"
        case 37: return "l"
        case 46: return "m"
        case 45: return "n"
        case 31: return "o"
        case 35: return "p"
        case 12: return "q"
        case 15: return "r"
        case 1: return "s"
        case 17: return "t"
        case 32: return "u"
        case 9: return "v"
        case 13: return "w"
        case 7: return "x"
        case 16: return "y"
        case 6: return "z"
        // Punctuation
        case 27: return "-"
        case 24: return "="
        case 33: return "["
        case 30: return "]"
        case 42: return "\\"
        case 41: return ";"
        case 39: return "'"
        case 43: return ","
        case 47: return "."
        case 44: return "/"
        case 50: return "`"
        default: return "key\(keyCode)"
        }
    }
    // swiftlint:enable cyclomatic_complexity function_body_length
}

// MARK: - Custom button style

struct ShortcutButtonStyle: ButtonStyle {
    let isRecording: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium, design: .rounded))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isRecording
                            ? Color.accentColor.opacity(0.1)
                            : (configuration.isPressed
                                ? Color.secondary.opacity(0.15) : Color.secondary.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                isRecording
                                    ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.2),
                                lineWidth: 1)
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 6))
    }
}
