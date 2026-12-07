import AppKit
import HarkCore

/// Records one key for the dictation key, from events reaching Hark's own
/// window (the General page). A modifier counts once it is released with
/// nothing pressed in between, so ⌘ held for ⌘K doesn't record ⌘.
///
///     recorder.start { result in ... }   // .key(.custom(F13)), .rejected("..."), .cancelled
///     recorder.stop()
@MainActor
final class KeyRecorder {
    enum Result {
        case key(TriggerKey)
        /// Why the key pressed can't be the dictation key, as shown to the user.
        case rejected(String)
        case cancelled
    }

    private var monitor: Any?
    private var heldModifier: Int64?

    func start(_ done: @escaping (Result) -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            if let result = self.interpret(event) {
                self.stop()
                done(result)
            }
            return nil // keep the key from the window (⌘W, Esc closing things)
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        heldModifier = nil
    }

    /// nil = keep listening.
    private func interpret(_ event: NSEvent) -> Result? {
        let code = Int64(event.keyCode)
        if event.type == .flagsChanged {
            if KeyNames.shiftKeys.contains(code) { return .rejected(Self.shiftMessage) }
            if code == KeyNames.capsLock { return .rejected(Self.capsLockMessage) }
            guard KeyNames.isModifier(code) else { return nil }
            if heldModifier == nil {
                heldModifier = code
                return nil
            }
            guard heldModifier == code else { return .rejected(Self.comboMessage) }
            return .key(TriggerKey(keyCode: code))
        }
        // keyDown
        if event.isARepeat { return nil }
        if code == KeyNames.escape { return .cancelled }
        let combo: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
        // fn held is how a MacBook sends F5 rather than its media action: allowed.
        if (heldModifier != nil && heldModifier != TriggerKey.fn.keyCode)
            || !event.modifierFlags.intersection(combo).isEmpty {
            return .rejected(Self.comboMessage)
        }
        let character = KeyNames.name(for: code) == nil ? event.charactersIgnoringModifiers : nil
        return .key(TriggerKey(keyCode: code, character: character))
    }

    private static let shiftMessage = "Shift turns a dictation into a command, so it can't be the dictation key."
    private static let capsLockMessage = "Caps Lock can't be held down, so it can't be the dictation key."
    private static let comboMessage = "Pick a single key. Combinations like ⌘K can't be the dictation key."
}
