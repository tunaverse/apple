import UIKit

/// The keys a phone's keyboard lacks, in a row over it. They are told to Tuna's page, which gives them their place among typed ones.
final class KeyRow: UIView {
    enum Modifier: String { case control, meta = "alt", command = "super" }

    struct Key {
        enum Action: Equatable {
            case modifier(Modifier)
            /// By the name a web page has for it, with the modifiers a key of its own brings.
            case key(String, [Modifier] = [])
        }

        /// What stands on it: a word, a character, or a symbol of the system's.
        let face: Face
        /// What VoiceOver says.
        let name: String
        let action: Action
        var repeats = false

        enum Face: Equatable { case text(String), symbol(String) }

        static func modifier(_ text: String, _ name: String, _ modifier: Modifier) -> Key { Key(face: .text(text), name: name, action: .modifier(modifier)) }
        static func sign(_ sign: String, _ name: String) -> Key { Key(face: .text(sign), name: name, action: .key(sign)) }
        static func symbol(_ symbol: String, _ name: String, _ key: String, repeats: Bool = false) -> Key {
            Key(face: .symbol(symbol), name: name, action: .key(key), repeats: repeats)
        }
    }

    static let keys: [Key] = [
        Key(face: .text("Esc"), name: "Escape", action: .key("Escape")),
        Key(face: .text("Tab"), name: "Tab", action: .key("Tab")),
        .modifier("Ctrl", "Control", .control),
        .modifier("Meta", "Meta", .meta),
        .symbol("arrow.left", "Left", "ArrowLeft", repeats: true),
        .symbol("arrow.down", "Down", "ArrowDown", repeats: true),
        .symbol("arrow.up", "Up", "ArrowUp", repeats: true),
        .symbol("arrow.right", "Right", "ArrowRight", repeats: true),
        Key(face: .text("M-x"), name: "Meta x", action: .key("x", [.meta])),
        Key(face: .text("C-g"), name: "Control g", action: .key("g", [.control])),
        .modifier("Cmd", "Command", .command),
        .symbol("return", "Return", "Enter"),
        .symbol("delete.left", "Delete", "Backspace", repeats: true),
        .sign("-", "Hyphen"), .sign("/", "Slash"), .sign("(", "Left parenthesis"), .sign(")", "Right parenthesis"),
        .sign("[", "Left bracket"), .sign("]", "Right bracket"), .sign("'", "Apostrophe"), .sign("\"", "Quotation mark"),
        .sign("`", "Grave accent"), .sign(";", "Semicolon"), .sign(":", "Colon"), .sign("_", "Underscore"), .sign("*", "Asterisk"),
        .sign("~", "Tilde"), .sign("|", "Vertical bar"), .sign("\\", "Backslash"), .sign("#", "Number sign"), .sign("=", "Equals"),
        .sign("+", "Plus"), .sign("<", "Less than"), .sign(">", "Greater than"), .sign("{", "Left brace"), .sign("}", "Right brace"),
    ]

    /// Gives the page a message.
    var send: ([String: Any]) -> Void = { _ in }
    var onKeyboardKey: () -> Void = {}
    private(set) var held = HeldModifiers()

    private let scroll = KeyScroll()
    private let keyboardKey = RowButton(face: .symbol("keyboard"), name: "Keyboard")
    private var modifierKeys: [Modifier: RowButton] = [:]
    private let tick = UIImpactFeedbackGenerator(style: .light)
    private var repeating: Task<Void, Never>?
    private var isRepeating = false

    static let height: CGFloat = 44

    init(menu: UIMenu) {
        super.init(frame: .zero)
        accessibilityIdentifier = "keys"
        let row = UIStackView(arrangedSubviews: Self.keys.map(button))
        scroll.addSubview(row)
        keyboardKey.menu = menu
        keyboardKey.addAction(UIAction { [weak self] _ in self?.onKeyboardKey() }, for: .touchUpInside)
        for view in [scroll, keyboardKey] { addSubview(view) }
        for view in [scroll, row, keyboardKey] { view.translatesAutoresizingMaskIntoConstraints = false }
        let sides = safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            scroll.leadingAnchor.constraint(equalTo: sides.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: keyboardKey.leadingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor), scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            keyboardKey.trailingAnchor.constraint(equalTo: sides.trailingAnchor, constant: -2),
            keyboardKey.topAnchor.constraint(equalTo: topAnchor), keyboardKey.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 2),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -2),
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor), row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not made from a storyboard") }

    private func button(_ key: Key) -> RowButton {
        let button = RowButton(face: key.face, name: key.name)
        func on(_ events: UIControl.Event, _ act: @escaping (KeyRow) -> Void) {
            button.addAction(UIAction { [weak self] _ in if let self { act(self) } }, for: events)
        }
        switch key.action {
        case .modifier(let modifier):
            modifierKeys[modifier] = button
            // Held from the moment the finger is down, since the next key may be typed before it is up.
            on(.touchDown) { $0.change { $0.fingerDown(modifier) } }
            on([.touchUpInside, .touchUpOutside]) { $0.change(ticks: false) { $0.fingerUp(modifier, at: .now) } }
            on(.touchCancel) { $0.change(ticks: false) { $0.fingerCancelled(modifier) } }
            button.onLock = { [weak self] in self?.change { $0.toggleLock(modifier) } }
        case .key(let name, let modifiers):
            let message: [String: Any] = ["type": "key", "key": name, "modifiers": modifiers.map(\.rawValue)]
            guard key.repeats else {
                on(.touchUpInside) { $0.press(message) }
                break
            }
            on(.touchDown) { $0.startRepeating(message) }
            on(.touchUpInside) { if $0.stopRepeating() { $0.press(message) } }
            on([.touchUpOutside, .touchCancel, .touchDragExit]) { _ = $0.stopRepeating() }
        }
        return button
    }

    private func press(_ message: [String: Any]) {
        tick.impactOccurred()
        send(message)
    }

    private func startRepeating(_ message: [String: Any]) {
        _ = stopRepeating()
        repeating = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.isRepeating = true
            self?.press(message)
            // The page gives a repeated key the modifiers it took the first time.
            let again = message.merging(["repeat": true]) { $1 }
            while true {
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled, let self, self.window != nil else { return }
                self.send(again)
            }
        }
    }

    /// Answers whether the press was too short to have repeated, so that the key is still to be sent.
    private func stopRepeating() -> Bool {
        defer { (repeating, isRepeating) = (nil, false) }
        repeating?.cancel()
        return repeating != nil && !isRepeating
    }

    private func change(ticks: Bool = true, _ change: (inout HeldModifiers) -> Void) {
        if ticks { tick.impactOccurred() }
        let before = held
        change(&held)
        if held != before { tellHeld() }
    }

    /// Tells the page every modifier held; it needs this again whenever it is another document.
    func tellHeld() {
        for (modifier, button) in modifierKeys { button.holding = held.state(of: modifier) }
        send(["type": "modifiers", "held": held.presses.map { ["name": $0.modifier.rawValue, "press": $0.number, "locked": $0.isLocked] as [String: Any] }])
    }

    /// The page has given a key the modifiers of every press up to this one.
    func used(_ press: Int) { change(ticks: false) { $0.used(upTo: press) } }

    /// The page's theme need not be the phone's.
    func setColor(_ color: UIColor, isDark: Bool) {
        backgroundColor = color
        overrideUserInterfaceStyle = isDark ? .dark : .light
    }
}

/// Which modifiers are held for the next key. The page learns of a press after it and tells of its use after that, so each
/// press has a number by which both name it.
struct HeldModifiers: Equatable {
    struct Press: Equatable {
        let modifier: KeyRow.Modifier, number: Int
        /// Whether it stays after a key has taken it.
        var isLocked: Bool
    }

    enum State { case free, once, locked }

    private struct Finger: Equatable {
        let before: State
        var isUsed = false
    }

    static let doubleTap = Duration.milliseconds(350)

    private(set) var presses: [Press] = []
    private var fingers: [KeyRow.Modifier: Finger] = [:]
    private var lastTap: [KeyRow.Modifier: ContinuousClock.Instant] = [:]
    private var last = 0

    func state(of modifier: KeyRow.Modifier) -> State {
        guard let press = presses.first(where: { $0.modifier == modifier }) else { return .free }
        // Whether a press locks is known once the finger is up.
        return press.isLocked && fingers[modifier] == nil ? .locked : .once
    }

    private mutating func set(_ modifier: KeyRow.Modifier, _ state: State) {
        presses.removeAll { $0.modifier == modifier }
        guard state != .free else { return }
        last += 1
        presses.append(Press(modifier: modifier, number: last, isLocked: state == .locked))
    }

    /// A finger holds a modifier for every key typed until it is up, as on any keyboard.
    mutating func fingerDown(_ modifier: KeyRow.Modifier) {
        fingers[modifier] = Finger(before: state(of: modifier))
        set(modifier, .locked)
    }

    /// A press that no key came during was a tap.
    mutating func fingerUp(_ modifier: KeyRow.Modifier, at time: ContinuousClock.Instant) {
        guard let finger = fingers.removeValue(forKey: modifier) else { return }
        if finger.isUsed { return set(modifier, .free) }
        switch finger.before {
        case .free:
            lastTap[modifier] = time
            // Under the same number, as the page may be giving the press to a key just now.
            if let i = presses.firstIndex(where: { $0.modifier == modifier }) { presses[i].isLocked = false }
        case .once: if lastTap[modifier].map({ time - $0 > Self.doubleTap }) ?? true { set(modifier, .free) }
        case .locked: set(modifier, .free)
        }
    }

    /// The press has become a scroll of the row.
    mutating func fingerCancelled(_ modifier: KeyRow.Modifier) {
        if let finger = fingers.removeValue(forKey: modifier) { set(modifier, finger.isUsed ? .free : finger.before) }
    }

    mutating func toggleLock(_ modifier: KeyRow.Modifier) { set(modifier, state(of: modifier) == .locked ? .free : .locked) }

    mutating func used(upTo number: Int) {
        for press in presses where press.number <= number { fingers[press.modifier]?.isUsed = true }
        presses.removeAll { !$0.isLocked && $0.number <= number }
    }
}

/// A sideways scroll that may begin on a key, which then is not pressed.
private final class KeyScroll: UIScrollView {
    init() {
        super.init(frame: .zero)
        showsHorizontalScrollIndicator = false
        delaysContentTouches = false
        scrollsToTop = false
    }

    required init?(coder: NSCoder) { fatalError("not made from a storyboard") }

    override func touchesShouldCancel(in view: UIView) -> Bool { true }
}

private final class RowButton: UIButton {
    var holding = HeldModifiers.State.free { didSet { if holding != oldValue { setNeedsUpdateConfiguration() } } }
    var onLock: (() -> Void)?
    private let lockMark = UIView()

    init(face: KeyRow.Key.Face, name: String) {
        super.init(frame: .zero)
        var look = UIButton.Configuration.plain()
        look.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 7, bottom: 0, trailing: 7)
        look.background.cornerRadius = 7
        look.background.backgroundInsets = NSDirectionalEdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2)
        switch face {
        case .text(let text): look.attributedTitle = AttributedString(text, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: text.count == 1 ? 19 : 15, weight: .medium)]))
        case .symbol(let symbol): look.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
        }
        look.titleLineBreakMode = .byClipping
        configuration = look
        accessibilityLabel = name
        lockMark.isUserInteractionEnabled = false
        lockMark.layer.cornerRadius = 1
        addSubview(lockMark)
        widthAnchor.constraint(greaterThanOrEqualToConstant: 38).isActive = true
        setContentCompressionResistancePriority(.required, for: .horizontal)
        configurationUpdateHandler = { ($0 as? RowButton)?.updateLook() }
    }

    required init?(coder: NSCoder) { fatalError("not made from a storyboard") }

    private func updateLook() {
        let isHeld = holding != .free
        configuration?.background.backgroundColor = isHeld ? .label : isHighlighted ? .systemFill : .quaternarySystemFill
        configuration?.baseForegroundColor = isHeld ? .systemBackground : .label
        lockMark.backgroundColor = .systemBackground
        lockMark.isHidden = holding != .locked
        accessibilityTraits = isHeld ? [.button, .selected] : .button
        accessibilityValue = switch holding {
        case .free: nil
        case .once: "Held for the next key"
        case .locked: "Locked"
        }
        guard onLock != nil else { return }
        accessibilityCustomActions = [UIAccessibilityCustomAction(name: holding == .locked ? "Unlock" : "Lock") { [weak self] _ in
            self?.onLock?()
            return true
        }]
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        lockMark.frame = CGRect(x: bounds.midX - 9, y: bounds.maxY - 10, width: 18, height: 2)
        bringSubviewToFront(lockMark)
    }
}
