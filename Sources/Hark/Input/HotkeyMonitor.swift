import Cocoa
import IOKit.hidsystem
import HarkCore

/// Global push-to-talk on a modifier or any other single key, via a CGEventTap
/// (needs Accessibility). A non-modifier trigger is kept from the front app
/// while Hark uses it; with ⌘, ⌃ or ⌥ held it goes through as a shortcut.
///
/// - Hold the trigger key: dictate, release to insert.
/// - Double-tap it: hands-free mode, tap once more to finish.
/// - Hold Shift as well when you press it, or press Shift while holding it:
///   command mode (rewrite the selection).
/// - Esc while recording: cancel.
final class HotkeyMonitor {
    enum Event { case start(command: Bool), finish, cancel, lockHandsFree, upgradeToCommand }

    var onEvent: ((Event) -> Void)?
    /// The user typed a key or clicked (Hark's own synthetic keys excluded).
    /// Called on the main thread, inside the tap: keep it cheap.
    var onUserInput: (() -> Void)?
    /// ⌥⌘Z was pressed. Return true to keep it from the app (Hark undoes its
    /// own paste), false to let it through. Main thread, inside the tap.
    var onUndoShortcut: (() -> Bool)?
    var triggerKey: TriggerKey = .fn {
        didSet {
            guard triggerKey != oldValue else { return }
            keyDown = false
            let hadKeyUps = triggerModifier == nil
            triggerKeyCode = triggerKey.keyCode
            triggerModifier = Self.modifier(triggerKeyCode)
            // The tap's event mask can't change: a new tap when key-ups start or stop mattering.
            if tap != nil, hadKeyUps != (triggerModifier == nil) {
                stop()
                start()
            }
        }
    }
    /// `triggerKey`'s code and, if it is a modifier, its flags: read on every
    /// key event, so kept here rather than looked up each time.
    private var triggerKeyCode = TriggerKey.fn.keyCode
    private var triggerModifier = HotkeyMonitor.modifier(TriggerKey.fn.keyCode)
    /// While the General page records a new key: every event goes through untouched.
    var isSuspended = false {
        didSet { if isSuspended { reset() } }
    }

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private var keyDown = false
    private var recording = false
    private var handsFree = false
    /// The current recording is (or has become) a command.
    private var command = false
    private var downAt: CFAbsoluteTime = 0
    /// When Shift turned the recording into a command (0 if it didn't).
    private var upgradedAt: CFAbsoluteTime = 0
    private var pendingTapCancel: DispatchWorkItem?

    /// A press shorter than this is a "tap", not push-to-talk.
    private let tapThreshold = 0.28
    /// Window for the second tap of a double-tap.
    private let doubleTapWindow = 0.35

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        var mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.otherMouseDown.rawValue)
        // Key-ups only for a non-modifier trigger: otherwise every keystroke
        // on the Mac would make a second trip through the tap for nothing.
        if triggerModifier == nil { mask |= 1 << CGEventType.keyUp.rawValue }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: CGEventMask(mask), callback: hotkeyTapCallback, userInfo: refcon) else {
            return false
        }
        self.tap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        tap = nil
        runLoopSource = nil
    }

    /// Called by the controller when a session ends for any reason.
    func reset() {
        recording = false
        handsFree = false
        command = false
        upgradedAt = 0
        pendingTapCancel?.cancel()
        pendingTapCancel = nil
    }

    fileprivate func reenable() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// Returns true to swallow the event.
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Bool {
        guard !isSuspended else { return false }
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            onUserInput?()
            return false
        case .keyDown, .keyUp:
            // Hark's own ⌘C/⌘V/arrows, possibly posted while the trigger is held.
            if event.getIntegerValueField(.eventSourceUserData) == TextInserter.syntheticEventTag { return false }
            if keyCode == triggerKeyCode, triggerModifier == nil {
                return handleKeyTrigger(down: type == .keyDown, event: event)
            }
            if type == .keyUp { return false }
        default:
            break
        }

        if type == .keyDown {
            let flags = event.flags
            if keyCode == 6, flags.contains(.maskCommand), flags.contains(.maskAlternate), // ⌥⌘Z
               !flags.contains(.maskShift), !flags.contains(.maskControl) {
                if recording { // the trigger was a modifier of this shortcut
                    emit(.cancel)
                    reset()
                }
                if onUndoShortcut?() == true { return true }
            }
            if recording, keyCode == KeyNames.escape {
                // Swallowed, so the app never sees it: not user input there.
                emit(.cancel)
                reset()
                return true
            }
            onUserInput?()
            // Typing another key while holding the trigger means it was used as
            // a normal modifier (e.g. Right ⌘+C, or Right ⌘ then ⇧4 soon after
            // Shift made it a command): abandon the dictation.
            let now = CFAbsoluteTimeGetCurrent()
            if keyDown, recording, !handsFree, now - downAt < tapThreshold || now - upgradedAt < tapThreshold {
                emit(.cancel)
                reset()
            }
            return false
        }

        // Shift pressed while holding the key: the dictation becomes a command.
        // Push-to-talk only (hands-free, Shift may be the user typing), and
        // one way: letting go of Shift first doesn't turn it back.
        if type == .flagsChanged, KeyNames.shiftKeys.contains(keyCode), event.flags.contains(.maskShift),
           keyDown, recording, !handsFree, !command {
            command = true
            upgradedAt = CFAbsoluteTimeGetCurrent()
            emit(.upgradeToCommand)
            return false
        }

        guard type == .flagsChanged, keyCode == triggerKeyCode, let modifier = triggerModifier else { return false }
        let pressed = isPressed(modifier, event.flags)
        guard pressed != keyDown else { return false }
        keyDown = pressed
        triggerChanged(pressed: pressed, flags: event.flags)
        return false
    }

    /// keyDown/keyUp of a non-modifier trigger. Returns true to swallow it:
    /// every press Hark acts on, with its repeats and its key-up.
    private func handleKeyTrigger(down: Bool, event: CGEvent) -> Bool {
        guard down else {
            guard keyDown else { return false } // the key-up of a press that went through
            keyDown = false
            triggerChanged(pressed: false, flags: event.flags)
            return true
        }
        if keyDown { return true } // its repeats while held
        if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return false }
        let session = recording || handsFree || pendingTapCancel != nil
        guard session || !otherModifiersHeld(event.flags) else {
            onUserInput?() // a shortcut that uses the key (⌘F5): the app's, not ours
            return false
        }
        keyDown = true
        triggerChanged(pressed: true, flags: event.flags)
        return true
    }

    /// The trigger went down or up: start, finish, cancel or go hands-free.
    private func triggerChanged(pressed: Bool, flags: CGEventFlags) {
        let now = CFAbsoluteTimeGetCurrent()

        if pressed {
            if handsFree {
                emit(.finish)
                reset()
            } else if let pending = pendingTapCancel {
                // Second tap of a double-tap: keep the running recording going hands-free.
                pending.cancel()
                pendingTapCancel = nil
                handsFree = true
                emit(.lockHandsFree)
            } else if !recording, !otherModifiersHeld(flags) {
                recording = true
                downAt = now
                command = flags.contains(.maskShift)
                emit(.start(command: command))
            }
        } else {
            guard recording, !handsFree else { return }
            if now - downAt < tapThreshold {
                // Maybe the first half of a double-tap. Wait briefly, then discard.
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.pendingTapCancel = nil
                    self.emit(.cancel)
                    self.reset()
                }
                pendingTapCancel = work
                DispatchQueue.main.asyncAfter(deadline: .now() + doubleTapWindow, execute: work)
            } else {
                emit(.finish)
                reset()
            }
        }
    }

    /// ⌘, ⌃ or ⌥ already down when the trigger goes down (other than the
    /// trigger's own): the key is part of a shortcut (⌘ then Right ⌥ then Z),
    /// not a dictation.
    private func otherModifiersHeld(_ flags: CGEventFlags) -> Bool {
        var others: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate]
        if let own = triggerModifier?.flag { others.remove(own) }
        return !flags.intersection(others).isEmpty
    }

    /// Whether the trigger modifier is down. The presets go by the flag both
    /// sides share, as they always have. A recorded modifier goes by its own
    /// side's bit, so Left ⌘ as the trigger isn't confused with Right ⌘;
    /// events that carry no side bits (some remappers) fall back to the flag.
    private func isPressed(_ modifier: Modifier, _ flags: CGEventFlags) -> Bool {
        guard flags.contains(modifier.flag) else { return false }
        guard triggerKey.isCustom, flags.rawValue & modifier.ownSide == 0 else { return true }
        return flags.rawValue & modifier.otherSide == 0
    }

    /// A modifier key: the flag both of its sides set, and the device-dependent
    /// bits (in the low word of the flags) for this side and the other.
    private struct Modifier {
        let flag: CGEventFlags
        var ownSide: UInt64 = 0
        var otherSide: UInt64 = 0
    }

    private static func modifier(_ keyCode: Int64) -> Modifier? {
        func sided(_ flag: CGEventFlags, _ own: Int32, _ other: Int32) -> Modifier {
            Modifier(flag: flag, ownSide: UInt64(own), otherSide: UInt64(other))
        }
        switch keyCode {
        case 55: return sided(.maskCommand, NX_DEVICELCMDKEYMASK, NX_DEVICERCMDKEYMASK)
        case 54: return sided(.maskCommand, NX_DEVICERCMDKEYMASK, NX_DEVICELCMDKEYMASK)
        case 58: return sided(.maskAlternate, NX_DEVICELALTKEYMASK, NX_DEVICERALTKEYMASK)
        case 61: return sided(.maskAlternate, NX_DEVICERALTKEYMASK, NX_DEVICELALTKEYMASK)
        case 59: return sided(.maskControl, NX_DEVICELCTLKEYMASK, NX_DEVICERCTLKEYMASK)
        case 62: return sided(.maskControl, NX_DEVICERCTLKEYMASK, NX_DEVICELCTLKEYMASK)
        case 63: return Modifier(flag: .maskSecondaryFn)
        default: return nil
        }
    }

    private func emit(_ e: Event) {
        DispatchQueue.main.async { self.onEvent?(e) }
    }
}

private func hotkeyTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        monitor.reenable()
        return Unmanaged.passUnretained(event)
    }
    return monitor.handle(type: type, event: event) ? nil : Unmanaged.passUnretained(event)
}
