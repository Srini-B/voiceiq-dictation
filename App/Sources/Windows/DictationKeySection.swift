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
    @State private var trigger = SettingsStore().dictationTrigger
    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var conflict: String?
    @State private var pendingModifier: HotkeyKey?

    var body: some View {
        Section {
            LabeledContent("Press to start and stop") {
                HStack(spacing: 8) {
                    Button {
                        isRecording ? stopRecording() : startRecording()
                    } label: {
                        if isRecording { Text("Press a key or middle-click…") }
                        else if case .combo(let shortcut) = trigger { ShortcutLabel(shortcut: shortcut) }
                        else { Text(trigger.displayName) }
                    }
                    .buttonStyle(.bordered)
                    .clipShape(Capsule())
                    .controlSize(.small)

                    if isRecording {
                        Button("Use mic key") {
                            record(HotkeyKey.microphone)
                        }
                        .controlSize(.small)
                        Button {
                            stopRecording()
                        } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .buttonStyle(.plain)
                        .help("Cancel")
                    }

                    if case .combo(let shortcut) = trigger, !shortcut.modifiers.isEmpty {
                        Text("Side")
                        SearchablePicker("", selection: sideBinding(shortcut),
                                         options: KeyShortcut.Side.allCases.map { SearchOption(value: $0, name: $0.displayName) })
                        // The capture monitor would swallow the list's search typing.
                        .disabled(isRecording)
                    }

                    Button {
                        stopRecording()
                        apply(.default)
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .buttonStyle(.plain)
                    .help("Reset to fn")
                }
            }
            if trigger == .combo(HotkeyKey.microphone) {
                Text("If Apple Dictation also opens, change its shortcut in System Settings › Keyboard › Dictation.")
                    .font(GTFont.flex(VQ.TypeScale.meta.size, weight: VQ.TypeScale.meta.weight))
                    .foregroundStyle(VQ.Colors.muted)
            }
            if trigger == .middleMouse {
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
        .onAppear { trigger = settings.dictationTrigger }
        .onDisappear { stopRecording() }
        .onReceive(NotificationCenter.default.publisher(for: .voiceIQMicrophoneKeyCaptured)) { note in
            guard isRecording, note.object as? UUID == captureID else { return }
            record(HotkeyKey.microphone)
        }
        .onReceive(NotificationCenter.default.publisher(for: .voiceIQShortcutCaptureDidBegin)) { note in
            if note.object as? UUID != captureID { stopRecording() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .gtSettingDidChange).receive(on: RunLoop.main)) { note in
            switch note.object as? String {
            case "dictationTrigger": trigger = settings.dictationTrigger
            default: break
            }
        }
    }

    private func sideBinding(_ shortcut: KeyShortcut) -> Binding<KeyShortcut.Side> {
        Binding(
            get: { shortcut.side },
            set: { side in
                apply(.combo(KeyShortcut(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, side: side)))
            }
        )
    }

    private func apply(_ newTrigger: DictationTrigger) {
        settings.setDictationTrigger(newTrigger)
        trigger = newTrigger
        conflict = nil
    }

    private func record(_ shortcut: KeyShortcut) {
        pendingModifier = nil
        if let taken = shortcuts.boundAction(for: shortcut) {
            conflict = "\(shortcut.displayString) is already used by \(taken.displayName)."
            return
        }
        apply(.combo(shortcut))
        stopRecording()
    }

    private func startRecording() {
        stopRecording()
        captureID = UUID()
        isRecording = true
        conflict = nil
        ShortcutCapture.begin(owner: captureID)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .otherMouseDown]) { event in
            switch event.type {
            case .otherMouseDown:
                guard event.buttonNumber == 2 else { return event }
                pendingModifier = nil
                apply(.middleMouse)
                stopRecording()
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
                record(shortcut)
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
                pendingModifier = nil
                if let fix = shortcuts.shortcut(for: .fixTypedText), shortcuts.conflicts(fix, for: .fixTypedText, dictation: .modifier(key)) {
                    conflict = "\(key.displayName) is already used by Fix typed text."
                    return nil
                }
                apply(.modifier(key))
                stopRecording()
                return nil
            default:
                return event
            }
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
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
