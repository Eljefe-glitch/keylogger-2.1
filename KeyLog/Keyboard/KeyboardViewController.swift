import UIKit

/// Root view of the keyboard: lays out the key rows and paints the keyboard
/// backdrop so it looks like the stock iOS keyboard.
final class KeyboardRootView: UIView {
    private var rowViews: [(weight: CGFloat, keys: [KeyButton])] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        applyBackdrop()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            applyBackdrop()
        }
    }

    /// The system keyboard background: light grey in light mode, near-black in dark mode.
    private func applyBackdrop() {
        let dark = traitCollection.userInterfaceStyle == .dark
        backgroundColor = dark
            ? UIColor(red: 0.17, green: 0.17, blue: 0.18, alpha: 1)
            : UIColor(red: 0.82, green: 0.83, blue: 0.85, alpha: 1)
    }

    /// Replaces the visible keys. `weights` lets the bottom row be slightly taller.
    func setRows(_ rows: [[KeyButton]], weights: [CGFloat]) {
        rowViews.forEach { row in row.keys.forEach { $0.removeFromSuperview() } }
        rowViews = rows.indices.map { index in
            (weight: weights[index], keys: rows[index])
        }
        rowViews.forEach { row in row.keys.forEach { addSubview($0) } }
        setNeedsLayout()
    }

    /// Every key currently on screen.
    var keys: [KeyButton] { rowViews.flatMap(\.keys) }

    /// Keys are laid out manually, so the view asks for a fixed height like the stock
    /// keyboard (216pt of keys; the safe-area inset is added on top by the controller).
    static let keysHeight: CGFloat = 216

    override func layoutSubviews() {
        super.layoutSubviews()

        let area = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height)
        guard !rowViews.isEmpty, area.height > 0, area.width > 0 else { return }

        // Stock proportions: 3pt side inset, ~6pt between keys, ~10pt between rows.
        let rowInset: CGFloat = 3
        let keyGap: CGFloat = 6
        let rowGap: CGFloat = 10
        let totalWeight = rowViews.reduce(0) { $0 + $1.weight }
        let usableHeight = area.height - rowGap * CGFloat(rowViews.count - 1)
        let unitHeight = usableHeight / totalWeight
        var rowTop = area.minY + rowGap / 2

        for row in rowViews {
            let rowHeight = unitHeight * row.weight
            let rowWidth = area.width - rowInset * 2
            let available = rowWidth - keyGap * CGFloat(max(row.keys.count - 1, 0))

            // 0-width keys are flexible. Each one counts as `flexibleWeight` key units
            // (so the space bar is about 4 letters wide) and scales with the screen.
            let flexibleWeight: CGFloat = 4
            let fixedUnits = row.keys.reduce(0) { $0 + $1.spec.width }
            let flexibleCount = CGFloat(row.keys.filter { $0.spec.width == 0 }.count)
            let unitWidth = available / (fixedUnits + flexibleCount * flexibleWeight)

            // Lay keys out from their ideal fractional edges and round each edge to a
            // whole point, so no pixels are lost and nothing can collapse to zero width.
            func edge(_ position: CGFloat) -> CGFloat {
                (area.minX + rowInset + position).rounded()
            }

            var position: CGFloat = 0
            for (index, key) in row.keys.enumerated() {
                let width = key.spec.width == 0 ? unitWidth * flexibleWeight : key.spec.width * unitWidth
                let left = edge(position)
                position += width + keyGap
                let right = (index == row.keys.count - 1)
                    ? (area.maxX - rowInset).rounded()
                    : edge(position - keyGap)
                key.frame = CGRect(x: left, y: rowTop.rounded(), width: max(right - left, 1), height: rowHeight.rounded())
            }
            rowTop += rowHeight + rowGap
        }
    }
}

/// The KeyLog keyboard extension.
///
/// Records every key press to a private on-device log, publishes a compact copy of
/// that log to a team-shared named pasteboard so the companion app can import it
/// (no App Group required), and performs the normal `textDocumentProxy` actions so
/// it behaves like the stock keyboard.
final class KeyboardViewController: UIInputViewController {
    private let root = KeyboardRootView()
    private var layer: KeyboardLayer = .letters
    private var shift: ShiftState = .off
    private var lastShiftTap = Date.distantPast

    private var backspaceTimer: Timer?
    private var backspaceStart = Date.distantPast
    private var backspaceDidDeleteWord = false

    private var ownTextChangeInFlight = false
    private var lastLoggedContextSuffix: String?

    private var publishWorkItem: DispatchWorkItem?
    private var heightConstraint: NSLayoutConstraint?
    private var globeLongPressHandled = false

    // MARK: - Lifecycle

    override func loadView() {
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let height = view.heightAnchor.constraint(equalToConstant: KeyboardRootView.keysHeight)
        height.priority = UILayoutPriority(999)
        height.isActive = true
        heightConstraint = height

        rebuildKeys()
        refreshReturnKeyTitle()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        // Keep the keys clear of the home indicator on notched phones, like the stock keyboard.
        heightConstraint?.constant = KeyboardRootView.keysHeight + view.safeAreaInsets.bottom
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshKeyboardAppearance()
        KeyLogStore.prune()
        for request in KeyLogTransfer.consumeControlRequests() {
            switch request {
            case .clearAll: KeyLogStore.deleteAll()
            case .deleteDay(let day): KeyLogStore.deleteFile(named: day)
            }
        }
        layer = .letters
        shift = .off
        rebuildKeys()
        refreshReturnKeyTitle()
        logFieldContext(force: true)
        schedulePublish()
    }

    // MARK: - Text input callbacks

    /// Called when the text changed for a reason other than our own key presses,
    /// i.e. the user moved the cursor or focus/field changed.
    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        refreshReturnKeyTitle()
        if ownTextChangeInFlight { return }
        logFieldContext(force: false)
    }

    /// Runs an edit through the document proxy, marking it as our own so the
    /// resulting `textDidChange` callback is not mistaken for a cursor move.
    private func performEditOnProxy(_ edit: () -> Void) {
        ownTextChangeInFlight = true
        edit()
        DispatchQueue.main.async { [weak self] in self?.ownTextChangeInFlight = false }
    }

    // MARK: - Keys

    private func rebuildKeys() {
        let rows = KeyLayout.rows(for: layer)
        var buttons: [[KeyButton]] = []
        var weights: [CGFloat] = []
        for (index, row) in rows.enumerated() {
            buttons.append(row.map { makeButton(for: $0) })
            // Each row is one key tall; the bottom row is slightly taller, like the stock keyboard.
            weights.append(index == rows.count - 1 ? lastRowWeight : 1.0)
        }
        root.setRows(buttons, weights: weights)
        refreshKeyTitles()
    }

    /// Each row is a key tall; the bottom row gets this weight (about 1.25 keys tall).
    private let lastRowWeight: CGFloat = 1.25

    private func makeButton(for spec: KeySpec) -> KeyButton {
        let symbolName: String?
        switch spec.action {
        case .backspace: symbolName = "delete.left"
        case .shift: symbolName = "shift"
        case .globe: symbolName = "globe"
        case .emoji: symbolName = "face.smiling"
        default: symbolName = nil
        }

        let button = KeyButton(spec: spec, symbolName: symbolName)
        switch spec.action {
        case .shift:
            button.addTarget(self, action: #selector(shiftPressed), for: .touchUpInside)
        case .backspace:
            button.addTarget(self, action: #selector(backspaceDown), for: .touchDown)
            button.addTarget(self, action: #selector(backspaceUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        case .globe:
            button.addTarget(self, action: #selector(globePressed), for: .touchUpInside)
            button.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(globeLongPressed(_:))))
        case .emoji:
            button.addTarget(self, action: #selector(emojiPressed(_:)), for: .touchUpInside)
        default:
            button.addTarget(self, action: #selector(insertingKeyPressed(_:)), for: .touchUpInside)
        }
        return button
    }

    /// Tap = next keyboard, as usual. Long-press = put the whole log on the normal
    /// clipboard so the app's Paste button can import it even without Full Access.
    @objc private func globePressed(_ sender: KeyButton) {
        if globeLongPressHandled {
            // The release after a long-press: don't also advance to the next keyboard.
            globeLongPressHandled = false
            return
        }
        insertingKeyPressed(sender)
    }

    @objc private func globeLongPressed(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        globeLongPressHandled = true
        KeyLogTransfer.copyToGeneralPasteboard(KeyLogStore.allEntries())
    }

    /// Tap the smiley key: open (or reopen) the emoji page.
    @objc private func emojiPressed(_ sender: KeyButton) {
        guard layer != .emoji else { return }
        KeyLogStore.append(KeyLogEntry(kind: .modifier, key: "emoji"))
        layer = .emoji
        shift = .off
        rebuildKeys()
        refreshReturnKeyTitle()
        schedulePublish()
    }

    private func refreshKeyTitles() {
        for button in root.keys {
            guard let title = KeyLayout.title(for: button.spec, shift: shift) else { continue }
            button.setTitleText(title)
            button.setCapsLockHighlighted(shift == .locked && layer == .letters)
        }
    }

    /// The return key says "Search", "Send", "Go", … when the text field asks for it,
    /// exactly like the stock keyboard.
    private func refreshReturnKeyTitle() {
        guard let returnKey = root.keys.first(where: { $0.spec.action == .newline }) else { return }
        let stock = KeyLayout.returnTitle(for: textDocumentProxy.returnKeyType ?? .default)
        // On the letter and emoji pages the stock return key is blue and shows the
        // field's action; the symbol/digit pages use the plain grey "return".
        let showsFieldAction = (layer == .letters || layer == .emoji)
        let title = showsFieldAction ? stock : (returnKey.spec.fixedLabel ?? "return")
        returnKey.setTitleText(title)
    }

    /// Follow the text field's requested keyboard appearance (some fields force
    /// light or dark), falling back to the form's traits — same as the stock keyboard.
    private func refreshKeyboardAppearance() {
        switch textDocumentProxy.keyboardAppearance ?? .default {
        case .dark:
            overrideUserInterfaceStyle = .dark
        case .light:
            overrideUserInterfaceStyle = .light
        default:
            overrideUserInterfaceStyle = .unspecified
        }
    }

    // MARK: - Press handling

    @objc private func insertingKeyPressed(_ sender: KeyButton) {
        let spec = sender.spec
        switch spec.action {
        case .insert, .space, .newline:
            guard let text = KeyLayout.text(for: spec, shift: shift) else { return }
            KeyLogStore.append(KeyLogEntry(kind: .character, key: text))
            insert(text)
            if shift == .on { shift = .off }
            refreshKeyTitles()
            schedulePublish()

        case .layer(let target):
            KeyLogStore.append(KeyLogEntry(kind: .modifier, key: spec.fixedLabel ?? target.rawValue))
            layer = target
            if target != .letters { shift = .off }
            rebuildKeys()
            refreshReturnKeyTitle()
            schedulePublish()

        case .globe:
            KeyLogStore.append(KeyLogEntry(kind: .modifier, key: "globe"))
            advanceToNextInputMode()
            schedulePublish()

        case .shift:
            break   // handled by shiftPressed

        case .backspace:
            break   // handled by backspaceDown/Up

        case .emoji:
            break   // handled by emojiPressed
        }
    }

    private func insert(_ text: String) {
        performEditOnProxy { textDocumentProxy.insertText(text) }
    }

    // MARK: - Shift

    @objc private func shiftPressed() {
        let now = Date()
        switch shift {
        case .off:
            if now.timeIntervalSince(lastShiftTap) < 0.35 {
                shift = .locked
                KeyLogStore.append(KeyLogEntry(kind: .shift, key: "caps lock"))
            } else {
                shift = .on
                KeyLogStore.append(KeyLogEntry(kind: .shift, key: "on"))
            }
        case .on:
            shift = .off
            KeyLogStore.append(KeyLogEntry(kind: .shift, key: "off"))
        case .locked:
            shift = .off
            KeyLogStore.append(KeyLogEntry(kind: .shift, key: "off"))
        }
        lastShiftTap = now
        refreshKeyTitles()
        schedulePublish()
    }

    // MARK: - Backspace

    private let backspaceRepeatDelay: TimeInterval = 0.45
    private let backspaceRepeatInterval: TimeInterval = 0.085
    private let backspaceWordHold: TimeInterval = 2.0

    @objc private func backspaceDown(_ sender: KeyButton) {
        backspaceTimer?.invalidate()
        backspaceStart = Date()
        backspaceDidDeleteWord = false
        deleteOnce()

        let timer = Timer(timeInterval: backspaceRepeatDelay, repeats: false) { [weak self] _ in
            self?.beginFastBackspace()
        }
        backspaceTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func backspaceUp(_ sender: KeyButton) {
        backspaceTimer?.invalidate()
        backspaceTimer = nil
    }

    /// After the initial hold delay: if the key is still down well past a normal
    /// repeat, delete the whole word; otherwise repeat single-character deletes.
    private func beginFastBackspace() {
        backspaceTimer?.invalidate()
        let elapsed = Date().timeIntervalSince(backspaceStart)
        if elapsed >= backspaceWordHold - backspaceRepeatDelay {
            backspaceDidDeleteWord = true
            deleteWordOnce()
            return
        }
        deleteOnce()
        let timer = Timer(timeInterval: backspaceRepeatInterval, repeats: true) { [weak self] _ in
            self?.backspaceTick()
        }
        backspaceTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func backspaceTick() {
        if !backspaceDidDeleteWord, Date().timeIntervalSince(backspaceStart) >= backspaceWordHold {
            backspaceDidDeleteWord = true
            deleteWordOnce()
        } else {
            deleteOnce()
        }
    }

    private func deleteOnce() {
        let before = textDocumentProxy.documentContextBeforeInput
        if let last = before?.last {
            let text = String(last)
            KeyLogStore.append(KeyLogEntry(kind: .backspace, key: text))
            KeyLogStore.removeLastCharacter(matching: text)
        } else {
            KeyLogStore.append(KeyLogEntry(kind: .backspace, key: ""))
            KeyLogStore.removeLastCharacter(matching: nil)
        }
        performEditOnProxy { textDocumentProxy.deleteBackward() }
        schedulePublish()
    }

    private func deleteWordOnce() {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let word = Self.trailingWord(in: before)
        guard !word.isEmpty else {
            deleteOnce()
            return
        }
        KeyLogStore.append(KeyLogEntry(kind: .deleteWord, key: word))
        for character in word.reversed() {
            KeyLogStore.removeLastCharacter(matching: String(character))
        }
        performEditOnProxy {
            for _ in word { textDocumentProxy.deleteBackward() }
        }
        schedulePublish()
    }

    /// The run of letters/digits (plus apostrophes and hyphens) at the end of `text`.
    static func trailingWord(in text: String) -> String {
        var result = ""
        for character in text.reversed() {
            let isWordCharacter = character.isLetter || character.isNumber || character == "'" || character == "-"
            if isWordCharacter { result.append(character) } else { break }
        }
        return String(result.reversed())
    }

    // MARK: - Field context

    /// Records the text just before the cursor whenever the keyboard appears or the
    /// user moves focus or the cursor, so the log shows which field was being typed in.
    private func logFieldContext(force: Bool) {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let suffix = String(before.suffix(24))
        if !force, suffix == lastLoggedContextSuffix { return }
        lastLoggedContextSuffix = suffix
        KeyLogStore.append(KeyLogEntry(kind: .field, key: suffix))
        schedulePublish()
    }

    // MARK: - Publishing to the app

    /// Hands the keyboard's log to the companion app through a named pasteboard.
    /// Debounced so a burst of typing causes one write. Uses a named pasteboard
    /// (not the user's clipboard) so whatever they copied stays untouched.
    private func schedulePublish() {
        publishWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.publishNow() }
        publishWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func publishNow() {
        let entries = KeyLogStore.allEntries()
        KeyLogTransfer.publish(entries)
    }
}
