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

    /// Shift key state: off, one-shot (on) or locked (caps lock).
    private var shiftActive = false

    /// The small language/dictation marker shown in the corner of the space bar,
    /// like the one the iOS 26 keyboard draws.
    private var spaceBadge: UILabel?

    init(spec: KeySpec, symbolName: String?) {
        self.spec = spec
        super.init(frame: .zero)

        setTitleColor(.label, for: .normal)
        titleLabel?.font = Self.font(for: spec.style)
        titleLabel?.adjustsFontSizeToFitWidth = true
        titleLabel?.minimumScaleFactor = 0.7
        titleLabel?.lineBreakMode = .byClipping
        layer.cornerRadius = Self.cornerRadius
        layer.cornerCurve = .continuous

        if spec.style == .space {
            let badge = UILabel()
            badge.text = "A"
            badge.font = .systemFont(ofSize: 12, weight: .medium)
            badge.textAlignment = .right
            addSubview(badge)
            spaceBadge = badge
        }

        if let symbolName {
            setSymbol(named: symbolName, active: false)
        }
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isHighlighted: Bool {
        didSet { refreshAppearance() }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            refreshAppearance()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let badge = spaceBadge {
            let size = badge.sizeThatFits(bounds.size)
            badge.frame = CGRect(x: bounds.width - size.width - 9,
                                 y: bounds.height - size.height - 5,
                                 width: size.width,
                                 height: size.height)
        }
    }

    func setTitleText(_ text: String?) {
        setTitle(text, for: .normal)
    }

    /// Sets either a text title or an SF Symbol (used for the return key, which
    /// the stock keyboard draws as an arrow icon when the field has no special action).
    func setTitleOrSymbol(title: String?, symbolName: String?) {
        setTitle(title, for: .normal)
        guard let symbolName else {
            setImage(nil, for: .normal)
            return
        }
        let config = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        setImage(UIImage(systemName: symbolName, withConfiguration: config), for: .normal)
    }

    /// Updates the shift key's glyph/colour: the stock iOS 26 keyboard draws a
    /// filled arrow, getting brighter when shift is active or caps lock is on.
    func setShiftState(active: Bool, locked: Bool) {
        guard spec.action == .shift else { return }
        shiftActive = active
        setSymbol(named: locked ? "capslock.fill" : "shift.fill", active: active || locked)
        refreshAppearance()
    }

    private func setSymbol(named name: String, active: Bool) {
        let pointSize = Self.symbolPointSize(for: spec.style)
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: active ? .semibold : .medium)
        setImage(UIImage(systemName: name, withConfiguration: config), for: .normal)
    }

    /// Background colour for the key's style, given the current interface style.
    /// iOS 26 draws every ordinary key (letters, modifiers, space and the grey
    /// return key) with the same glass tint on top of the keyboard panel.
    private func backgroundColor(for style: UIUserInterfaceStyle) -> UIColor {
        let dark = (style == .dark)
        switch spec.style {
        case .standard, .modifier, .special, .space:
            // Dark: medium grey keys on the near-black panel (like the screenshot).
            // Light: white keys on the light grey panel.
            return dark ? UIColor(white: 0.31, alpha: 1) : .white
        case .emoji:
            return .clear
        }
    }

    private func refreshAppearance() {
        let style = followsHostAppearance ? traitCollection.userInterfaceStyle : .light
        let dark = (style == .dark)

        if spec.style == .emoji {
            // Borderless emoji cell: no resting background, grey highlight while pressed
            // (like the stock emoji keyboard).
            backgroundColor = isHighlighted ? UIColor(white: 0.50, alpha: 0.35) : .clear
            return
        }

        var base = backgroundColor(for: style)
        var foreground: UIColor = dark ? .white : .black

        if spec.action == .shift, shiftActive {
            // Active shift / caps lock: slightly brighter key with a brighter glyph.
            base = dark ? UIColor(white: 0.42, alpha: 1) : UIColor(white: 0.93, alpha: 1)
            foreground = dark ? .white : .black
        }

        backgroundColor = isHighlighted ? base.withAlphaComponent(0.55) : base
        setTitleColor(foreground, for: .normal)
        tintColor = foreground
        spaceBadge?.textColor = foreground.withAlphaComponent(0.45)
    }

    // MARK: - Style constants

    private static let cornerRadius: CGFloat = 10

    private static func font(for style: KeyStyle) -> UIFont {
        switch style {
        case .standard:
            // The wide, medium-weight uppercase letters of the iOS 26 keyboard.
            return .systemFont(ofSize: 25, weight: .medium)
        case .modifier:
            return .systemFont(ofSize: 17, weight: .medium)
        case .special:
            return .systemFont(ofSize: 17, weight: .semibold)
        case .space:
            return .systemFont(ofSize: 16, weight: .regular)
        case .emoji:
            return .systemFont(ofSize: 27, weight: .regular)
        }
    }

    private static func symbolPointSize(for style: KeyStyle) -> CGFloat {
        switch style {
        case .standard: return 20
        case .modifier, .special, .space: return 18
        case .emoji: return 24
        }
    }
}

/// The magnified key preview ("pop-up") shown above a key while it is pressed,
/// like the stock iOS keyboard's character preview.
final class KeyPreviewBubble: UIView {
    private let bodyView = UIView()
    private let label = UILabel()
    private let tailLayer = CAShapeLayer()
    private var isDarkMode = false

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear

        bodyView.layer.cornerRadius = 12
        bodyView.layer.cornerCurve = .continuous
        bodyView.layer.shadowColor = UIColor.black.cgColor
        bodyView.layer.shadowOpacity = 0.22
        bodyView.layer.shadowRadius = 3
        bodyView.layer.shadowOffset = CGSize(width: 0, height: 2)
        addSubview(bodyView)

        label.textAlignment = .center
        label.font = .systemFont(ofSize: 40, weight: .medium)
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        bodyView.addSubview(label)

        layer.addSublayer(tailLayer)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(text: String, dark: Bool) {
        label.text = text
        isDarkMode = dark
        applyColors()
    }

    private func applyColors() {
        let background: UIColor = isDarkMode ? UIColor(white: 0.42, alpha: 1) : .white
        bodyView.backgroundColor = background
        tailLayer.fillColor = background.cgColor
        label.textColor = isDarkMode ? .white : .black
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let tailHeight: CGFloat = 7
        bodyView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height - tailHeight)
        label.frame = bodyView.bounds.insetBy(dx: 4, dy: 2)

        // Small downward-pointing tail under the bubble.
        let path = UIBezierPath()
        let halfWidth: CGFloat = 8
        path.move(to: CGPoint(x: bounds.midX - halfWidth, y: bounds.height - tailHeight))
        path.addLine(to: CGPoint(x: bounds.midX, y: bounds.height))
        path.addLine(to: CGPoint(x: bounds.midX + halfWidth, y: bounds.height - tailHeight))
        path.close()
        tailLayer.path = path.cgPath
    }
}
