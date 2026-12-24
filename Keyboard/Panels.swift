import UIKit

struct EmojiGroup: Decodable {
    let name: String
    let items: [[String]]
    static func load() -> [EmojiGroup] {
        guard let u = Bundle.main.url(forResource: "emoji", withExtension: "json"), let d = try? Data(contentsOf: u) else { return [] }
        return (try? JSONDecoder().decode([EmojiGroup].self, from: d)) ?? []
    }
}

final class EmojiCell: UICollectionViewCell {
    let label = UILabel()
    override init(frame: CGRect) {
        super.init(frame: frame)
        label.textAlignment = .center; label.font = .systemFont(ofSize: 30)
        contentView.addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func layoutSubviews() { super.layoutSubviews(); label.frame = contentView.bounds }
}

final class EmojiPanel: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    var onPick: (String) -> Void = { _ in }, onSearch: () -> Void = {}
    let footer = PanelFooter()
    var strip = false { didSet { if strip != oldValue { flow.scrollDirection = strip ? .horizontal : .vertical; grid.contentOffset = .zero; setNeedsLayout() } } }
    var theme = Theme.light { didSet { footer.apply(theme); overrideUserInterfaceStyle = theme.dark ? .dark : .light; pill.set("", placeholder: "Search emoji", theme: theme) } }
    private var groups: [EmojiGroup] = [], recents: [String] = [], results: [String] = []
    private let flow = UICollectionViewFlowLayout()
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: flow)
    private let pill = SearchPill()
    private let tabs = UISegmentedControl(items: ["🕘", "😀", "👋", "🐶", "🍔", "🚗", "⚽️", "💡", "❤️", "🏁"])

    override init(frame: CGRect) {
        super.init(frame: frame)
        flow.itemSize = CGSize(width: 42, height: 42)
        flow.minimumInteritemSpacing = 0; flow.minimumLineSpacing = 0
        grid.backgroundColor = .clear
        grid.dataSource = self; grid.delegate = self
        grid.showsVerticalScrollIndicator = false; grid.showsHorizontalScrollIndicator = false
        grid.register(EmojiCell.self, forCellWithReuseIdentifier: "e")
        pill.addAction(UIAction { [weak self] _ in self?.onSearch() }, for: .touchUpInside)
        tabs.addAction(UIAction { [weak self] _ in self?.jump() }, for: .valueChanged)
        footer.middle = tabs
        [pill, grid, footer].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func open() {
        if groups.isEmpty { groups = EmojiGroup.load() }
        recents = Settings.shared.recentEmoji
        tabs.selectedSegmentIndex = recents.isEmpty ? 1 : 0
        results = []
        grid.reloadData()
    }
    private func jump() {
        let s = tabs.selectedSegmentIndex
        guard s < numberOfSections(in: grid) else { return }
        if grid.numberOfItems(inSection: s) > 0 { grid.scrollToItem(at: IndexPath(item: 0, section: s), at: .top, animated: false) }
        else { grid.contentOffset = .zero }
    }
    func search(_ q: String) {
        let parts = q.lowercased().split(separator: " ")
        if parts.isEmpty { results = recents.isEmpty ? (groups.first?.items.prefix(40).compactMap(\.first) ?? []) : recents } else {
            var ranked: [(String, Int)] = []
            for g in groups { for e in g.items where e.count > 1 {
                let words = e[1].split(separator: " ")
                var score = 0
                for p in parts {
                    if let i = words.firstIndex(of: p) { score += 100 - min(i, 40) } else if let i = words.firstIndex(where: { $0.hasPrefix(p) }) { score += 40 - min(i, 30) } else { score = -1; break }
                }
                if score > 0 { ranked.append((e[0], score)) }
            } }
            results = ranked.enumerated().sorted { ($0.element.1, $1.offset) > ($1.element.1, $0.offset) }.prefix(60).map(\.element.0)
        }
        grid.reloadData(); grid.contentOffset = .zero
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        pill.isHidden = strip; footer.isHidden = strip
        if strip { grid.frame = bounds } else {
            pill.frame = CGRect(x: 8, y: 6, width: w - 16, height: 34)
            footer.frame = CGRect(x: 0, y: h - 40, width: w, height: 40)
            grid.frame = CGRect(x: 4, y: 44, width: w - 8, height: max(0, h - 86))
            let n = max(8, (w - 8) / 46).rounded(.down)
            flow.itemSize = CGSize(width: ((w - 8) / n).rounded(.down), height: 42)
        }
    }

    private func emoji(_ i: IndexPath) -> String? {
        if strip { return results[safe: i.item] }
        return i.section == 0 ? recents[safe: i.item] : groups[safe: i.section - 1]?.items[safe: i.item]?.first
    }
    func numberOfSections(in c: UICollectionView) -> Int { strip ? 1 : groups.count + 1 }
    func collectionView(_ c: UICollectionView, numberOfItemsInSection s: Int) -> Int { strip ? results.count : s == 0 ? recents.count : groups[s - 1].items.count }
    func collectionView(_ c: UICollectionView, cellForItemAt i: IndexPath) -> UICollectionViewCell {
        let cell = c.dequeueReusableCell(withReuseIdentifier: "e", for: i)
        (cell as? EmojiCell)?.label.text = emoji(i)
        return cell
    }
    func collectionView(_ c: UICollectionView, didSelectItemAt i: IndexPath) {
        guard let e = emoji(i) else { return }
        Settings.shared.recentEmoji = [e] + Settings.shared.recentEmoji.filter { $0 != e }
        onPick(e)
    }
    func scrollViewDidScroll(_ s: UIScrollView) {
        guard !strip, s.isDragging || s.isDecelerating, let top = grid.indexPathsForVisibleItems.min() else { return }
        if tabs.selectedSegmentIndex != top.section { tabs.selectedSegmentIndex = top.section }
    }
}

/// A plain list used for saved text and for settings.
final class ListPanel: UIView, UITableViewDataSource, UITableViewDelegate {
    struct Row {
        var title: String
        var value = ""
        var isOn: Bool? = nil
        var tap: () -> Void
        var delete: (() -> Void)? = nil
    }
    var rows: () -> [Row] = { [] }
    let footer = PanelFooter()
    var theme = Theme.light { didSet { footer.apply(theme); table.reloadData() } }
    private let table = UITableView(frame: .zero, style: .plain)
    private var shown: [Row] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        table.backgroundColor = .clear
        table.dataSource = self; table.delegate = self
        table.rowHeight = 44
        // The keyboard's own layout already keeps this clear of the screen edges; iOS adding its own insets cuts rows off.
        table.contentInsetAdjustmentBehavior = .never
        table.contentInset.bottom = 6
        // Rows react the instant they're touched instead of waiting to see if a scroll is starting.
        table.delaysContentTouches = false
        table.register(ValueCell.self, forCellReuseIdentifier: "r")
        addSubview(table); addSubview(footer)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    func reload() { shown = rows(); table.reloadData() }
    /// Only a few rows fit, so start at the top and show the scroll bar when the list opens.
    func open() {
        reload()
        table.contentOffset = .zero
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.table.flashScrollIndicators() }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let w = min(bounds.width, 640), x = (bounds.width - w) / 2
        table.frame = CGRect(x: x, y: 0, width: w, height: max(0, bounds.height - 40))
        footer.frame = CGRect(x: 0, y: bounds.height - 40, width: bounds.width, height: 40)
    }
    final class ValueCell: UITableViewCell {
        override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) { super.init(style: .value1, reuseIdentifier: reuseIdentifier) }
        required init?(coder: NSCoder) { fatalError("not used") }
    }
    func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { shown.count }
    func tableView(_ t: UITableView, cellForRowAt i: IndexPath) -> UITableViewCell {
        let c = t.dequeueReusableCell(withIdentifier: "r", for: i), r = shown[i.row]
        c.backgroundColor = .clear
        c.textLabel?.text = r.title
        c.textLabel?.textColor = theme.text
        c.textLabel?.font = .systemFont(ofSize: 16)
        c.textLabel?.adjustsFontSizeToFitWidth = true; c.textLabel?.minimumScaleFactor = 0.7
        c.detailTextLabel?.adjustsFontSizeToFitWidth = true; c.detailTextLabel?.minimumScaleFactor = 0.7
        c.detailTextLabel?.text = r.isOn.map { $0 ? "On" : "Off" } ?? r.value
        c.detailTextLabel?.textColor = r.isOn == true ? theme.accent : theme.text.withAlphaComponent(0.6)
        return c
    }
    func tableView(_ t: UITableView, didSelectRowAt i: IndexPath) { t.deselectRow(at: i, animated: true); shown[safe: i.row]?.tap() }
    func tableView(_ t: UITableView, trailingSwipeActionsConfigurationForRowAt i: IndexPath) -> UISwipeActionsConfiguration? {
        guard let d = shown[safe: i.row]?.delete else { return nil }
        return UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: "Delete") { _, _, done in d(); done(true) }])
    }
}
