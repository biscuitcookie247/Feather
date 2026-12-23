import UIKit
import ImageIO

/// Small previews only, cached on disk by the system, so the keyboard stays far under iOS's memory limit.
final class GifLoader {
    static let shared = GifLoader()
    let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 3_000_000, diskCapacity: 80_000_000, directory: nil)
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c)
    }()
    private let memory: NSCache<NSURL, NSData> = { let c = NSCache<NSURL, NSData>(); c.totalCostLimit = 10_000_000; return c }()
    func trim() { memory.removeAllObjects(); session.configuration.urlCache?.memoryCapacity = 0 }
    @discardableResult
    func load(_ url: URL, _ done: @escaping (Data?) -> Void) -> URLSessionDataTask? {
        if let d = memory.object(forKey: url as NSURL) { done(d as Data); return nil }
        let t = session.dataTask(with: url) { [memory] data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            if ok, let data, data.count < 1_500_000 { memory.setObject(data as NSData, forKey: url as NSURL, cost: data.count) }
            DispatchQueue.main.async { done(ok ? data : nil) }
        }
        t.resume()
        return t
    }
}

final class GifCell: UICollectionViewCell {
    private var task: URLSessionDataTask?
    private var token = 0
    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 8
        contentView.layer.masksToBounds = true
        contentView.layer.contentsGravity = .resizeAspectFill
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    func show(_ g: Gif, theme: Theme) {
        stop()
        contentView.backgroundColor = theme.special
        isAccessibilityElement = true
        accessibilityLabel = g.title.isEmpty ? "GIF" : g.title
        let mine = token
        task = GifLoader.shared.load(g.preview) { [weak self] data in
            guard let self, self.token == mine, let data else { return }
            self.play(data, mine)
        }
    }
    /// ImageIO hands over one frame at a time, so a GIF never sits in memory fully decoded.
    private func play(_ data: Data, _ mine: Int) {
        let options = [kCGImageAnimationLoopCount as String: Double.infinity] as CFDictionary
        CGAnimateImageDataWithBlock(data as CFData, options) { [weak self] _, image, stop in
            guard let self, self.token == mine else { stop.pointee = true; return }
            self.contentView.layer.contents = image
        }
    }
    func stop() { token += 1; task?.cancel(); task = nil; contentView.layer.contents = nil }
    override func prepareForReuse() { super.prepareForReuse(); stop() }
}

/// Columns of different-height tiles, or a single sideways strip while searching.
final class TileLayout: UICollectionViewLayout {
    var strip = false
    var aspect: (Int) -> CGFloat = { _ in 1 }
    private var attributes: [UICollectionViewLayoutAttributes] = [], content = CGSize.zero
    override func prepare() {
        attributes = []
        guard let c = collectionView, c.numberOfSections > 0 else { content = .zero; return }
        let n = c.numberOfItems(inSection: 0), gap: CGFloat = 5, size = c.bounds.size
        guard size.width > 40, size.height > 20 else { content = .zero; return }
        if strip {
            var x = gap
            for i in 0..<n {
                let a = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: i, section: 0))
                let w = size.height * min(2.2, max(0.5, aspect(i)))
                a.frame = CGRect(x: x, y: 0, width: w, height: size.height)
                x += w + gap; attributes.append(a)
            }
            content = CGSize(width: x, height: size.height)
        } else {
            let columns = max(2, Int(size.width / 150)), w = (size.width - gap * CGFloat(columns + 1)) / CGFloat(columns)
            var tops = [CGFloat](repeating: 0, count: columns)
            for i in 0..<n {
                let k = tops.indices.min { tops[$0] < tops[$1] }!
                let a = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: i, section: 0))
                let h = w / min(2.5, max(0.55, aspect(i)))
                a.frame = CGRect(x: gap + CGFloat(k) * (w + gap), y: tops[k], width: w, height: h)
                tops[k] += h + gap; attributes.append(a)
            }
            content = CGSize(width: size.width, height: tops.max() ?? 0)
        }
    }
    override var collectionViewContentSize: CGSize { content }
    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? { attributes.filter { $0.frame.intersects(rect) } }
    override func layoutAttributesForItem(at i: IndexPath) -> UICollectionViewLayoutAttributes? { i.item < attributes.count ? attributes[i.item] : nil }
    override func shouldInvalidateLayout(forBoundsChange b: CGRect) -> Bool { b.size != collectionView?.bounds.size }
}

final class GifPanel: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    var onSearch: () -> Void = {}, onPick: (Gif) -> Void = { _ in }, onSetup: () -> Void = {}
    let footer = PanelFooter()
    var hasFullAccess = false
    /// Search mode: only a strip of results is shown, above the keys.
    var strip = false { didSet { if strip != oldValue { tiles.strip = strip; grid.contentOffset = .zero; tiles.invalidateLayout(); setNeedsLayout() } } }
    var theme = Theme.light { didSet { apply() } }
    private(set) var query = ""
    private var type = GifType.gifs, gifs: [Gif] = [], page = 0, more = false, showingRecents = false
    private var task: URLSessionDataTask?, debounce: DispatchWorkItem?
    private let tiles = TileLayout()
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: tiles)
    private let pill = SearchPill(), message = UIButton(type: .custom)
    private let kinds = UISegmentedControl(items: ["Recent"] + GifType.allCases.map(\.rawValue))

    override init(frame: CGRect) {
        super.init(frame: frame)
        tiles.aspect = { [weak self] i in CGFloat(self?.gifs[safe: i]?.aspect ?? 1) }
        grid.backgroundColor = .clear
        grid.dataSource = self; grid.delegate = self
        grid.register(GifCell.self, forCellWithReuseIdentifier: "g")
        grid.showsVerticalScrollIndicator = false; grid.showsHorizontalScrollIndicator = false
        pill.addAction(UIAction { [weak self] _ in self?.onSearch() }, for: .touchUpInside)
        message.titleLabel?.numberOfLines = 0
        message.titleLabel?.textAlignment = .center
        message.titleLabel?.font = .systemFont(ofSize: 15)
        message.addAction(UIAction { [weak self] _ in guard let self, self.needsSetup else { return }; self.onSetup() }, for: .touchUpInside)
        kinds.selectedSegmentIndex = 1
        kinds.addAction(UIAction { [weak self] _ in self?.changeKind() }, for: .valueChanged)
        footer.middle = kinds
        [pill, grid, message, footer].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private func apply() {
        footer.apply(theme)
        message.setTitleColor(theme.text, for: .normal)
        overrideUserInterfaceStyle = theme.dark ? .dark : .light
        refreshPill()
        grid.reloadData()
    }
    private func refreshPill() { pill.set(query, placeholder: "Search \(Settings.shared.provider.rawValue)", theme: theme) }
    private func changeKind() {
        let i = kinds.selectedSegmentIndex
        showingRecents = i == 0
        if i > 0 { type = GifType.allCases[i - 1] }
        reload()
    }

    /// Typed text from the search box. Waits for a short pause before asking the server.
    func search(_ q: String, now: Bool = false) {
        query = q; refreshPill()
        if showingRecents { showingRecents = false; kinds.selectedSegmentIndex = type == .gifs ? 1 : 2 }
        debounce?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.reload() }
        debounce = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (now ? 0 : 0.3), execute: w)
    }

    func reload() {
        task?.cancel(); task = nil
        page = 0; more = false
        refreshPill()
        if showingRecents {
            gifs = Settings.shared.recentGifs
            finish(gifs.isEmpty ? "GIFs you send show up here." : nil)
            return
        }
        gifs = []
        if !hasFullAccess { finish("GIFs need the internet. In iPhone Settings, open Feather > Keyboards and turn on Allow Full Access."); return }
        if Settings.shared.gifKey.isEmpty { finish("One-time setup: add a free \(Settings.shared.provider.rawValue) key in keyboard settings. Tap here.", setup: true); return }
        finish("Loading…")
        next()
    }
    private var needsSetup = false
    private func finish(_ text: String?, setup: Bool = false) {
        needsSetup = setup
        message.setTitle(text, for: .normal); message.isHidden = text == nil
        grid.reloadData(); tiles.invalidateLayout()
        if page <= 1 { grid.contentOffset = .zero }
    }
    private func next() {
        guard task == nil else { return }
        let s = Settings.shared, api = GifAPI(provider: s.provider, key: s.gifKey), want = page + 1
        guard let url = api.url(query: query, type: type, page: want) else { finish("That GIF key doesn't look right. Check it in keyboard settings.", setup: true); return }
        var made: URLSessionDataTask?
        made = GifLoader.shared.session.dataTask(with: url) { [weak self] data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let result = data.flatMap(api.parse)
            DispatchQueue.main.async {
                guard let self, let made, self.task === made else { return }
                self.task = nil
                guard let result, code == 200 else {
                    if want == 1 {
                        self.finish(code == 0 ? "No connection. Try again in a moment." : code == 429 ? "Too many searches for this key right now. Try again shortly."
                                    : "\(s.provider.rawValue) didn't accept the key (error \(code)). Tap to check it.", setup: code != 0 && code != 429)
                    }
                    return
                }
                self.page = want
                self.more = result.hasMore && want < 8
                let seen = Set(self.gifs.map(\.id))
                self.gifs += result.gifs.filter { !seen.contains($0.id) }
                self.finish(self.gifs.isEmpty ? "Nothing found for \"\(self.query)\"." : nil)
            }
        }
        task = made
        made?.resume()
    }
    /// Stops all playback and downloads when the panel closes.
    func close() {
        task?.cancel(); task = nil; debounce?.cancel()
        gifs = []; grid.reloadData(); query = ""; page = 0
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        pill.isHidden = strip; footer.isHidden = strip
        if strip { grid.frame = bounds.insetBy(dx: 0, dy: 3) } else {
            pill.frame = CGRect(x: 8, y: 6, width: w - 16, height: 34)
            footer.frame = CGRect(x: 0, y: h - 40, width: w, height: 40)
            grid.frame = CGRect(x: 0, y: 46, width: w, height: max(0, h - 46 - 42))
        }
        message.frame = grid.frame.insetBy(dx: 24, dy: 0)
        tiles.invalidateLayout()
    }

    func collectionView(_ c: UICollectionView, numberOfItemsInSection s: Int) -> Int { gifs.count }
    func collectionView(_ c: UICollectionView, cellForItemAt i: IndexPath) -> UICollectionViewCell {
        let cell = c.dequeueReusableCell(withReuseIdentifier: "g", for: i)
        if let g = cell as? GifCell, let gif = gifs[safe: i.item] { g.show(gif, theme: theme) }
        return cell
    }
    func collectionView(_ c: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt i: IndexPath) { (cell as? GifCell)?.stop() }
    func collectionView(_ c: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt i: IndexPath) {
        if more, i.item > gifs.count - 8 { next() }
    }
    func collectionView(_ c: UICollectionView, didSelectItemAt i: IndexPath) { if let g = gifs[safe: i.item] { onPick(g) } }
}

extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }
