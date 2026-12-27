import UIKit

/// A single keyboard key. Draws its own rounded background and optional SF Symbol
/// label, so no image assets are needed. Uses `UIButton` so taps work reliably
/// inside a keyboard extension.
final class KeyButton: UIButton {
    let spec: KeySpec

    /// True when the key's look should follow the host text field's appearance
    /// (light keyboard in a light form, dark keyboard in a dark form) rather than
    /// the device's system appearance. Keyboard extensions receive the form's
    /// traits, so this matches what the system keyboard would do.
    var followsHostAppearance = true

    init(spec: KeySpec, symbolName: String?) {
        self.spec = spec
        super.init(frame: .zero)

        setTitleColor(.label, for: .normal)
        titleLabel?.font = Self.font(for: spec.style)
        titleLabel?.adjustsFontSizeToFitWidth = true
        titleLabel?.minimumScaleFactor = 0.7
        titleLabel?.lineBreakMode = .byClipping
        layer.cornerRadius = 5
        layer.cornerCurve = .continuous
        clipsToBounds = true

        if let symbolName {
            let config = UIImage.SymbolConfiguration(pointSize: Self.symbolPointSize(for: spec.style), weight: .regular)
            setImage(UIImage(systemName: symbolName, withConfiguration: config), for: .normal)
        }
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isHighlighted: Bool {
        didSet { refreshAppearance() }
    }

    override var isSelected: Bool {
        didSet { refreshAppearance() }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            refreshAppearance()
        }
    }

    func setTitleText(_ text: String?) {
        setTitle(text, for: .normal)
    }

    /// Shows or hides the caps-lock highlighting (the shift key drawn inverted).
    func setCapsLockHighlighted(_ highlighted: Bool) {
        if spec.action == .shift { isSelected = highlighted }
    }

    /// Background colour for the key's style, given the current interface style.
    /// Colours are resolved against the *current* trait collection, so a keyboard
    /// inside a light form on a dark-mode phone still looks like the system one.
    private func backgroundColor(for style: UIUserInterfaceStyle) -> UIColor {
        let dark = (style == .dark)
        switch spec.style {
        case .standard:
            return dark ? UIColor(white: 0.42, alpha: 1) : .white
        case .modifier:
            return dark ? UIColor(white: 0.30, alpha: 1) : UIColor(red: 0.67, green: 0.70, blue: 0.75, alpha: 1)
        case .special:
            return dark ? UIColor(red: 0.25, green: 0.47, blue: 0.96, alpha: 1)
                        : UIColor(red: 0.20, green: 0.48, blue: 0.96, alpha: 1)
        case .space:
            return dark ? UIColor(white: 0.42, alpha: 1) : .white
        case .emoji:
            return .clear
        }
    }

    private func refreshAppearance() {
        let style = followsHostAppearance ? traitCollection.userInterfaceStyle : .light
        let base = backgroundColor(for: style)
        let foreground: UIColor = (style == .dark) ? .white : .black

        if spec.style == .emoji {
            // Borderless emoji cell: no resting background, grey highlight while pressed
            // (like the stock emoji keyboard).
            backgroundColor = isHighlighted ? UIColor(white: 0.50, alpha: 0.35) : .clear
            return
        } else if isHighlighted {
            backgroundColor = base.withAlphaComponent(0.55)
            setTitleColor(foreground, for: .normal)
            tintColor = foreground
        } else if spec.action == .shift, isSelected {
            // Caps lock: inverted (light key on dark, dark key on light), like iOS.
            backgroundColor = (style == .dark) ? UIColor(white: 0.92, alpha: 1) : UIColor(white: 0.30, alpha: 1)
            setTitleColor((style == .dark) ? .black : .white, for: .normal)
            tintColor = (style == .dark) ? .black : .white
        } else {
            backgroundColor = base
            setTitleColor(foreground, for: .normal)
            tintColor = foreground
        }
    }

    // MARK: - Style constants

    private static func font(for style: KeyStyle) -> UIFont {
        switch style {
        case .standard:
            return .systemFont(ofSize: 24, weight: .regular)
        case .modifier:
            return .systemFont(ofSize: 16, weight: .regular)
        case .special:
            return .systemFont(ofSize: 16, weight: .semibold)
        case .space:
            return .systemFont(ofSize: 16, weight: .regular)
        case .emoji:
            return .systemFont(ofSize: 27, weight: .regular)
        }
    }

    private static func symbolPointSize(for style: KeyStyle) -> CGFloat {
        switch style {
        case .standard: return 20
        case .modifier, .special, .space: return 17
        case .emoji: return 24
        }
    }
}
