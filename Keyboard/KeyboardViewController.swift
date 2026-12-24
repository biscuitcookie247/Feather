import UIKit
import UniformTypeIdentifiers

extension UIInputView: @retroactive UIInputViewAudioFeedback {
    public var enableInputClicksWhenVisible: Bool { true }
}

/// Passes touches to the system so a tap switches keyboard and a hold opens the list.
final class GlobeButton: UIView {
    weak var controller: UIInputViewController?
    /// On an open iPhone Duo a direct switch into Apple's split keyboard can crash the app being typed in
    /// (seen on iOS 27.2). There the lift is held back, so the system opens the keyboard list instead.
    var opensList = false
    private var began: TimeInterval = 0
    private func pass(_ e: UIEvent?) { if let e { controller?.handleInputModeList(from: self, with: e) } }
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) { began = t.first?.timestamp ?? 0; pass(e) }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent?) { pass(e) }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) {
        if opensList, (t.first?.timestamp ?? 0) - began < 0.25 { return }
        pass(e)
    }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { pass(e) }
}

final class KeyboardViewController: UIInputViewController, KeysViewDelegate {
    private enum Mode: Equatable { case typing, emoji, gifs, clips, settings, searchGifs, searchEmoji }

    // Views
    private let bar = BarView(), keys = KeysView(), globe = GlobeButton(), toast = UILabel()
    private let searchPill = SearchPill(), searchClose = UIButton(type: .custom)
    // Built the first time each is opened, so the keyboard itself appears quickly.
    private var gifPanel: GifPanel?, emojiPanel: EmojiPanel?, listPanel: ListPanel?
    private var gifs: GifPanel { if gifPanel == nil { gifPanel = makeGifs() }; return gifPanel! }
    private var emoji: EmojiPanel { if emojiPanel == nil { emojiPanel = makeEmoji() }; return emojiPanel! }
    private var list: ListPanel { if listPanel == nil { listPanel = makeList() }; return listPanel! }
    private var heightLimit: NSLayoutConstraint?

    // State
    private let settings = Settings.shared
    private var mode = Mode.typing
    private var layer = Layer.letters
    private var shift = ShiftState.off { didSet { keys.shift = shift } }
    private var shiftIsManual = false, lastShiftTap: TimeInterval = 0
    private var theme = Theme.light
    private var query = ""

    // Text. `before` mirrors the text left of the cursor so nothing waits on the other app while typing.
    private var before = "", resync: DispatchWorkItem?
    private var touches: [Pt] = []
    private var autoSpace = false, lastSpace: TimeInterval = 0
    private var undo: (typed: String, fixed: String)?
    private var swiped: String?
    private var suggestions = Suggestions(), suggestionsFor = ""
    private var shortcuts: [String: String] = [:]

    private let brain = Brain()
    private var token = 0, learnedChanged = false

    private let tap = UIImpactFeedbackGenerator(style: .light)

    // MARK: Life cycle

    override func viewDidLoad() {
        super.viewDidLoad()
        for v in [bar, searchPill, searchClose, keys, globe, toast] as [UIView] { view.addSubview(v) }
        keys.delegate = self
        globe.controller = self
        bar.onTool = { [weak self] t in self?.use(t) }
        bar.onSuggestion = { [weak self] i in self?.pickSuggestion(i) }
        searchClose.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        searchClose.accessibilityLabel = "Close search"
        searchClose.addAction(UIAction { [weak self] _ in guard let self else { return }; self.go(self.mode == .searchGifs ? .gifs : .emoji) }, for: .touchUpInside)
        toast.textAlignment = .center
        toast.font = .systemFont(ofSize: 15, weight: .semibold)
        toast.numberOfLines = 2
        toast.layer.cornerRadius = 12
        toast.layer.masksToBounds = true
        toast.alpha = 0
        let h = view.heightAnchor.constraint(equalToConstant: 260)
        h.priority = UILayoutPriority(999)
        h.isActive = true
        heightLimit = h

        brain.load(settings.learned) { [weak self] in self?.refreshSuggestions() }
        requestSupplementaryLexicon { [weak self] lexicon in
            var s: [String: String] = [:]
            for e in lexicon.entries where e.userInput.lowercased() != e.documentText.lowercased() { s[e.userInput.lowercased()] = e.documentText }
            DispatchQueue.main.async { self?.shortcuts = s }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        layer = [.numberPad, .decimalPad, .phonePad, .numbersAndPunctuation, .asciiCapableNumberPad].contains(textDocumentProxy.keyboardType ?? .default) ? .numbers : .letters
        go(.typing)
        syncText()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        undelayTouches()
        view.setNeedsLayout()
        if hasFullAccess && settings.haptics { tap.prepare() }
    }

    /// iOS's own gesture recognizers hold touches back near the screen edges (Q, A, P) and can swallow quick taps and
    /// scrolls. This is a big part of why add-on keyboards feel laggy. They sit on the window and, in newer iOS, on the
    /// views that host the keyboard, so every one of them is told not to wait. They are checked again on each layout,
    /// because iOS can move the keyboard into a new host when it is folded, turned or switched.
    private func undelayTouches() {
        var v: UIView? = view
        while let cur = v {
            cur.gestureRecognizers?.forEach { if !(cur is UIScrollView) { $0.delaysTouchesBegan = false; $0.delaysTouchesEnded = false } }
            v = cur.superview
        }
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false; $0.delaysTouchesEnded = false }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        undelayTouches()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        gifPanel?.close()
        if learnedChanged, let l = brain.learned { settings.learned = l; learnedChanged = false }
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        GifLoader.shared.trim()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        applyTheme()
        view.setNeedsLayout()
    }

    /// Folding, unfolding and turning. The screen can report its new size a beat after the keyboard does.
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        _ = coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.view.setNeedsLayout()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.view.setNeedsLayout() }
        }
    }

    // MARK: Layout

    /// The full screen, not the keyboard's window. On iPhone Duo this changes when it is opened or closed.
    private var pose: Pose {
        let s = view.window?.windowScene?.screen.bounds.size ?? UIScreen.main.bounds.size
        // Mid-fold the width can arrive before the screen does; a keyboard can't be wider than its screen.
        return Pose(screen: view.bounds.width > s.width + 1 ? CGSize(width: s.height, height: s.width) : s)
    }

    private func options() -> LayoutOptions {
        var o = LayoutOptions()
        o.layer = layer
        o.split = settings.split
        o.numberRow = settings.numberRow
        o.showsGlobe = needsInputModeSwitchKey
        o.heightScale = settings.heightScale
        switch textDocumentProxy.keyboardType ?? .default {
        case .emailAddress: o.sideKey = "@"
        case .URL, .webSearch: o.sideKey = "/"
        default: break
        }
        if mode == .searchGifs || mode == .searchEmoji { o.sideKey = "," }
        return o
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        place()
    }

    private func place() {
        let w = view.bounds.width
        guard w > 100 else { return }
        let p = pose
        var o = options()
        let searching = mode == .searchGifs || mode == .searchEmoji
        let showsKeys = mode == .typing || searching
        var strip: CGFloat = !searching ? 0 : mode == .searchEmoji ? 46 : p.form == .phoneSideways ? 60 : 104
        var total = p.barHeight + strip + KeyLayout.height(pose: p, options: o)
        if [.gifs, .emoji, .clips, .settings].contains(mode) { total = max(total, p.form == .phoneSideways ? 200 : 300) }
        if heightLimit?.constant != total { heightLimit?.constant = total }

        // iOS doesn't always give the keyboard the height it asks for, and can grow it a beat later (which lays out again).
        // Fit what we really have so nothing is cut off at the bottom: the search strip gives way first, then the keys get shorter.
        let have = view.bounds.height
        if have > 100, have < total - 0.5 {
            total = have
            if showsKeys {
                var over = p.barHeight + strip + KeyLayout.height(pose: p, options: o) - have
                if searching { let give = min(over, strip * 0.3); strip -= give; over -= give }
                if over > 0 {
                    let full = KeyLayout.height(pose: p, options: o) - 4
                    o.heightScale *= max(0.6, (full - over) / full)
                }
            }
        }
        let boardHeight = KeyLayout.height(pose: p, options: o)

        bar.isHidden = mode != .typing
        keys.isHidden = !showsKeys
        searchPill.isHidden = !searching; searchClose.isHidden = !searching
        bar.frame = CGRect(x: 0, y: 0, width: w, height: p.barHeight)
        searchPill.frame = CGRect(x: 8, y: 5, width: w - 56, height: p.barHeight - 10)
        searchClose.frame = CGRect(x: w - 46, y: 0, width: 44, height: p.barHeight)
        keys.frame = CGRect(x: 0, y: total - boardHeight, width: w, height: boardHeight)
        let board = KeyLayout(width: w, pose: p, options: o)
        keys.board = board
        bar.halves = board.isSplit
        bar.large = p.isLarge
        let g = board.keys.first { $0.kind == .globe }
        globe.isHidden = g == nil || !showsKeys
        globe.opensList = p.form == .openSideways
        if let g { globe.frame = g.frame.insetBy(dx: -3, dy: -5).offsetBy(dx: 0, dy: keys.frame.minY) }
        let panels: [(UIView?, Bool)] = [(gifPanel, mode == .gifs || mode == .searchGifs), (emojiPanel, mode == .emoji || mode == .searchEmoji),
                                        (listPanel, mode == .clips || mode == .settings)]
        for case let (v?, visible) in panels {
            v.isHidden = !visible
            if visible { v.frame = searching ? CGRect(x: 0, y: p.barHeight, width: w, height: strip) : CGRect(x: 0, y: 0, width: w, height: total) }
        }
        let tw = min(w - 40, 340)
        toast.frame = CGRect(x: (w - tw) / 2, y: total / 2 - 26, width: tw, height: 52)
    }

    private func applyTheme() {
        let dark = textDocumentProxy.keyboardAppearance == .dark || traitCollection.userInterfaceStyle == .dark
        theme = Theme.current(systemDark: dark)
        view.backgroundColor = theme.background ?? .clear
        bar.theme = theme; keys.theme = theme
        searchClose.tintColor = theme.text.withAlphaComponent(0.6)
        toast.backgroundColor = theme.accent; toast.textColor = .white
        gifPanel?.theme = theme
        emojiPanel?.theme = theme
        listPanel?.theme = theme
        refreshSearch()
    }

    private func go(_ m: Mode) {
        let old = mode
        mode = m
        keys.allowsGlide = settings.glide && m == .typing
        keys.showsPopups = settings.popups
        keys.numberRow = settings.numberRow
        switch m {
        case .typing:
            if old != .typing { gifPanel?.close() }
            query = ""
            refreshShift()
            refreshSuggestions()
        case .gifs:
            gifs.strip = false
            gifs.hasFullAccess = hasFullAccess
            if old != .searchGifs { gifs.reload() }
        case .emoji:
            emoji.strip = false; emoji.open(); query = ""
        case .searchGifs:
            layer = .letters; query = gifs.query; gifs.strip = true
        case .searchEmoji:
            layer = .letters; query = ""; emoji.strip = true; emoji.search("")
        case .clips: list.rows = { [weak self] in self?.clipRows() ?? [] }; list.open()
        case .settings: list.rows = { [weak self] in self?.settingRows() ?? [] }; list.open()
        }
        if m == .searchGifs || m == .searchEmoji { shift = .off; shiftIsManual = true }
        refreshEnter()
        applyTheme()
        place()
    }

    private func use(_ t: Tool) {
        feedback()
        switch t {
        case .gif: go(.gifs)
        case .clips: go(.clips)
        case .settings: go(.settings)
        case .hide: dismissKeyboard()
        case .split:
            settings.split = pose.isSplit(settings.split) ? .off : .on
            place()
        }
    }

    private func adopt<V: UIView>(_ v: V, _ footer: PanelFooter) -> V {
        footer.onBack = { [weak self] in self?.layer = .letters; self?.go(.typing) }
        footer.onErase = { [weak self] in self?.feedback(); self?.erase(1) }
        view.insertSubview(v, belowSubview: keys)
        return v
    }
    private func makeGifs() -> GifPanel {
        let p = GifPanel()
        p.onSearch = { [weak self] in self?.go(.searchGifs) }
        p.onPick = { [weak self] g in self?.send(g) }
        p.onSetup = { [weak self] in self?.go(.settings) }
        return adopt(p, p.footer)
    }
    private func makeEmoji() -> EmojiPanel {
        let p = EmojiPanel()
        p.onSearch = { [weak self] in self?.go(.searchEmoji) }
        p.onPick = { [weak self] e in self?.feedback(); self?.insert(e); self?.touches = [] }
        return adopt(p, p.footer)
    }
    private func makeList() -> ListPanel { let p = ListPanel(); return adopt(p, p.footer) }

    // MARK: GIFs

    /// iOS doesn't let any keyboard drop a picture straight into a text box, so it goes through the clipboard.
    private func send(_ g: Gif) {
        feedback()
        settings.recentGifs = [g] + settings.recentGifs.filter { $0.id != g.id }
        if settings.gifLinks {
            insert(g.full.absoluteString + " ")
            go(.typing)
            return
        }
        say("Getting GIF…", for: 15)
        GifLoader.shared.load(g.full) { [weak self] data in
            guard let self else { return }
            guard let data else { self.say("Couldn't download that GIF. Try another."); return }
            UIPasteboard.general.setData(data, forPasteboardType: UTType.gif.identifier)
            self.say("GIF copied. Tap the text box, then Paste.", for: 3)
            self.go(.typing)
        }
    }

    private var toastToken = 0
    private func say(_ s: String, for seconds: TimeInterval = 2) {
        toastToken += 1
        let mine = toastToken
        toast.text = s
        view.bringSubviewToFront(toast)
        UIView.animate(withDuration: 0.12) { self.toast.alpha = 1 }
        UIAccessibility.post(notification: .announcement, argument: s)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.toastToken == mine else { return }
            UIView.animate(withDuration: 0.25) { self.toast.alpha = 0 }
        }
    }

    // MARK: Saved text and settings

    private func clipRows() -> [ListPanel.Row] {
        var rows = [ListPanel.Row(title: "Save what I copied", value: "＋", tap: { [weak self] in
            guard let self else { return }
            guard self.hasFullAccess else { self.say("Turn on Allow Full Access for Feather first."); return }
            guard let s = UIPasteboard.general.string, !s.isEmpty else { self.say("There's no text copied right now."); return }
            self.settings.clips = [s] + self.settings.clips.filter { $0 != s }
            self.list.reload()
        })]
        for c in settings.clips {
            rows.append(.init(title: c.replacingOccurrences(of: "\n", with: " "), tap: { [weak self] in self?.insert(c); self?.go(.typing) },
                              delete: { [weak self] in self?.settings.clips.removeAll { $0 == c }; self?.list.reload() }))
        }
        return rows
    }

    private func settingRows() -> [ListPanel.Row] {
        func toggle(_ t: String, _ k: ReferenceWritableKeyPath<Settings, Bool>) -> ListPanel.Row {
            .init(title: t, isOn: settings[keyPath: k], tap: { [weak self] in guard let self else { return }; self.settings[keyPath: k].toggle(); self.list.reload() })
        }
        func cycle(_ t: String, _ names: [String], _ now: Int, _ set: @escaping (Int) -> Void) -> ListPanel.Row {
            .init(title: t, value: names[safe: now] ?? names[0], tap: { [weak self] in set((now + 1) % names.count); self?.applyTheme(); self?.list.reload(); self?.place() })
        }
        let s = settings
        var rows = [
            cycle("Theme", Theme.names, s.theme) { s.theme = $0 },
            toggle("Autocorrect", \.autocorrect),
            toggle("Swipe typing", \.glide),
            toggle("Number row", \.numberRow),
            cycle("Height", ["Short", "Normal", "Tall"], s.height) { s.height = $0 },
        ]
        if pose.isLarge { rows.append(cycle("Split keyboard", ["When held sideways", "Always when open", "Never"], s.split.rawValue) { s.split = SplitMode(rawValue: $0) ?? .auto }) }
        rows += [
            toggle("Vibrate on keypress", \.haptics),
            toggle("Click sounds", \.clicks),
            toggle("Show letter when pressed", \.popups),
            cycle("GIF service", GifProvider.allCases.map(\.rawValue), GifProvider.allCases.firstIndex(of: s.provider) ?? 0) { s.provider = GifProvider.allCases[$0] },
            .init(title: "\(s.provider.rawValue) key: paste it", value: s.gifKey.isEmpty ? "Not set" : "Set ✓", tap: { [weak self] in self?.pasteKey() }),
            toggle("Send GIFs as links", \.gifLinks),
            .init(title: "Forget learned words", tap: { [weak self] in
                guard let self else { return }
                self.brain.forget()
                self.settings.learned = Learned()
                self.say("Learned words cleared.")
            }),
        ]
        return rows
    }

    private func pasteKey() {
        guard hasFullAccess else { say("Turn on Allow Full Access for Feather first."); return }
        let s = (UIPasteboard.general.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = s.count >= 16 && s.count <= 200 && s.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" }
        guard ok else { say("Copy your \(settings.provider.rawValue) key first, then tap this."); return }
        settings.gifKey = s
        list.reload()
        say("Key saved.")
    }

    // MARK: Text in and out

    private func insert(_ s: String) {
        textDocumentProxy.insertText(s)
        before = String((before + s).suffix(400))
        holdSync()
    }
    private func erase(_ n: Int) {
        for _ in 0..<n { textDocumentProxy.deleteBackward() }
        before = String(before.dropLast(n))
        holdSync()
        if before.isEmpty { before = textDocumentProxy.documentContextBeforeInput ?? "" }
    }
    /// Re-read the real text once typing pauses for a moment; mid-burst the other app's answer is out of date.
    private func holdSync() {
        resync?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.syncText() }
        resync = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
    }
    private func syncText() {
        let now = textDocumentProxy.documentContextBeforeInput ?? ""
        if now != before, now.isEmpty || !(before.hasSuffix(now) || !before.isEmpty && now.hasSuffix(before)) {
            // Cursor moved or the app changed the text.
            touches = []; undo = nil; swiped = nil; autoSpace = false; shiftIsManual = false
        }
        before = now
        // Right after a swipe the bar is showing the other words it could have been; leave those up.
        if mode == .typing { refreshShift(); if swiped == nil { refreshSuggestions() } }
        refreshEnter()
    }
    override func textDidChange(_ textInput: UITextInput?) { super.textDidChange(textInput); holdSync() }
    override func selectionDidChange(_ textInput: UITextInput?) { super.selectionDidChange(textInput); holdSync() }

    private func setQuery(_ q: String) {
        query = q
        if mode == .searchGifs { gifs.search(q) } else { emoji.search(q) }
        refreshSearch()
    }
    private func refreshSearch() {
        guard mode == .searchGifs || mode == .searchEmoji else { return }
        searchPill.set(query, placeholder: mode == .searchGifs ? "Search \(settings.provider.rawValue)" : "Search emoji", theme: theme, editing: true)
    }
    private func refreshEnter() {
        if mode == .searchGifs || mode == .searchEmoji { keys.enterTitle = "search"; return }
        switch textDocumentProxy.returnKeyType ?? .default {
        case .go: keys.enterTitle = "go"
        case .search, .google, .yahoo: keys.enterTitle = "search"
        case .send: keys.enterTitle = "send"
        case .next: keys.enterTitle = "next"
        case .done: keys.enterTitle = "done"
        case .join: keys.enterTitle = "join"
        case .route: keys.enterTitle = "route"
        case .continue: keys.enterTitle = "continue"
        default: keys.enterTitle = "return"
        }
    }

    private var isPlainText: Bool {
        let t = textDocumentProxy.keyboardType ?? .default
        return textDocumentProxy.autocorrectionType != .no && t != .emailAddress && t != .URL
    }

    private func refreshShift() {
        guard mode == .typing, shift != .locked, !shiftIsManual else { return }
        let style: CapStyle
        switch textDocumentProxy.autocapitalizationType ?? .sentences {
        case .none: style = .none
        case .words: style = .words
        case .allCharacters: style = .all
        default: style = .sentences
        }
        shift = TypingRules.shouldCapitalize(before: before, style: style) ? .on : .off
    }

    private func refreshSuggestions() {
        token += 1
        let mine = token, (word, previous) = TypingRules.words(before: before), at = touches
        guard isPlainText else { bar.show([], primary: -1); suggestions = Suggestions(); suggestionsFor = word; return }
        brain.suggest(word, at, previous) { [weak self] s in
            guard let self, self.token == mine else { return }
            self.suggestions = s; self.suggestionsFor = word
            self.bar.show(s.words, primary: self.settings.autocorrect && s.correction != nil ? 0 : -1)
        }
    }

    /// Finishes the current word: text replacement, then autocorrect, then learning.
    private func finishWord() {
        undo = nil
        let (word, previous) = TypingRules.words(before: before)
        guard !word.isEmpty else { return }
        var final = word
        if let s = shortcuts[word.lowercased()] { final = s }
        else if isPlainText, settings.autocorrect {
            var s = suggestions
            if suggestionsFor != word { s = brain.suggestNow(word, touches, previous) }
            if let c = s.correction { final = c }
        }
        if final != word {
            erase(word.count); insert(final)
            undo = (word, final)
        }
        remember(final, after: previous)
        touches = []
    }
    private func remember(_ word: String, after previous: String?, force: Bool = false) {
        guard isPlainText else { return }
        learnedChanged = true
        brain.learn(word, after: previous, force: force)
    }

    private func pickSuggestion(_ i: Int) {
        guard let pick = suggestions.words[safe: i] else { return }
        feedback()
        let (word, previous) = TypingRules.words(before: before)
        if let s = swiped, before.hasSuffix(s + " ") {
            // Choosing a different word right after a swipe swaps it.
            erase(s.count + 1)
        } else if !word.isEmpty { erase(word.count) }
        let isTyped = pick == word
        insert(pick + " ")
        autoSpace = true; swiped = nil; undo = nil; touches = []
        remember(pick, after: previous, force: isTyped)
        shiftIsManual = false
        refreshShift(); refreshSuggestions()
    }

    // MARK: Keys

    private func feedback() {
        if settings.clicks { UIDevice.current.playInputClick() }
        if settings.haptics, hasFullAccess { tap.impactOccurred(intensity: 0.7); tap.prepare() }
    }
    func keysDown(_ kind: KeyKind) { feedback() }

    func keysTyped(_ kind: KeyKind, at point: Pt) {
        let searching = mode == .searchGifs || mode == .searchEmoji
        switch kind {
        case .shift:
            let now = CACurrentMediaTime()
            if now - lastShiftTap < 0.32 { shift = .locked } else { shift = shift == .off ? .on : .off }
            lastShiftTap = now; shiftIsManual = true
        case .layer(let l): layer = l; place()
        case .emoji: go(mode == .searchEmoji ? .typing : .emoji)
        case .globe, .delete: break
        case .enter:
            if searching { if mode == .searchGifs { gifs.search(query, now: true); go(.gifs) }; return }
            finishWord()
            insert("\n")
            after()
        case .space:
            if searching { setQuery(query + " "); return }
            let now = CACurrentMediaTime()
            if autoSpace { autoSpace = false }
            else if now - lastSpace < 0.6, TypingRules.doubleSpaceMakesPeriod(before: before) { erase(1); insert(". "); lastSpace = 0; after(); return }
            else { finishWord(); insert(" ") }
            lastSpace = now
            swiped = nil
            if layer != .letters { layer = .letters; place() }
            after()
        case .char(let c):
            let s = shift == .off ? c : c.uppercased()
            if searching { setQuery(query + c); return }
            typeText(s, at: point)
        }
    }

    private func typeText(_ s: String, at point: Pt?) {
        let isLetter = s.count == 1 && s.first!.isLetter
        if isLetter {
            if touches.count == TypingRules.words(before: before).current.count, let point { touches.append(point) } else { touches = [] }
            undo = nil
            insert(s)
        } else if autoSpace, TypingRules.hugsPreviousWord(s), before.hasSuffix(" ") {
            erase(1); insert(s + " ")
            swiped = nil
            after(); return
        } else {
            if ".,?!;:)".contains(s) { finishWord() } else { touches = [] }
            insert(s)
            if s == "'", layer != .letters { layer = .letters; place() }
        }
        autoSpace = false; swiped = nil
        after()
    }

    private func after() {
        if shift != .locked { shiftIsManual = false }
        refreshShift(); refreshSuggestions()
    }

    func keysTypedAlternate(_ text: String) {
        if mode == .searchGifs || mode == .searchEmoji { setQuery(query + text.lowercased()); return }
        typeText(text, at: nil)
    }

    func keysDelete(repeatCount n: Int) {
        if n > 0, n % 2 == 0 { feedback() }
        if mode == .searchGifs || mode == .searchEmoji { setQuery(String(query.dropLast())); return }
        autoSpace = false
        if n == 0, let u = undo, let last = before.last, before.dropLast().hasSuffix(u.fixed), !last.isLetter {
            // Backspace straight after an autocorrect puts back what you typed, and remembers it.
            erase(u.fixed.count + 1); insert(u.typed)
            undo = nil
            remember(u.typed, after: nil, force: true)
        } else if n == 0, let s = swiped, before.hasSuffix(s + " ") {
            erase(s.count + 1)
        } else if n > 18 {
            let spaces = before.reversed().prefix { $0 == " " }.count
            let word = before.dropLast(spaces).reversed().prefix { !$0.isWhitespace }.count
            erase(max(1, spaces + word))
        } else {
            if textDocumentProxy.selectedText?.isEmpty == false { textDocumentProxy.deleteBackward(); holdSync() } else { erase(1) }
            if !touches.isEmpty { touches.removeLast() }
        }
        undo = nil; swiped = nil
        after()
    }

    func keysMoveCursor(by n: Int) {
        textDocumentProxy.adjustTextPosition(byCharacterOffset: n)
        touches = []; undo = nil; swiped = nil; autoSpace = false
        holdSync()
    }

    func keysSwiped(_ path: [Pt]) {
        let (word, previous) = TypingRules.words(before: before)
        let last = word.isEmpty ? previous : word
        let found = brain.glide(path, last)
        guard let best = found.first else { return }
        if !word.isEmpty { finishWord(); insert(" ") }
        else if let c = before.last, !c.isWhitespace, !"(\"'@#/-\n".contains(c) { insert(" ") }
        let style = { (w: String) -> String in
            switch self.shift { case .locked: return w.uppercased(); case .on: return w.prefix(1).uppercased() + w.dropFirst(); case .off: return w }
        }
        let text = style(best)
        insert(text + " ")
        autoSpace = true; swiped = text; undo = nil; touches = []
        remember(text, after: last)
        shiftIsManual = false
        refreshShift()
        // Offer the runners-up in place of next-word guesses.
        token += 1
        suggestions = Suggestions(words: Array(found.dropFirst().prefix(3)).map(style)); suggestionsFor = ""
        bar.show(suggestions.words, primary: -1)
    }
}
