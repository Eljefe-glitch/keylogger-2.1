import UIKit

/// One horizontal row of keys. The row owns its keys and lays them out across
/// its own bounds, so the keyboard root only has to stack rows vertically.
final class KeyRowView: UIView {
    private(set) var keys: [KeyButton]

    init(keys: [KeyButton]) {
        self.keys = keys
        super.init(frame: .zero)
        backgroundColor = .clear
        keys.forEach { addSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !keys.isEmpty, bounds.width > 0, bounds.height > 0 else { return }

        // Stock proportions: 6pt between keys, whole-point frames (no 1px seams,
        // no key collapsing to zero width).
        let keyGap = KeyMetrics.keyGap
        let available = bounds.width - keyGap * CGFloat(keys.count - 1)

        // 0-width keys are flexible. Each one counts as `flexibleWeight` key units
        // (so the space bar is about 4 letters wide) and scales with the screen.
        let flexibleWeight: CGFloat = 4
        let fixedUnits = keys.reduce(0) { $0 + $1.spec.width }
        let flexibleCount = CGFloat(keys.filter { $0.spec.width == 0 }.count)
        let unitWidth = available / (fixedUnits + flexibleCount * flexibleWeight)

        func edge(_ position: CGFloat) -> CGFloat {
            (bounds.minX + position).rounded()
        }

        var position: CGFloat = 0
        let height = bounds.height.rounded()
        for (index, key) in keys.enumerated() {
            let width = key.spec.width == 0 ? unitWidth * flexibleWeight : key.spec.width * unitWidth
            let left = edge(position)
            position += width + keyGap
            let right = (index == keys.count - 1)
                ? bounds.maxX.rounded()
                : edge(position - keyGap)
            key.frame = CGRect(x: left, y: 0, width: max(right - left, 1), height: height)
        }
    }
}

/// Root view of the keyboard: stacks the rows and paints the keyboard backdrop
/// so it looks like the stock iOS keyboard.
final class KeyboardRootView: UIView {
    private var rows: [KeyRowView] = []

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

    /// Replaces the visible keys: one array of keys per row.
    func setRows(_ keyRows: [[KeyButton]]) {
        rows.forEach { $0.removeFromSuperview() }
        rows = keyRows.map { KeyRowView(keys: $0) }
        rows.forEach { addSubview($0) }
        setNeedsLayout()
    }

    /// Every key currently on screen.
    var keys: [KeyButton] { rows.flatMap { $0.keys } }

    /// The stock key area is 216pt tall. Above it sits a transparent strip that
    /// lets a key's pop-up bubble draw above the keyboard frame; below it (the
    /// home-indicator inset) stays empty backdrop, like the system keyboard.
    static var keysHeight: CGFloat { KeyMetrics.keysHeight }
    /// Full height of the keyboard's own content: the bubble strip plus the keys.
    static var totalHeight: CGFloat { KeyMetrics.bubbleOverflow + KeyMetrics.keysHeight }

    override func layoutSubviews() {
        super.layoutSubviews()

        // Keys live in a keysHeight-tall area that starts below the bubble strip.
        let areaHeight = min(max(bounds.height - KeyMetrics.bubbleOverflow, 0), Self.keysHeight)
        let area = CGRect(x: 0, y: KeyMetrics.bubbleOverflow, width: bounds.width, height: areaHeight)
        guard !rows.isEmpty, area.height > 0, area.width > 0 else { return }

        let rowInset = KeyMetrics.sideInset
        let rowGap = KeyMetrics.rowGap
        let rowHeight = (area.height - KeyMetrics.topInset - KeyMetrics.bottomInset - rowGap * CGFloat(rows.count - 1)) / CGFloat(rows.count)
        let rowWidth = area.width - rowInset * 2

        var rowTop = area.minY + KeyMetrics.topInset
        for row in rows {
            row.frame = CGRect(x: area.minX + rowInset, y: rowTop.rounded(), width: rowWidth, height: rowHeight.rounded())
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

    /// The key-popup bubble, added to the keyboard view (on top of the keys).
    private let previewBubble = KeyPreviewBubble()
    private weak var previewedKey: KeyButton?

    // MARK: - Lifecycle

    override func loadView() {
        view = root
        previewBubble.isHidden = true
        previewBubble.alpha = 0
        root.addSubview(previewBubble)
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let height = view.heightAnchor.constraint(equalToConstant: KeyboardRootView.totalHeight)
        height.priority = UILayoutPriority(999)
        height.isActive = true
        heightConstraint = height

        rebuildKeys()
        refreshReturnKeyTitle()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateHeight()
    }

    /// True on Face ID iPhones where iOS draws its own globe key below the
    /// keyboard (so the stock keyboard has no in-row globe either).
    private var hasSystemGlobeStrip: Bool {
        !needsInputModeSwitchKey
    }

    private func updateHeight() {
        // Keys stay in a 216pt area like the stock keyboard; the home-indicator
        // inset is kept below them as empty backdrop (that is where iOS draws its
        // own globe key on Face ID iPhones). The transparent strip above the keys
        // lets the pop-up bubble draw above the keyboard.
        let bottom = view.safeAreaInsets.bottom
        let constant = KeyboardRootView.totalHeight + bottom
        if heightConstraint?.constant != constant {
            heightConstraint?.constant = constant
        }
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

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // needsInputModeSwitchKey is only reliable once connected to the host app;
        // re-check so the in-row globe appears/disappears correctly for the device.
        refreshGlobeKeyIfNeeded()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        refreshGlobeKeyIfNeeded()
    }

    /// Rebuilds the keys when the system-globe situation differs from what the
    /// current layout was built for (e.g. the keyboard was created before the
    /// host connection was established).
    private func refreshGlobeKeyIfNeeded() {
        guard isViewLoaded else { return }
        let showsInRowGlobe = root.keys.contains { $0.spec.action == .globe }
        if showsInRowGlobe == hasSystemGlobeStrip {
            rebuildKeys()
            refreshReturnKeyTitle()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let key = previewedKey, let bubble = previewFrame(for: key) {
            previewBubble.frame = bubble
        }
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
        // Only show the in-row globe when iOS does not draw its own below the keyboard.
        let rows = KeyLayout.rows(for: layer, includeGlobe: !hasSystemGlobeStrip)
        let buttons = rows.map { row in row.map { makeButton(for: $0) } }
        root.setRows(buttons)
        // The preview bubble has to sit above the freshly added keys.
        root.bringSubviewToFront(previewBubble)
        refreshKeyTitles()
        updateHeight()
    }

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

        // Character keys get the stock-style magnified preview on touch-down,
        // hidden again on release, cancel or when the finger slides off the key.
        if case .insert = spec.action {
            button.addTarget(self, action: #selector(keyPreviewDown(_:)), for: .touchDown)
            button.addTarget(self, action: #selector(keyPreviewUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        }
        return button
    }

    // MARK: - Key preview bubble

    @objc private func keyPreviewDown(_ sender: KeyButton) {
        // Like the stock keyboard: preview for character keys only — not space,
        // not the emoji grid.
        guard let text = KeyLayout.text(for: sender.spec, shift: shift),
              sender.spec.style != .space, sender.spec.style != .emoji else { return }
        let dark = (followsDarkAppearance)
        previewBubble.configure(text: text, dark: dark)
        previewedKey = sender
        if let frame = previewFrame(for: sender) {
            previewBubble.frame = frame
        }
        previewBubble.isHidden = false
        previewBubble.alpha = 1
    }

    @objc private func keyPreviewUp(_ sender: KeyButton) {
        hidePreview()
    }

    private func hidePreview() {
        previewBubble.isHidden = true
        previewedKey = nil
    }

    /// Frame for the bubble above `key`, inside the keyboard's own bounds. The
    /// transparent strip at the top of the root view gives the bubble room to
    /// rise above the top row of keys.
    private func previewFrame(for key: KeyButton) -> CGRect? {
        guard let container = key.superview, root.bounds.width > 0 else { return nil }
        let keyFrame = root.convert(key.frame, from: container)
        let bubbleWidth = max(keyFrame.width * 1.12, 46)
        let bubbleHeight = CGFloat(74)
        var x = keyFrame.midX - bubbleWidth / 2
        x = min(max(x, 2), root.bounds.width - bubbleWidth - 2)
        // Bottom edge of the bubble sits just inside the key's top edge.
        let y = max(keyFrame.minY - bubbleHeight + 6, 0)
        return CGRect(x: x, y: y, width: bubbleWidth, height: bubbleHeight)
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
            // Every key is refreshed — the shift key has no title but must still
            // update its arrow/glyph for the current shift state.
            button.setShiftState(active: shift != .off && layer == .letters, locked: shift == .locked)
            if let title = KeyLayout.title(for: button.spec, shift: shift) {
                button.setTitleText(title)
            }
        }
    }

    /// True when the keys should be drawn in their dark style (follows the host
    /// text field's appearance, like the stock keyboard).
    private var followsDarkAppearance: Bool {
        switch textDocumentProxy.keyboardAppearance ?? .default {
        case .dark: return true
        case .light: return false
        default: return traitCollection.userInterfaceStyle == .dark
        }
    }

    /// The return key says "Search", "Send", "Go", … when the text field asks for it,
    /// exactly like the stock keyboard. On iOS 26 the plain "return" key is a
    /// return-arrow icon rather than text.
    private func refreshReturnKeyTitle() {
        guard let returnKey = root.keys.first(where: { $0.spec.action == .newline }) else { return }
        let stock = KeyLayout.returnTitle(for: textDocumentProxy.returnKeyType ?? .default)
        // On the letter and emoji pages the stock return key is blue and shows the
        // field's action; the symbol/digit pages use the plain grey "return".
        let showsFieldAction = (layer == .letters || layer == .emoji)
        let title = showsFieldAction ? stock : (returnKey.spec.fixedLabel ?? "return")

        let usesArrowIcon = (title == "return" && keyUsesArrowReturnIcon)
        returnKey.setTitleOrSymbol(title: usesArrowIcon ? nil : title,
                                   symbolName: usesArrowIcon ? "arrow.turn.down.left" : nil)
    }

    /// iOS 26 draws the plain return key as an arrow icon instead of the word
    /// "return". Checked at runtime so older iOS keeps the text.
    private var keyUsesArrowReturnIcon: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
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
            // Stock behaviour: one-shot shift is cancelled after a character key,
            // but stays on after space/return.
            if shift == .on, case .insert = spec.action { shift = .off }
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
