import UIKit

/// The keyboard pages.
enum KeyboardLayer: String, Equatable {
    case letters, numbers, symbols, emoji
}

/// What happens when a key is pressed.
enum KeyAction: Equatable {
    /// Inserts text. `upper` is the shifted variant (nil when shift does not change it).
    case insert(lower: String, upper: String?)
    case space
    case newline
    case backspace
    case shift
    case globe
    case emoji
    case layer(KeyboardLayer)
}

/// Visual family of a key.
enum KeyStyle: Equatable {
    case standard   // letters and digits
    case modifier   // shift, 123, ABC, backspace
    case special    // the blue return key on the letter page
    case space      // space bar
    case emoji      // a borderless emoji grid cell
}

/// Static description of one key.
struct KeySpec: Equatable {
    let id: String
    let action: KeyAction
    /// Width in "key units". 1.0 is one letter key. 0 means flexible (fills leftover space).
    let width: CGFloat
    let style: KeyStyle
    /// Text shown regardless of shift state (e.g. "123", "ABC", "return"). nil = use the action's text.
    let fixedLabel: String?

    init(id: String, action: KeyAction, width: CGFloat = 1, style: KeyStyle = .standard, label: String? = nil) {
        self.id = id
        self.action = action
        self.width = width
        self.style = style
        self.fixedLabel = label
    }
}

enum ShiftState: Equatable {
    case off, on, locked
}

/// Lays out the key pages. Everything is plain data; the view turns it into buttons.
enum KeyLayout {
    /// Rows for one page.
    ///
    /// - Parameter includeGlobe: pass `false` on iPhones with Face ID, where iOS
    ///   draws its own globe below the keyboard (`needsInputModeSwitchKey == false`)
    ///   — just like the stock keyboard, the in-row globe key is then left out.
    static func rows(for layer: KeyboardLayer, includeGlobe: Bool = true) -> [[KeySpec]] {
        switch layer {
        case .letters: return letterRows(includeGlobe: includeGlobe)
        case .numbers: return numberRows(includeGlobe: includeGlobe)
        case .symbols: return symbolRows(includeGlobe: includeGlobe)
        case .emoji: return emojiRows(includeGlobe: includeGlobe)
        }
    }

    // MARK: - Letters

    private static func letterRows(includeGlobe: Bool) -> [[KeySpec]] {
        [
            characters("qwertyuiop", shifted: true),
            characters("asdfghjkl", shifted: true),
            [shiftKey]
                + characters("zxcvbnm", shifted: true)
                + [backspaceKey(width: 1.25)],
            bottomRow(leading: KeySpec(id: "layer", action: .layer(.numbers), width: 1.25, style: .modifier, label: "123"),
                      includeEmoji: true,
                      includeGlobe: includeGlobe,
                      returnStyle: .special,
                      returnLabel: nil)
        ]
    }

    // MARK: - Numbers

    private static func numberRows(includeGlobe: Bool) -> [[KeySpec]] {
        [
            characters("1234567890", shifted: false),
            characters("-/:;()$&@\"", shifted: false),
            [layerKey(.symbols, label: "#+=")]
                + characters(".,?!'", shifted: false)
                + [backspaceKey(width: 1.25)],
            bottomRow(leading: KeySpec(id: "layer", action: .layer(.letters), width: 1.25, style: .modifier, label: "ABC"),
                      includeEmoji: true,
                      includeGlobe: includeGlobe,
                      returnStyle: .standard,
                      returnLabel: "return")
        ]
    }

    // MARK: - Symbols

    private static func symbolRows(includeGlobe: Bool) -> [[KeySpec]] {
        [
            characters("[]{}#%^*+=", shifted: false),
            characters("_\\|~<>€£¥•", shifted: false),
            [layerKey(.numbers, label: "123")]
                + characters(".,?!'", shifted: false)
                + [backspaceKey(width: 1.25)],
            bottomRow(leading: KeySpec(id: "layer", action: .layer(.letters), width: 1.25, style: .modifier, label: "ABC"),
                      includeEmoji: true,
                      includeGlobe: includeGlobe,
                      returnStyle: .standard,
                      returnLabel: "return")
        ]
    }

    // MARK: - Emoji

    /// One page of common emoji in an 8-column grid, plus a bottom row with the
    /// usual keys (ABC, globe, delete, space, return) — the stock emoji keyboard's shape.
    private static func emojiRows(includeGlobe: Bool) -> [[KeySpec]] {
        var bottom: [KeySpec] = [
            KeySpec(id: "layer", action: .layer(.letters), width: 1.25, style: .modifier, label: "ABC"),
        ]
        if includeGlobe { bottom.append(globeKey(width: 1.0)) }
        bottom += [
            backspaceKey(width: 1.25),
            KeySpec(id: "space", action: .space, width: 0, style: .space, label: "space"),
            KeySpec(id: "return", action: .newline, width: 1.75, style: .special, label: nil)
        ]
        return [
            emojiRow("😀😃😄😁😆😅😂🤣"),
            emojiRow("😊😇🙂🙃😉😌😍🥰"),
            emojiRow("😘😗😙😚😋😛😝😜"),
            emojiRow("🤔🤨😐😑😶🙄😏😣"),
            bottom
        ]
    }

    private static func emojiRow(_ text: String) -> [KeySpec] {
        text.map { emoji in
            let value = String(emoji)
            return KeySpec(id: "emoji-\(value)", action: .insert(lower: value, upper: nil), width: 1, style: .emoji)
        }
    }

    // MARK: - Builders

    private static func bottomRow(leading: KeySpec, includeEmoji: Bool, includeGlobe: Bool, returnStyle: KeyStyle, returnLabel: String?) -> [KeySpec] {
        var row: [KeySpec] = [leading]
        if includeGlobe { row.append(globeKey(width: 1.0)) }
        if includeEmoji {
            row.append(KeySpec(id: "emoji", action: .emoji, width: 1.0, style: .modifier))
        }
        row.append(KeySpec(id: "space", action: .space, width: 0, style: .space, label: "space"))
        row.append(KeySpec(id: "return", action: .newline, width: 1.75, style: returnStyle, label: returnLabel))
        return row
    }

    /// One key per character of `text`. When `shifted` is true, shift produces the uppercase variant.
    private static func characters(_ text: String, shifted: Bool) -> [KeySpec] {
        text.map { character in
            let lower = String(character)
            let upper = shifted ? lower.uppercased() : nil
            return KeySpec(id: "char-\(lower)", action: .insert(lower: lower, upper: upper))
        }
    }

    private static let shiftKey = KeySpec(id: "shift", action: .shift, width: 1.25, style: .modifier)

    private static func backspaceKey(width: CGFloat) -> KeySpec {
        KeySpec(id: "backspace", action: .backspace, width: width, style: .modifier)
    }

    private static func globeKey(width: CGFloat) -> KeySpec {
        KeySpec(id: "globe", action: .globe, width: width, style: .modifier)
    }

    private static func layerKey(_ target: KeyboardLayer, label: String) -> KeySpec {
        KeySpec(id: "layer", action: .layer(target), width: 1.25, style: .modifier, label: label)
    }

    // MARK: - Text for a key

    /// The label a key shows for the current shift state.
    static func title(for spec: KeySpec, shift: ShiftState) -> String? {
        if let fixed = spec.fixedLabel { return fixed }
        switch spec.action {
        case .insert(let lower, let upper):
            return (shift == .off ? lower : (upper ?? lower))
        case .newline:
            return "return"
        case .space:
            return "space"
        case .backspace, .shift, .globe, .emoji, .layer:
            return nil
        }
    }

    /// True for keys that type text on their own (letters, digits, punctuation, space, return).
    static func text(for spec: KeySpec, shift: ShiftState) -> String? {
        switch spec.action {
        case .insert(let lower, let upper):
            return shift == .off ? lower : (upper ?? lower)
        case .space:
            return " "
        case .newline:
            return "\n"
        case .backspace, .shift, .globe, .emoji, .layer:
            return nil
        }
    }

    /// The return key's label, matching the host text field's return-key type
    /// the way the stock keyboard does ("Search", "Send", "Go", …).
    static func returnTitle(for returnKeyType: UIReturnKeyType) -> String {
        switch returnKeyType {
        case .default: return "return"
        case .go: return "Go"
        case .google: return "Search"
        case .join: return "Join"
        case .next: return "Next"
        case .route: return "Route"
        case .search: return "Search"
        case .send: return "Send"
        case .yahoo: return "Search"
        case .done: return "Done"
        case .emergencyCall: return "Emergency"
        case .continue: return "Continue"
        @unknown default: return "return"
        }
    }
}
