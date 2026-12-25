import AppKit
import Carbon.HIToolbox
import SwiftUI
import WaveCore

/// Shortcuts that work in every app. This older system call needs no permission, unlike watching the keyboard.
@MainActor @Observable
final class HotKeys {
    typealias Action = Preferences.HotKeyAction
    static let shared = HotKeys()
    /// Shortcuts another app already holds.
    private(set) var taken: Set<String> = []
    @ObservationIgnored var run: (Action) -> Void = { _ in }
    @ObservationIgnored private var refs: [EventHotKeyRef] = []
    @ObservationIgnored private var isListening = false
    @ObservationIgnored private var set: [String: Preferences.HotKey] = [:]

    func use(_ keys: [String: Preferences.HotKey]) { guard keys != set || refs.isEmpty else { return }; set = keys; register() }
    /// Off while a new shortcut is being typed, so the old ones don't fire.
    func pause(_ on: Bool) { if on { clear() } else { register() } }
    private func clear() { for r in refs { UnregisterEventHotKey(r) }; refs = [] }
    private func register() {
        clear(); listen(); var failed: Set<String> = []
        for (n, a) in Action.allCases.enumerated() {
            guard let k = set[a.rawValue] else { continue }
            var ref: EventHotKeyRef?
            if RegisterEventHotKey(k.key, k.modifiers, EventHotKeyID(signature: 0x57415645, id: UInt32(n)), GetApplicationEventTarget(), 0, &ref) == noErr, let ref { refs.append(ref) } else { failed.insert(a.rawValue) }
        }
        if failed != taken { taken = failed }
    }
    private func listen() {
        guard !isListening else { return }; isListening = true
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let n = Int(id.id)
            MainActor.assumeIsolated { if Action.allCases.indices.contains(n) { HotKeys.shared.run(Action.allCases[n]) } }
            return noErr
        }, 1, &kind, nil, nil)
    }

    static func make(_ e: NSEvent) -> Preferences.HotKey? {
        let f = e.modifierFlags; var m = 0, label = ""
        for (flag, code, sign) in [(NSEvent.ModifierFlags.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")] where f.contains(flag) { m |= code; label += sign }
        let names: [Int: String] = [kVK_Space: "Space", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Return: "↩", kVK_Tab: "⇥", kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"]
        let name = names[Int(e.keyCode)] ?? e.charactersIgnoringModifiers?.uppercased() ?? ""
        // A plain letter, or one with Shift, would stop working for typing.
        guard !name.isEmpty, name.hasPrefix("F") && name.count > 1 || m & (controlKey | optionKey | cmdKey) != 0 else { return nil }
        return .init(key: UInt32(e.keyCode), modifiers: UInt32(m), label: label + name)
    }
    static let suggested: [String: Preferences.HotKey] = {
        let m = UInt32(controlKey | optionKey)
        let all: [(Action, Int, String)] = [(.playPause, kVK_Space, "Space"), (.next, kVK_RightArrow, "→"), (.previous, kVK_LeftArrow, "←"), (.louder, kVK_UpArrow, "↑"), (.quieter, kVK_DownArrow, "↓"), (.like, kVK_ANSI_L, "L"), (.show, kVK_ANSI_W, "W"), (.lyrics, kVK_ANSI_Y, "Y"), (.ambient, kVK_ANSI_A, "A"), (.forward, kVK_ANSI_Period, "."), (.back, kVK_ANSI_Comma, ",")]
        return Dictionary(uniqueKeysWithValues: all.map { ($0.0.rawValue, .init(key: UInt32($0.1), modifiers: m, label: "⌃⌥" + $0.2)) })
    }()
}

/// Click, then press the shortcut. Escape cancels and Delete clears it.
struct HotKeyField: View {
    @Environment(AppModel.self) private var model
    var action: Preferences.HotKeyAction
    @State private var monitor: Any?
    var body: some View {
        let key = model.prefs.hotKeys[action.rawValue]
        LabeledContent(action.rawValue) {
            HStack(spacing: 8) {
                if HotKeys.shared.taken.contains(action.rawValue) { Text("Used by another app").font(.caption).foregroundStyle(.secondary) }
                Button { monitor == nil ? start() : stop() } label: { Text(monitor != nil ? "Press keys…" : key?.label ?? "None").frame(minWidth: 90) }.accessibilityLabel("Shortcut for \(action.rawValue): \(key?.label ?? "none")")
                Button { model.prefs.hotKeys[action.rawValue] = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary).opacity(key == nil ? 0 : 1).disabled(key == nil).accessibilityLabel("Clear")
            }
        }.onDisappear(perform: stop)
    }
    private func start() {
        HotKeys.shared.pause(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if Int(e.keyCode) == kVK_Escape { stop(); return nil }
            if Int(e.keyCode) == kVK_Delete { model.prefs.hotKeys[action.rawValue] = nil; stop(); return nil }
            guard let k = HotKeys.make(e) else { NSSound.beep(); return nil }
            for (a, old) in model.prefs.hotKeys where old.key == k.key && old.modifiers == k.modifiers { model.prefs.hotKeys[a] = nil }
            model.prefs.hotKeys[action.rawValue] = k; stop(); return nil
        }
    }
    private func stop() { guard let m = monitor else { return }; NSEvent.removeMonitor(m); monitor = nil; HotKeys.shared.pause(false) }
}
