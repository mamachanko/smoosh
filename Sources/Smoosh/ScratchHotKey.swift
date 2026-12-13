import Carbon
import Foundation

struct ScratchPreferences: Equatable {
    var enabled = false
    var shortcut = try! ScratchShortcut("control+option+shift+space")
}

struct ScratchShortcut: Equatable {
    let description: String
    let keyCode: UInt32
    let modifiers: UInt32

    private static let modifierKeys: [(name: String, mask: Int)] = [
        ("command", cmdKey), ("control", controlKey), ("option", optionKey), ("shift", shiftKey),
    ]
    private static let letterCodes = [
        kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G,
        kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N,
        kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U,
        kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z,
    ]
    private static let digitCodes = [
        kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
        kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
    ]
    private static let functionCodes = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]
    private static let codes = Dictionary(uniqueKeysWithValues:
        Array(zip("abcdefghijklmnopqrstuvwxyz".map(String.init), letterCodes))
        + Array(zip("0123456789".map(String.init), digitCodes))
        + functionCodes.enumerated().map { ("f\($0.offset + 1)", $0.element) }
        + [("space", kVK_Space), ("grave", kVK_ANSI_Grave)]
    )

    init(_ text: String) throws {
        let parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let requestedModifiers = Set(parts.dropLast())
        let modifierKeys = Self.modifierKeys.filter { requestedModifiers.contains($0.name) }
        guard let key = parts.last, let keyCode = Self.codes[key],
              modifierKeys.count == parts.count - 1, modifierKeys.count >= 2 else {
            throw PreferencesIssue(
                "Use at least two modifiers (command, control, option, shift) and a letter, digit, space, grave or F1–F20."
            )
        }
        self.keyCode = UInt32(keyCode)
        modifiers = UInt32(modifierKeys.reduce(0) { $0 | $1.mask })
        description = (modifierKeys.map(\.name) + [key]).joined(separator: "+")
    }

    var isReservedBySystem: Bool {
        var entries: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&entries) == noErr,
              let keys = entries?.takeRetainedValue() as? [[String: NSNumber]] else {
            return true
        }
        return keys.contains {
            $0["kHISymbolicHotKeyEnabled"]?.boolValue == true
                && $0["kHISymbolicHotKeyCode"]?.uint32Value == keyCode
                && $0["kHISymbolicHotKeyModifiers"]?.uint32Value == modifiers
        }
    }
}

@MainActor
final class ScratchHotKey {
    private static let signature: OSType = 0x534D5348 // SMSH

    private let toggle: () -> Void
    private var handler: EventHandlerRef?
    private var registration: EventHotKeyRef?
    private var identifier: UInt32 = 0
    private var pressed = false

    init(toggle: @escaping () -> Void) {
        self.toggle = toggle
    }

    isolated deinit {
        unregister()
    }

    func apply(_ preferences: ScratchPreferences) -> String? {
        unregister()
        guard preferences.enabled else { return nil }

        let shortcut = preferences.shortcut
        let unavailable = "\(shortcut.description) is unavailable. Choose a different global shortcut."
        guard !shortcut.isReservedBySystem, let target = GetApplicationEventTarget() else { return unavailable }

        // Carbon accepts shared registrations even when an exclusive owner blocks delivery.
        // Release the probe immediately, before installing a handler or registering for delivery.
        var probe: EventHotKeyRef?
        let probed = RegisterEventHotKey(
            shortcut.keyCode, shortcut.modifiers, EventHotKeyID(signature: Self.signature, id: 0),
            target, OptionBits(kEventHotKeyExclusive), &probe
        )
        guard probed == noErr, let probe else { return unavailable }
        guard UnregisterEventHotKey(probe) == noErr else { return unavailable }

        identifier &+= 1
        let id = EventHotKeyID(signature: Self.signature, id: identifier)
        let events = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let installed = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<ScratchHotKey>.fromOpaque(context).takeUnretainedValue()
            let kind = GetEventKind(event)
            var key = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &key
            )
            guard status == noErr else { return OSStatus(eventNotHandledErr) }
            // App-target keyboard events are dispatched on the main event loop.
            return MainActor.assumeIsolated {
                owner.handle(kind, key: key)
            }
        }, events.count, events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard installed == noErr else { return unavailable }

        let registered = RegisterEventHotKey(
            shortcut.keyCode, shortcut.modifiers, id, target, OptionBits(kEventHotKeyNoOptions), &registration
        )
        guard registered == noErr else {
            unregister()
            return unavailable
        }
        return nil
    }

    private func unregister() {
        if let registration { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
        registration = nil
        handler = nil
        pressed = false
    }

    private func handle(_ kind: UInt32, key: EventHotKeyID) -> OSStatus {
        guard registration != nil, key.signature == Self.signature, key.id == identifier else {
            return OSStatus(eventNotHandledErr)
        }
        if kind == UInt32(kEventHotKeyReleased) {
            pressed = false
        } else if !pressed {
            pressed = true
            toggle()
        }
        return noErr
    }
}
