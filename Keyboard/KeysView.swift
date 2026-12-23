import UIKit

enum ShiftState { case off, on, locked }

protocol KeysViewDelegate: AnyObject {
    func keysDown(_ kind: KeyKind)
    func keysTyped(_ kind: KeyKind, at point: Pt)
    func keysTypedAlternate(_ text: String)
    func keysDelete(repeatCount: Int)
    func keysSwiped(_ path: [Pt])
    func keysMoveCursor(by characters: Int)
}

/// The whole board is one view with one bitmap. Pressing a key moves a small layer on top and never
/// redraws the board, which is what keeps it quick.
final class KeysView: UIView {
    weak var delegate: KeysViewDelegate?
    var allowsGlide = true
    var showsPopups = true
    var theme = Theme.light { didSet { apply() } }
    var shift = ShiftState.off { didSet { if shift != oldValue { setNeedsDisplay(); buildAccessibility() } } }
    var enterTitle = "return" { didSet { if enterTitle != oldValue { setNeedsDisplay() } } }
    var numberRow = false
    var board: KeyLayout? { didSet { if board != oldValue { cancelAll(); setNeedsDisplay(); buildAccessibility() } } }

    private final class Track {
        enum Mode { case pressed, gliding, cursor, alternates, deleting, finished }
        let touch: UITouch
        var key: Int
        var mode = Mode.pressed
        let start: CGPoint
        var path: [CGPoint]
        var travelled: CGFloat = 0
        var timer: Timer?
        var cursorX: CGFloat = 0
        init(_ t: UITouch, key: Int, at p: CGPoint) { touch = t; self.key = key; start = p; path = [p] }
    }
    private var tracks: [Track] = []
    private let highlight = CALayer(), trail = CAShapeLayer()
    private let popup = PopupView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        highlight.cornerRadius = 7
        highlight.isHidden = true
        trail.fillColor = nil
        trail.lineWidth = 6
        trail.lineCap = .round
        trail.lineJoin = .round
        layer.addSublayer(highlight)
        layer.addSublayer(trail)
        popup.isHidden = true
        addSubview(popup)
        apply()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private func apply() {
        highlight.backgroundColor = theme.text.withAlphaComponent(0.18).cgColor
        trail.strokeColor = theme.accent.withAlphaComponent(0.75).cgColor
        popup.theme = theme
        setNeedsDisplay()
    }

    // MARK: Drawing

    private func title(_ key: Key) -> String? {
        switch key.kind {
        case .char(let c): return shift == .off || c.count > 1 ? c : c.uppercased()
        case .layer(let l): return l == .letters ? "ABC" : l == .numbers ? "123" : "#+="
        case .space: return board?.isSplit == true ? nil : "space"
        case .enter: return enterTitle == "return" ? nil : enterTitle
        default: return nil
        }
    }
    private func symbol(_ key: Key) -> String? {
        switch key.kind {
        case .shift: return shift == .locked ? "capslock.fill" : shift == .on ? "shift.fill" : "shift"
        case .delete: return "delete.left"
        case .emoji: return "face.smiling"
        case .globe: return "globe"
        case .enter: return enterTitle == "return" ? "return" : nil
        default: return nil
        }
    }

    override func draw(_ rect: CGRect) {
        guard let b = board, let ctx = UIGraphicsGetCurrentContext() else { return }
        let shadow = UIColor.black.withAlphaComponent(theme.dark ? 0.35 : 0.25)
        for key in b.keys where key.frame.insetBy(dx: -2, dy: -2).intersects(rect) {
            let letter: Bool, accent = key.kind == .enter && enterTitle != "return"
            switch key.kind {
            case .char, .space: letter = true
            default: letter = false
            }
            let radius: CGFloat = 7
            if theme.background != nil || !theme.dark {
                ctx.setFillColor(shadow.cgColor)
                ctx.addPath(UIBezierPath(roundedRect: key.frame.offsetBy(dx: 0, dy: 1), cornerRadius: radius).cgPath)
                ctx.fillPath()
            }
            let shiftLit = key.kind == .shift && shift != .off
            ctx.setFillColor((accent ? theme.accent : letter || shiftLit ? theme.key : theme.special).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: key.frame, cornerRadius: radius).cgPath)
            ctx.fillPath()
            let ink: UIColor = accent ? .white : theme.text
            if let name = symbol(key) {
                let config = UIImage.SymbolConfiguration(pointSize: min(19, key.frame.height * 0.46), weight: .regular)
                if let img = UIImage(systemName: name, withConfiguration: config)?.withTintColor(ink, renderingMode: .alwaysOriginal) {
                    img.draw(at: CGPoint(x: key.frame.midX - img.size.width / 2, y: key.frame.midY - img.size.height / 2))
                }
            } else if let t = title(key) {
                var size: CGFloat = 16
                if case .char = key.kind { size = min(25, key.frame.height * 0.56) }
                draw(t, size: size, color: key.kind == .space ? ink.withAlphaComponent(0.6) : ink, in: key.frame)
                if case .char(let c) = key.kind, !numberRow, b.pose.form != .phoneSideways, key.row == 0, let digit = TypingRules.topRowDigits[c] {
                    let corner = CGRect(x: key.frame.maxX - 13, y: key.frame.minY + 1, width: 12, height: 13)
                    draw(digit, size: 10, color: ink.withAlphaComponent(0.55), in: corner)
                }
            }
        }
    }

    private func draw(_ text: String, size: CGFloat, color: UIColor, in r: CGRect) {
        let s = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: size), .foregroundColor: color])
        let m = s.size(), scale = min(1, (r.width - 2) / max(1, m.width))
        if scale < 1 { draw(text, size: size * scale * 0.98, color: color, in: r); return }
        s.draw(at: CGPoint(x: r.midX - m.width / 2, y: r.midY - m.height / 2))
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            guard let b = board else { return }
            let p = t.location(in: self)
            guard let i = b.key(at: p) else { continue }
            // Second thumb is down before the first is up: count the first key now, so fast typing never drops letters.
            for old in tracks where old.mode == .pressed { finish(old, at: old.path.last ?? old.start) }
            let track = Track(t, key: i, at: p), key = b.keys[i]
            tracks.append(track)
            delegate?.keysDown(key.kind)
            show(track)
            switch key.kind {
            case .delete:
                track.mode = .deleting
                delegate?.keysDelete(repeatCount: 0)
                startDeleting(track)
            case .shift, .layer, .emoji:
                track.mode = .finished
                delegate?.keysTyped(key.kind, at: b.unit(p))
            case .char(let c):
                let options = TypingRules.holdOptions(c, numberRow: numberRow)
                if !options.isEmpty {
                    track.timer = later(0.36) { [weak self, weak track] in
                        guard let self, let track, track.mode == .pressed else { return }
                        track.mode = .alternates
                        self.popup.showOptions(options.map { self.shift == .off || $0.count > 1 ? $0 : $0.uppercased() }, over: key.frame, in: self.bounds)
                    }
                }
            case .space:
                track.timer = later(0.4) { [weak self, weak track] in
                    guard let self, let track, track.mode == .pressed else { return }
                    self.beginCursor(track, at: track.path.last ?? track.start)
                }
            default: break
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let b = board else { return }
        for t in touches {
            guard let track = tracks.first(where: { $0.touch === t }) else { continue }
            let p = t.location(in: self)
            switch track.mode {
            case .pressed:
                add(t, event, to: track)
                let kind = b.keys[track.key].kind
                if kind == .space {
                    if abs(p.x - track.start.x) > 14 { beginCursor(track, at: p) }
                    continue
                }
                guard case .char(let c) = kind else { continue }
                let now = b.key(at: p)
                let isLetter = c.count == 1 && c.first!.isLetter
                if allowsGlide, isLetter, tracks.count == 1 || tracks.allSatisfy({ $0 === track || $0.mode == .finished }) {
                    if now != track.key, hypot(p.x - track.start.x, p.y - track.start.y) > b.keys[track.key].frame.width * 0.9 {
                        track.mode = .gliding
                        track.timer?.invalidate()
                        popup.isHidden = true
                        highlight.isHidden = true
                        drawTrail(track)
                    }
                } else if let now, now != track.key, case .char = b.keys[now].kind {
                    // Without swiping, sliding onto a neighbour picks that key instead.
                    track.key = now
                    track.timer?.invalidate()
                    show(track)
                }
            case .gliding:
                add(t, event, to: track)
                drawTrail(track)
            case .cursor:
                let steps = Int((p.x - track.cursorX) / 9)
                if steps != 0 { track.cursorX += CGFloat(steps) * 9; delegate?.keysMoveCursor(by: steps) }
            case .alternates:
                popup.select(at: convert(p, to: popup))
            case .deleting, .finished: break
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { if let track = tracks.first(where: { $0.touch === t }) { finish(track, at: t.location(in: self)); drop(track) } }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { if let track = tracks.first(where: { $0.touch === t }) { drop(track) } }
    }

    private func add(_ t: UITouch, _ event: UIEvent?, to track: Track) {
        for c in event?.coalescedTouches(for: t) ?? [t] { track.path.append(c.location(in: self)) }
    }

    private func finish(_ track: Track, at p: CGPoint) {
        track.timer?.invalidate()
        defer { track.mode = .finished }
        guard let b = board, track.key < b.keys.count else { return }
        switch track.mode {
        case .pressed: delegate?.keysTyped(b.keys[track.key].kind, at: b.unit(track.start))
        case .gliding: delegate?.keysSwiped(track.path.map(b.unit))
        case .alternates: if let s = popup.selected { delegate?.keysTypedAlternate(s) }
        case .cursor, .deleting, .finished: break
        }
    }

    private func drop(_ track: Track) {
        track.timer?.invalidate()
        tracks.removeAll { $0 === track }
        if tracks.allSatisfy({ $0.mode == .finished }) {
            popup.isHidden = true
            trail.path = nil
            quietly { highlight.isHidden = true }
        }
    }
    private func cancelAll() { tracks.forEach { $0.timer?.invalidate() }; tracks = []; popup.isHidden = true; highlight.isHidden = true; trail.path = nil }

    private func later(_ s: TimeInterval, repeats: Bool = false, _ body: @escaping () -> Void) -> Timer {
        let t = Timer(timeInterval: s, repeats: repeats) { _ in body() }
        RunLoop.main.add(t, forMode: .common)
        return t
    }
    private func startDeleting(_ track: Track) {
        var n = 0
        track.timer = later(0.42) { [weak self, weak track] in
            guard let self, let track, track.mode == .deleting else { return }
            track.timer = self.later(0.085, repeats: true) { [weak self] in n += 1; self?.delegate?.keysDelete(repeatCount: n) }
        }
    }
    private func beginCursor(_ track: Track, at p: CGPoint) {
        track.timer?.invalidate()
        track.mode = .cursor
        track.cursorX = p.x
    }

    private func quietly(_ body: () -> Void) {
        CATransaction.begin(); CATransaction.setDisableActions(true); body(); CATransaction.commit()
    }
    private func show(_ track: Track) {
        guard let b = board else { return }
        let key = b.keys[track.key]
        quietly { highlight.frame = key.frame; highlight.isHidden = false }
        if showsPopups, case .char(let c) = key.kind, !b.pose.isLarge {
            popup.showKey(shift == .off ? c : c.uppercased(), over: key.frame, in: bounds)
        } else { popup.isHidden = true }
    }
    private func drawTrail(_ track: Track) {
        let path = UIBezierPath(), pts = track.path.suffix(48)
        guard let f = pts.first else { return }
        path.move(to: f)
        pts.dropFirst().forEach { path.addLine(to: $0) }
        quietly { trail.path = path.cgPath }
    }

    // MARK: VoiceOver

    private final class KeyElement: UIAccessibilityElement {
        var action: () -> Void = {}
        override func accessibilityActivate() -> Bool { action(); return true }
    }
    private func buildAccessibility() {
        guard UIAccessibility.isVoiceOverRunning, let b = board else { accessibilityElements = nil; return }
        accessibilityElements = b.keys.map { key in
            let e = KeyElement(accessibilityContainer: self)
            e.accessibilityFrameInContainerSpace = key.frame
            e.accessibilityTraits = .keyboardKey
            switch key.kind {
            case .char(let c): e.accessibilityLabel = shift == .off ? c : c.uppercased()
            case .shift: e.accessibilityLabel = "Shift"
            case .delete: e.accessibilityLabel = "Delete"
            case .layer(let l): e.accessibilityLabel = l == .letters ? "Letters" : l == .numbers ? "Numbers" : "Symbols"
            case .space: e.accessibilityLabel = "Space"
            case .enter: e.accessibilityLabel = enterTitle
            case .emoji: e.accessibilityLabel = "Emoji"
            case .globe: e.accessibilityLabel = "Next keyboard"
            }
            e.action = { [weak self] in
                if key.kind == .delete { self?.delegate?.keysDelete(repeatCount: 0) }
                else { self?.delegate?.keysTyped(key.kind, at: b.unit(CGPoint(x: key.frame.midX, y: key.frame.midY))) }
            }
            return e
        }
    }
}

/// The bubble over a pressed key, and the row of options when a key is held.
final class PopupView: UIView {
    var theme = Theme.light { didSet { backgroundColor = theme.popup } }
    private(set) var selected: String?
    private var options: [String] = [], labels: [UILabel] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 9
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 2)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private func fill(_ items: [String], cell: CGSize) {
        options = items
        while labels.count < items.count {
            let l = UILabel(); l.textAlignment = .center; l.layer.cornerRadius = 7; l.layer.masksToBounds = true
            labels.append(l); addSubview(l)
        }
        for (i, l) in labels.enumerated() {
            l.isHidden = i >= items.count
            guard i < items.count else { continue }
            l.text = items[i]
            l.font = .systemFont(ofSize: items[i].count > 1 ? 16 : 27)
            l.frame = CGRect(x: 4 + CGFloat(i) * cell.width, y: 4, width: cell.width, height: cell.height)
        }
    }
    private func place(width: CGFloat, height: CGFloat, over key: CGRect, in b: CGRect) {
        let x = min(max(2, key.midX - width / 2), max(2, b.width - width - 2))
        frame = CGRect(x: x, y: key.minY - height - 4, width: width, height: height)
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 9).cgPath
        isHidden = false
    }
    func showKey(_ s: String, over key: CGRect, in b: CGRect) {
        let w = max(44, key.width + 12)
        fill([s], cell: CGSize(width: w - 8, height: 38))
        labels[0].backgroundColor = .clear
        labels[0].textColor = theme.text
        selected = nil
        place(width: w, height: 46, over: key, in: b)
    }
    /// The first option always opens right over the finger; near the right edge the row runs the other way.
    func showOptions(_ items: [String], over key: CGRect, in b: CGRect) {
        let w: CGFloat = 38, total = CGFloat(items.count) * w + 8
        let backwards = key.midX - w / 2 - 4 + total > b.width - 2
        fill(backwards ? items.reversed() : items, cell: CGSize(width: w, height: 38))
        place(width: total, height: 46, over: key, in: b)
        let x = backwards ? key.midX + w / 2 + 4 - total : key.midX - w / 2 - 4
        frame.origin.x = min(max(2, x), max(2, b.width - total - 2))
        pick(backwards ? items.count - 1 : 0)
    }
    func select(at p: CGPoint) {
        pick(min(options.count - 1, max(0, Int((p.x - 4) / 38))))
    }
    private func pick(_ i: Int) {
        guard options.indices.contains(i) else { return }
        selected = options[i]
        for (j, l) in labels.enumerated() where j < options.count {
            l.backgroundColor = i == j ? theme.accent : .clear
            l.textColor = i == j ? .white : theme.text
        }
    }
}
