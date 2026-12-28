import AppKit
import Carbon.HIToolbox
import OverglossCore

/// Global shortcuts through the system's hot-key call, which needs no permission.
@MainActor
public final class HotKeyCenter {
    public static let shared = HotKeyCenter()

    public enum Failure: Error { case taken, refused }

    private struct Registration {
        let reference: EventHotKeyRef
        let action: () -> Void
    }

    private static let signature: OSType = 0x4F56_474C  // "OVGL"
    private var registrations: [UInt32: Registration] = [:]
    private var handler: EventHandlerRef?

    private init() {}

    /// Sets, replaces or (with nil) removes the shortcut in one slot.
    public func set(_ shortcut: Shortcut?, slot: UInt32, action: @escaping () -> Void) throws(Failure) {
        if let old = registrations.removeValue(forKey: slot) { UnregisterEventHotKey(old.reference) }
        guard let shortcut else { return }
        try installHandler()
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode, shortcut.carbonModifiers, EventHotKeyID(signature: Self.signature, id: slot),
            GetEventDispatcherTarget(), 0, &reference)
        guard status == noErr, let reference else {
            throw status == OSStatus(eventHotKeyExistsErr) ? .taken : .refused
        }
        registrations[slot] = Registration(reference: reference, action: action)
    }

    /// Turns all shortcuts off for a moment, for example while the user records a new one.
    public func removeAll() {
        for registration in registrations.values { UnregisterEventHotKey(registration.reference) }
        registrations.removeAll()
    }

    private func installHandler() throws(Failure) {
        guard handler == nil else { return }
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // Carbon calls this on the main thread, from the main event loop.
        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, _ in
                var key = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &key)
                guard status == noErr else { return status }
                let (signature, slot) = (key.signature, key.id)
                return MainActor.assumeIsolated {
                    guard signature == HotKeyCenter.signature,
                        let registration = HotKeyCenter.shared.registrations[slot]
                    else { return OSStatus(eventNotHandledErr) }
                    registration.action()
                    return noErr
                }
            }, 1, &kind, nil, &handler)
        guard status == noErr else { throw .refused }
    }
}

extension Shortcut {
    var carbonModifiers: UInt32 {
        var value = 0
        if modifiers.contains(.control) { value |= controlKey }
        if modifiers.contains(.option) { value |= optionKey }
        if modifiers.contains(.shift) { value |= shiftKey }
        if modifiers.contains(.command) { value |= cmdKey }
        return UInt32(value)
    }

    public init(event: NSEvent) {
        var modifiers: Modifiers = []
        if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
        if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
        if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
        if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
        self.init(keyCode: UInt32(event.keyCode), modifiers: modifiers)
    }

    public var eventModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.command) { flags.insert(.command) }
        return flags
    }

    /// "⌃⌥T"
    @MainActor public var displayText: String { modifiers.symbols + KeyNames.name(for: keyCode) }

    /// For menus. Empty when the key has no character.
    @MainActor public var menuKey: String { KeyNames.character(for: keyCode)?.lowercased() ?? "" }
}

/// What a key is called on the current keyboard.
@MainActor
enum KeyNames {
    private static let special: [Int: String] = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_Escape: "⎋", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘",
        kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5",
        kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
    ]

    static func name(for keyCode: UInt32) -> String {
        keyCode == UInt32(kVK_Space) ? tr("Space")
            : special[Int(keyCode)] ?? character(for: keyCode)?.uppercased() ?? tr("Key \(Int(keyCode))")
    }

    /// Uses the Latin layout, so that a shortcut reads "T" while typing Korean too.
    static func character(for keyCode: UInt32) -> String? {
        guard special[Int(keyCode)] == nil, keyCode != UInt32(kVK_Space),
            let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
            let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        var deadKeys: UInt32 = 0, length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
            UCKeyTranslate(
                layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: characters, count: length).trimmingCharacters(in: .controlCharacters)
        return text.isEmpty ? nil : text
    }
}
