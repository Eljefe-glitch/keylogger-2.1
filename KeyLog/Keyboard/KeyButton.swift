import UIKit

/// The design constants of the keyboard. Kept in one place so the metrics are
/// easy to tune to match the stock iPhone keyboard.
enum KeyMetrics {
    /// Transparent strip above the keys so a key's pop-up bubble can be drawn
    /// above the keyboard frame (a keyboard extension cannot draw outside its
    /// own view). It also brings the total height up to the stock keyboard's.
    static let bubbleOverflow: CGFloat = 41
    /// Height of the key area itself, like the stock keyboard's 216pt.
    static let keysHeight: CGFloat = 216
    /// Corner radius of a key. iOS 26 ("Liquid Glass") keys are noticeably
    /// rounder than older iOS keys.
    static let cornerRadius: CGFloat = 11
    /// Horizontal gap between keys.
    static let keyGap: CGFloat = 6
    /// Vertical gap between rows.
    static let rowGap: CGFloat = 12
    static let sideInset: CGFloat = 3
    static let topInset: CGFloat = 6
    static let bottomInset: CGFloat = 6
}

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

    /// Shift key state: off, one-shot (on) or locked (caps lock). Drawn the way iOS
    /// draws it — inactive grey, active white with a filled arrow, caps lock arrow.
    private var shiftActive = false

    init(spec: KeySpec, symbolName: String?) {
        self.spec = spec
        super.init(frame: .zero)

        setTitleColor(.label, for: .normal)
        titleLabel?.font = Self.font(for: spec.style)
        titleLabel?.adjustsFontSizeToFitWidth = true
        titleLabel?.minimumScaleFactor = 0.7
        titleLabel?.lineBreakMode = .byClipping
        layer.cornerRadius = KeyMetrics.cornerRadius
        layer.cornerCurve = .continuous
        clipsToBounds = true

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

    func setTitleText(_ text: String?) {
        setTitle(text, for: .normal)
    }

    /// Sets either a text title or an SF Symbol (used for the return key, which
    /// iOS 26 draws as an arrow icon when the field has no special action).
    func setTitleOrSymbol(title: String?, symbolName: String?) {
        setTitle(title, for: .normal)
        guard let symbolName else {
            setImage(nil, for: .normal)
            return
        }
        let config = UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
        setImage(UIImage(systemName: symbolName, withConfiguration: config), for: .normal)
    }

    /// Updates the shift key's glyph/colour: inactive arrow, filled arrow when a
    /// one-shot shift is active, lock arrow for caps lock — like the stock keyboard.
    func setShiftState(active: Bool, locked: Bool) {
        guard spec.action == .shift else { return }
        shiftActive = active
        setSymbol(named: locked ? "capslock" : (active ? "shift.fill" : "shift"), active: active)
        refreshAppearance()
    }

    private func setSymbol(named name: String, active: Bool) {
        let pointSize = Self.symbolPointSize(for: spec.style)
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: active ? .semibold : .regular)
        setImage(UIImage(systemName: name, withConfiguration: config), for: .normal)
    }

    /// Background colour for the key's style, given the current interface style.
    /// iOS 26 gives all ordinary keys the same glass tint; only the primary
    /// (return) key is blue.
    private func backgroundColor(for style: UIUserInterfaceStyle) -> UIColor {
        let dark = (style == .dark)
        switch spec.style {
        case .standard, .modifier, .space:
            return dark ? UIColor(white: 0.30, alpha: 1) : UIColor(white: 1.0, alpha: 0.96)
        case .special:
            // System blue, like the stock return key.
            return dark ? UIColor(red: 0.15, green: 0.53, blue: 1.0, alpha: 1)
                        : UIColor(red: 0.04, green: 0.48, blue: 1.0, alpha: 1)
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
        // The blue return key always has white text/glyphs.
        var foreground: UIColor = (spec.style == .special) ? .white : (dark ? .white : .black)

        if spec.action == .shift, shiftActive {
            // Active shift: lighter key with a black glyph, in both appearances (iOS style).
            base = dark ? UIColor(white: 0.92, alpha: 1) : .white
            foreground = .black
        }

        backgroundColor = isHighlighted ? base.withAlphaComponent(0.55) : base
        setTitleColor(foreground, for: .normal)
        tintColor = foreground
    }

    // MARK: - Style constants

    private static func font(for style: KeyStyle) -> UIFont {
        switch style {
        case .standard:
            // iOS 26 uses a slightly heavier letter weight than older iOS.
            return .systemFont(ofSize: 25, weight: .medium)
        case .modifier:
            return .systemFont(ofSize: 16, weight: .medium)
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

        bodyView.layer.cornerRadius = 13
        bodyView.layer.cornerCurve = .continuous
        bodyView.layer.shadowColor = UIColor.black.cgColor
        bodyView.layer.shadowOpacity = 0.22
        bodyView.layer.shadowRadius = 3
        bodyView.layer.shadowOffset = CGSize(width: 0, height: 2)
        addSubview(bodyView)

        label.textAlignment = .center
        label.font = .systemFont(ofSize: 38, weight: .medium)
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
        let background: UIColor = isDarkMode ? UIColor(white: 0.52, alpha: 1) : .white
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
