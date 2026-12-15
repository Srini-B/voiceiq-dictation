import AppKit
import AVFoundation
import Combine
import VoiceIQCore
import SwiftUI

/// The dictation key, recorded by pressing it like the other shortcuts. A
/// bare modifier (fn, ⌘, ⌥, ⌃ on either side; the side is part of the key) or
/// a modifier-plus-key combination both qualify, and so does a middle click,
/// for the middle mouse button. Combos already bound to another shortcut are
/// refused so two taps never race for one keystroke.
struct DictationKeySection: View {
    private let settings = SettingsStore()
    private let shortcuts = ShortcutStore()
    // @State, not let: the struct is rebuilt on every render and a fresh UUID
    // would no longer own the capture it started.
    @State private var captureID = UUID()
    @State private var triggers = SettingsStore().dictationTriggers
    @State private var recordingIndex: Int?
    @State private var monitor: Any?
    @State private var conflict: String?
    @State private var pendingModifier: HotkeyKey?

    var body: some View {
        Section {
            ForEach(Array(triggers.enumerated()), id: \.offset) { index, trigger in
                LabeledContent(index == 0 ? "Press to start and stop" : "Shortcut \(index + 1)") {
                    if recordingIndex == index { recorder }
                    else { shortcutRow(trigger, at: index) }
                }
            }
            if recordingIndex == triggers.count {
                LabeledContent("New shortcut") { recorder }
            } else {
                Button { startRecording(at: triggers.count) } label: {
                    Label("Add shortcut", systemImage: "plus")
                }
                .disabled(recordingIndex != nil)
            }
            if triggers.contains(.combo(HotkeyKey.microphone)) {
                Text("If Apple Dictation also opens, change its shortcut in System Settings › Keyboard › Dictation.")
                    .font(GTFont.flex(VQ.TypeScale.meta.size, weight: VQ.TypeScale.meta.weight))
                    .foregroundStyle(VQ.Colors.muted)
            }
            if triggers.contains(.middleMouse) {
                Text("Hold the middle button for half a second to start or stop. Clicks still reach the app.")
                    .font(GTFont.flex(VQ.TypeScale.meta.size, weight: VQ.TypeScale.meta.weight))
                    .foregroundStyle(VQ.Colors.muted)
            }
            if let conflict {
                Text(conflict)
                    .font(GTFont.flex(VQ.TypeScale.meta.size, weight: VQ.TypeScale.meta.weight))
                    .foregroundStyle(VoiceIQUI.Colors.error)
            }
        } header: {
            Text("Dictation key")
                .font(VoiceIQUI.TypeScale.labelSmall())
        }
        .onAppear { triggers = settings.dictationTriggers }
        .onDisappear { stopRecording() }
        .onReceive(NotificationCenter.default.publisher(for: .voiceIQMicrophoneKeyCaptured)) { note in
            guard note.object as? UUID == captureID else { return }
            record(.combo(HotkeyKey.microphone))
        }
        .onReceive(NotificationCenter.default.publisher(for: .voiceIQShortcutCaptureDidBegin)) { note in
            if note.object as? UUID != captureID { stopRecording() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .gtSettingDidChange).receive(on: RunLoop.main)) { note in
            guard note.object as? String == "dictationTrigger", triggers != settings.dictationTriggers else { return }
            stopRecording()
            triggers = settings.dictationTriggers
        }
    }

    private var recorder: some View {
        HStack(spacing: 8) {
            Text("Press a key or middle-click…")
            Button("Use mic key") { record(.combo(HotkeyKey.microphone)) }
            Button("Cancel", action: stopRecording)
        }
        .controlSize(.small)
    }

    private func shortcutRow(_ trigger: DictationTrigger, at index: Int) -> some View {
        HStack(spacing: 8) {
            Button { startRecording(at: index) } label: {
                if case .combo(let shortcut) = trigger { ShortcutLabel(shortcut: shortcut) }
                else { Text(trigger.displayName) }
            }
            .buttonStyle(.bordered)
            .clipShape(Capsule())
            if case .combo(let shortcut) = trigger, !shortcut.modifiers.isEmpty {
                Text("Side")
                SearchablePicker("", selection: sideBinding(shortcut, at: index),
                                 options: KeyShortcut.Side.allCases.map { SearchOption(value: $0, name: $0.displayName) })
            }
            if index == 0 {
                Button { apply(.default, at: index) } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.plain)
                    .help("Reset to fn")
            }
            if triggers.count > 1 {
                Button {
                    triggers.remove(at: index)
                    settings.setDictationTriggers(triggers)
                    conflict = nil
                } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(trigger.displayName)")
                .help("Remove shortcut")
            }
        }
        .controlSize(.small)
        .disabled(recordingIndex != nil)
    }

    private func sideBinding(_ shortcut: KeyShortcut, at index: Int) -> Binding<KeyShortcut.Side> {
        Binding(
            get: { shortcut.side },
            set: { side in
                apply(.combo(KeyShortcut(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, side: side)), at: index)
            }
        )
    }

    private func apply(_ candidate: DictationTrigger, at index: Int) {
        if let match = triggers.indices.first(where: { $0 != index && candidate.conflicts(with: triggers[$0]) }) {
            let existing = triggers[match]
            conflict = existing == candidate ? "\(candidate.displayName) is already a dictation shortcut."
                : "\(candidate.displayName) overlaps with \(existing.displayName). Choose another shortcut or side."
            return
        }
        if case .combo(let shortcut) = candidate, let taken = shortcuts.boundAction(for: shortcut) {
            conflict = "\(shortcut.displayString) is already used by \(taken.displayName)."
            return
        }
        if index == triggers.count { triggers.append(candidate) }
        else { triggers[index] = candidate }
        settings.setDictationTriggers(triggers)
        conflict = nil
    }

    private func record(_ candidate: DictationTrigger) {
        guard let index = recordingIndex else { return }
        stopRecording()
        apply(candidate, at: index)
    }

    private func startRecording(at index: Int) {
        stopRecording()
        captureID = UUID()
        recordingIndex = index
        conflict = nil
        ShortcutCapture.begin(owner: captureID)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .otherMouseDown]) { event in
            switch event.type {
            case .otherMouseDown:
                guard event.buttonNumber == 2 else { return event }
                record(.middleMouse)
                return nil
            case .keyDown:
                if event.keyCode == 53 {
                    stopRecording()
                    return nil
                }
                pendingModifier = nil
                let mic = HotkeyKey.microphone
                let isMic = mic.matches(rawFlags: UInt64(event.modifierFlags.rawValue), keyCode: event.keyCode)
                guard let shortcut = isMic ? mic : KeyShortcut.recorded(from: event) else { return nil }
                record(.combo(shortcut))
                return nil
            case .flagsChanged:
                guard let key = HotkeyKey(keyCode: Int64(event.keyCode)) else { return event }
                // Modifier keys report a flagsChanged on press and again on
                // release; the press is the one where the key's own flag is set.
                // A modifier going down may be the start of a combo, so the
                // decision waits for its release with no other key in between.
                guard !key.isDown(in: CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))) else {
                    // A second modifier means a chord, not a single key.
                    pendingModifier = pendingModifier == nil ? key : nil
                    return nil
                }
                guard pendingModifier == key else { return nil }
                record(.modifier(key))
                return nil
            default:
                return event
            }
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recordingIndex = nil
        pendingModifier = nil
        ShortcutCapture.end(owner: captureID)
    }
}

/// Live status of the permissions dictation depends on. A revoked grant used
/// to be visible only from the menu bar; here each row opens the matching
/// System Settings pane and updates on its own once the grant lands.
struct PermissionsSection: View {
    @State private var accessibility = KeystrokeAccess.isReady
    /// Accessibility is on but macOS 27.3+ has not let VoiceiQ post key
    /// events; that grant counts only after a restart.
    @State private var postAccessPending = false
    @State private var screenRecording = CGPreflightScreenCaptureAccess()
    @State private var microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized

    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Section {
            PermissionRow(title: KeystrokeAccess.listName, granted: accessibility, settingsAnchor: "Privacy_Accessibility",
                          offersRestart: postAccessPending, onOpen: KeystrokeAccess.requestPostAccess)
            PermissionRow(title: "Screen Recording", granted: screenRecording, settingsAnchor: "Privacy_ScreenCapture")
            PermissionRow(title: "Microphone", granted: microphone, settingsAnchor: "Privacy_Microphone")
        } header: {
            Text("Permissions")
                .font(VoiceIQUI.TypeScale.labelSmall())
        }
        .onReceive(poll) { _ in refresh() }
        .onAppear { refresh() }
    }

    private func refresh() {
        accessibility = KeystrokeAccess.isReady
        postAccessPending = !accessibility && KeystrokeAccess.isSplit && AXIsProcessTrusted()
        screenRecording = CGPreflightScreenCaptureAccess()
        microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }
}

private struct PermissionRow: View {
    let title: String
    let granted: Bool
    let settingsAnchor: String
    var offersRestart = false
    var onOpen: () -> Void = {}

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Image(systemName: granted ? "checkmark.circle" : "exclamationmark.circle")
                    .foregroundStyle(granted ? AnyShapeStyle(VQ.Colors.muted) : AnyShapeStyle(VQ.Colors.warning))
                Text(granted ? "Granted" : "Not granted")
                    .foregroundStyle(VQ.Colors.muted)
                if !granted {
                    Button("Open System Settings") {
                        onOpen()
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(settingsAnchor)")!)
                    }
                    .controlSize(.small)
                }
                if offersRestart {
                    Button("Restart VoiceiQ") { AppRestart.now() }
                        .controlSize(.small)
                }
            }
        }
    }
}
