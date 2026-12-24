import UIKit

enum Tool: CaseIterable {
    case gif, clips, split, settings, hide
    var symbol: String {
        switch self {
        case .gif: return "photo.on.rectangle.angled"
        case .clips: return "doc.on.clipboard"
        case .split: return "rectangle.split.2x1"
        case .settings: return "gearshape"
        case .hide: return "keyboard.chevron.compact.down"
        }
    }
    var label: String {
        switch self {
        case .gif: return "GIFs"
        case .clips: return "Saved text"
        case .split: return "Split keyboard"
        case .settings: return "Keyboard settings"
        case .hide: return "Hide keyboard"
        }
    }
}

/// Strip above the keys: GIF button, tools, three suggestions.
final class BarView: UIView {
    var onTool: (Tool) -> Void = { _ in }
    var onSuggestion: (Int) -> Void = { _ in }
    var theme = Theme.light { didSet { recolor() } }
    /// Open iPhone Duo: tools go over the left half and suggestions over the right, clear of the fold.
    var halves = false { didSet { setNeedsLayout() } }
    var large = false { didSet { setNeedsLayout() } }
    private let more = UIButton(type: .custom), gif = UIButton(type: .custom)
    private var tools: [(Tool, UIButton)] = []
    private var words: [UIButton] = [], lines: [UIView] = []
    private var expanded = false
    private var primary = -1

    override init(frame: CGRect) {
        super.init(frame: frame)
        more.setImage(UIImage(systemName: "square.grid.2x2"), for: .normal)
        more.accessibilityLabel = "Tools"
        more.addAction(UIAction { [weak self] _ in self?.expanded.toggle(); self?.setNeedsLayout() }, for: .touchUpInside)
        gif.setTitle("GIF", for: .normal)
        gif.titleLabel?.font = .systemFont(ofSize: 13, weight: .bold)
        gif.layer.cornerRadius = 7
        gif.addAction(UIAction { [weak self] _ in self?.onTool(.gif) }, for: .touchUpInside)
        addSubview(more); addSubview(gif)
        for t in Tool.allCases where t != .gif {
            let b = UIButton(type: .custom)
            b.setImage(UIImage(systemName: t.symbol), for: .normal)
            b.accessibilityLabel = t.label
            b.addAction(UIAction { [weak self] _ in self?.expanded = false; self?.setNeedsLayout(); self?.onTool(t) }, for: .touchUpInside)
            tools.append((t, b)); addSubview(b)
        }
        for i in 0..<3 {
            let b = UIButton(type: .custom)
            b.titleLabel?.lineBreakMode = .byTruncatingMiddle
            b.titleLabel?.adjustsFontSizeToFitWidth = true
            b.titleLabel?.minimumScaleFactor = 0.75
            b.layer.cornerRadius = 8
            // The bar takes these touches itself (see touchesBegan) so each word's whole third counts, gaps included.
            b.isUserInteractionEnabled = false
            b.addAction(UIAction { [weak self] _ in self?.onSuggestion(i) }, for: .primaryActionTriggered)
            words.append(b); addSubview(b)
        }
        for _ in 0..<2 { let v = UIView(); v.isUserInteractionEnabled = false; lines.append(v); addSubview(v) }
        recolor()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// `primary` is the one the space bar will use.
    func show(_ items: [String], primary: Int) {
        for (i, b) in words.enumerated() {
            let t = i < items.count ? items[i] : ""
            if b.title(for: .normal) != t { b.setTitle(t, for: .normal) }
            b.isEnabled = !t.isEmpty
        }
        if primary != self.primary {
            self.primary = primary
            for (i, b) in words.enumerated() { b.titleLabel?.font = .systemFont(ofSize: 17, weight: i == primary ? .semibold : .regular) }
        }
    }

    private func recolor() {
        ([more] + tools.map(\.1)).forEach { $0.tintColor = theme.text.withAlphaComponent(0.75) }
        words.forEach { $0.setTitleColor(theme.text, for: .normal); $0.titleLabel?.font = .systemFont(ofSize: 17) }
        lines.forEach { $0.backgroundColor = theme.text.withAlphaComponent(0.15) }
        gif.setTitleColor(theme.text, for: .normal)
        gif.backgroundColor = theme.special
        primary = -1
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height, w = bounds.width
        let shown = tools.filter { large || $0.0 != .split }
        tools.forEach { $0.1.isHidden = true }
        var x: CGFloat = 4
        more.isHidden = halves
        if !halves { more.frame = CGRect(x: x, y: 0, width: 40, height: h); x += 42 }
        gif.frame = CGRect(x: x + 2, y: h / 2 - 14, width: 42, height: 28); x += 50
        var showWords = true, wordsFrom = x
        if halves {
            for (_, b) in shown { b.isHidden = false; b.frame = CGRect(x: x, y: 0, width: 48, height: h); x += 52 }
            wordsFrom = w / 2 + 30
        } else if expanded {
            let each = min(64, (w - x - 4) / CGFloat(shown.count))
            for (_, b) in shown { b.isHidden = false; b.frame = CGRect(x: x, y: 0, width: each, height: h); x += each }
            showWords = false
        }
        let each = (w - wordsFrom - 4) / 3
        slots = showWords ? (wordsFrom, each) : nil
        for (i, b) in words.enumerated() { b.isHidden = !showWords; b.frame = CGRect(x: wordsFrom + CGFloat(i) * each + 3, y: 3, width: each - 6, height: h - 6) }
        for (i, l) in lines.enumerated() { l.isHidden = !showWords; l.frame = CGRect(x: wordsFrom + CGFloat(i + 1) * each, y: h * 0.28, width: 1, height: h * 0.44) }
    }

    // MARK: Picking a suggestion
    // A plain button misses taps that land in the gap between words, and loses ones iOS cancels at the top edge of
    // the keyboard. Here anywhere in a word's third counts, and a quick tap still counts if iOS cancels it.

    private var slots: (from: CGFloat, each: CGFloat)?
    private var press: (slot: Int, at: CGPoint, time: TimeInterval)?

    private func slot(at p: CGPoint) -> Int? {
        guard let s = slots, p.x >= s.from - 6 else { return nil }
        let i = min(2, max(0, Int((p.x - s.from) / s.each)))
        return words[i].isEnabled ? i : nil
    }
    private func light(_ i: Int?) {
        for (k, b) in words.enumerated() { b.backgroundColor = k == i ? theme.text.withAlphaComponent(0.12) : .clear }
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first, let i = slot(at: t.location(in: self)) else { return super.touchesBegan(touches, with: event) }
        press = (i, t.location(in: self), t.timestamp)
        light(i)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first, let p = press else { return super.touchesMoved(touches, with: event) }
        let now = slot(at: t.location(in: self))
        if now != p.slot { press?.slot = now ?? -1 }
        light(now)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let p = press else { return super.touchesEnded(touches, with: event) }
        press = nil; light(nil)
        if p.slot >= 0 { onSuggestion(p.slot) }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let p = press else { return super.touchesCancelled(touches, with: event) }
        press = nil; light(nil)
        guard let t = touches.first, p.slot >= 0 else { return }
        let at = t.location(in: self)
        if t.timestamp - p.time < 0.4, abs(at.x - p.at.x) < 14, abs(at.y - p.at.y) < 14 { onSuggestion(p.slot) }
    }
}

/// Bottom row shared by the emoji, GIF, saved text and settings panels.
final class PanelFooter: UIView {
    let back = UIButton(type: .custom), erase = UIButton(type: .custom)
    var middle: UIView? { didSet { oldValue?.removeFromSuperview(); if let m = middle { addSubview(m) } } }
    var onBack: () -> Void = {}, onErase: () -> Void = {}
    override init(frame: CGRect) {
        super.init(frame: frame)
        back.setTitle("ABC", for: .normal)
        back.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        back.accessibilityLabel = "Back to letters"
        back.addAction(UIAction { [weak self] _ in self?.onBack() }, for: .touchUpInside)
        erase.setImage(UIImage(systemName: "delete.left"), for: .normal)
        erase.accessibilityLabel = "Delete"
        erase.addAction(UIAction { [weak self] _ in self?.onErase() }, for: .touchDown)
        addSubview(back); addSubview(erase)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    func apply(_ t: Theme) { back.setTitleColor(t.text, for: .normal); erase.tintColor = t.text }
    override func layoutSubviews() {
        super.layoutSubviews()
        back.frame = CGRect(x: 4, y: 0, width: 56, height: bounds.height)
        erase.frame = CGRect(x: bounds.width - 60, y: 0, width: 56, height: bounds.height)
        middle?.frame = CGRect(x: 62, y: 2, width: bounds.width - 124, height: bounds.height - 4)
    }
}

/// Looks like a text box; opens search using this keyboard's own keys.
final class SearchPill: UIButton {
    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 10
        contentHorizontalAlignment = .leading
        titleLabel?.font = .systemFont(ofSize: 16)
        titleLabel?.lineBreakMode = .byTruncatingHead
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    func set(_ query: String, placeholder: String, theme t: Theme, editing: Bool = false) {
        backgroundColor = t.key
        setTitle("   " + (query.isEmpty ? placeholder : query) + (editing ? "|" : ""), for: .normal)
        setTitleColor(t.text.withAlphaComponent(query.isEmpty ? 0.55 : 1), for: .normal)
    }
}
