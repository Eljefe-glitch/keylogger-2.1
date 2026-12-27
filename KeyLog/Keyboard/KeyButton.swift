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
        layer.cornerRadius = 5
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

        bodyView.layer.cornerRadius = 10
        bodyView.layer.cornerCurve = .continuous
        bodyView.layer.shadowColor = UIColor.black.cgColor
        bodyView.layer.shadowOpacity = 0.22
        bodyView.layer.shadowRadius = 3
        bodyView.layer.shadowOffset = CGSize(width: 0, height: 2)
        addSubview(bodyView)

        label.textAlignment = .center
        label.font = .systemFont(ofSize: 40, weight: .regular)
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
