import Foundation

/// The dictation key: one of four modifier presets, or any single key the
/// user recorded. Presets save as their name ("rightOption"), a custom key as
/// `{"custom": {"keyCode": 105}}`.
public enum TriggerKey: Hashable, Identifiable, Sendable {
    case fn, rightOption, rightCommand, rightControl
    case custom(CustomKey)

    /// The four tiles on the General page, in order.
    public static let presets: [TriggerKey] = [.fn, .rightOption, .rightCommand, .rightControl]

    /// The preset with this key code, else a custom key. `character` is what
    /// the key typed when recorded, for keys `KeyNames` has no name for.
    public init(keyCode: Int64, character: String? = nil) {
        self = Self.presets.first(where: { $0.keyCode == keyCode })
            ?? .custom(CustomKey(keyCode: keyCode, character: character.map(KeyNames.display)))
    }

    public var id: String {
        switch self {
        case .fn: return "fn"
        case .rightOption: return "rightOption"
        case .rightCommand: return "rightCommand"
        case .rightControl: return "rightControl"
        case .custom(let key): return "custom-\(key.keyCode)"
        }
    }

    /// macOS virtual key code: reported in flagsChanged events for a modifier,
    /// in keyDown/keyUp for any other key.
    public var keyCode: Int64 {
        switch self {
        case .fn: return 63
        case .rightOption: return 61
        case .rightCommand: return 54
        case .rightControl: return 62
        case .custom(let key): return key.keyCode
        }
    }

    /// What a custom key typed when it was recorded, as shown on its keycap.
    public var character: String? {
        if case .custom(let key) = self { return key.character }
        return nil
    }

    /// A modifier (flagsChanged) rather than a key that sends keyDown/keyUp.
    public var isModifier: Bool { KeyNames.isModifier(keyCode) }

    public var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }
}

extension TriggerKey: Codable {
    private enum CodingKeys: String, CodingKey { case custom }

    public init(from decoder: Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            guard let preset = Self.presets.first(where: { $0.id == name }) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                        debugDescription: "Unknown trigger key \(name)"))
            }
            self = preset
            return
        }
        let key = try decoder.container(keyedBy: CodingKeys.self).decode(CustomKey.self, forKey: .custom)
        self.init(keyCode: key.keyCode, character: key.character)
    }

    public func encode(to encoder: Encoder) throws {
        if case .custom(let key) = self {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(key, forKey: .custom)
        } else {
            var c = encoder.singleValueContainer()
            try c.encode(id)
        }
    }
}

/// A key the user recorded as their dictation key. Made by `TriggerKey.init(keyCode:character:)`.
public struct CustomKey: Codable, Hashable, Sendable {
    public var keyCode: Int64
    /// What the key typed when it was recorded ("§", "A"), for keys whose name
    /// depends on the keyboard layout. nil for keys `KeyNames` knows.
    public var character: String?
}

/// macOS virtual key codes with a meaning to Hark, and the names of the keys
/// that don't depend on the keyboard layout.
public enum KeyNames {
    public static let escape: Int64 = 53
    public static let capsLock: Int64 = 57
    public static let shiftKeys: Set<Int64> = [56, 60]

    /// Keys that arrive as flagsChanged events and can be held as the
    /// dictation key (so not Shift or Caps Lock).
    public static func isModifier(_ code: Int64) -> Bool { modifiers[code] != nil }

    /// Name for prose and menus: "F13", "Left Command", "Keypad 0".
    public static func name(for code: Int64) -> String? {
        modifiers[code]?.name ?? special[code]?.name
    }

    /// Text on the key's keycap: "F13", "left ⌘", "keypad 0".
    public static func keycap(for code: Int64) -> String? {
        modifiers[code]?.keycap ?? special[code]?.keycap
    }

    /// A modifier's bare symbol, where its full keycap is shown nearby: "⌘".
    public static func compactKeycap(for code: Int64) -> String? {
        modifiers[code]?.compact
    }

    /// A recorded character as shown on a keycap: letters in capitals, "?"
    /// for whitespace and control characters that would print blank.
    public static func display(_ character: String) -> String {
        let trimmed = character.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return trimmed.isEmpty ? "?" : trimmed.uppercased()
    }

    private static let modifiers: [Int64: (name: String, keycap: String, compact: String)] = [
        55: ("Left Command", "left ⌘", "⌘"), 54: ("Right Command", "right ⌘", "⌘"),
        58: ("Left Option", "left ⌥", "⌥"), 61: ("Right Option", "right ⌥", "⌥"),
        59: ("Left Control", "left ⌃", "⌃"), 62: ("Right Control", "right ⌃", "⌃"),
        63: ("fn", "fn", "fn"),
    ]

    private static let special: [Int64: (name: String, keycap: String)] = {
        var t: [Int64: (name: String, keycap: String)] = [
            36: ("Return", "↩"), 48: ("Tab", "⇥"), 49: ("Space", "space"), 51: ("Delete", "⌫"),
            117: ("Forward Delete", "⌦"), 114: ("Help", "help"),
            115: ("Home", "home"), 119: ("End", "end"), 116: ("Page Up", "page up"), 121: ("Page Down", "page down"),
            123: ("Left Arrow", "←"), 124: ("Right Arrow", "→"), 125: ("Down Arrow", "↓"), 126: ("Up Arrow", "↑"),
            76: ("Keypad Enter", "⌤"), 71: ("Keypad Clear", "⌧"),
            65: ("Keypad .", "keypad ."), 67: ("Keypad *", "keypad *"), 69: ("Keypad +", "keypad +"),
            75: ("Keypad /", "keypad /"), 78: ("Keypad -", "keypad -"), 81: ("Keypad =", "keypad ="),
        ]
        let fKeys: [Int64] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
                              105, 107, 113, 106, 64, 79, 80, 90]
        for (i, code) in fKeys.enumerated() { t[code] = ("F\(i + 1)", "F\(i + 1)") }
        let keypadDigits: [Int64] = [82, 83, 84, 85, 86, 87, 88, 89, 91, 92]
        for (i, code) in keypadDigits.enumerated() { t[code] = ("Keypad \(i)", "keypad \(i)") }
        return t
    }()
}
