import Foundation

public struct Suggestions: Equatable {
    /// Up to three words for the bar, best first.
    public var words: [String] = []
    /// What the space bar should replace the typed word with, if anything.
    public var correction: String?
    public init(words: [String] = [], correction: String? = nil) { self.words = words; self.correction = correction }
}

/// What the keyboard has learned from you. Stays on the phone.
public struct Learned: Codable, Equatable {
    public var words: [String: Int] = [:]
    public var next: [String: [String: Int]] = [:]
    public init() {}
}

/// Autocorrect, completions, next-word prediction and swipe typing. Not thread safe: use from one queue.
public final class Engine {
    let lex: Lexicon
    public var learned = Learned()
    private var glideIndex: [[Int32]] = []

    public init(lexicon: Lexicon) { lex = lexicon }

    // MARK: Known words

    static func ascii(_ s: String) -> [UInt8]? {
        let b = Array(s.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").utf8)
        return b.allSatisfy({ ($0 >= 97 && $0 <= 122) || $0 == 39 }) ? b : nil
    }

    public func isKnown(_ word: String) -> Bool {
        if (learned.words[word.lowercased()] ?? 0) >= 2 { return true }
        guard let b = Engine.ascii(word), let n = lex.node(b), lex.isWord(n) else { return false }
        return lex.isSuggestable(n) || lex.freq(n) > 100
    }

    /// Call when a word is finished. Unknown words are accepted after being typed twice.
    public func learn(_ word: String, after previous: String?, force: Bool = false) {
        let w = word.lowercased()
        guard w.count >= 2, w.count <= 24, w.rangeOfCharacter(from: .decimalDigits) == nil else { return }
        if force { learned.words[w] = max(2, learned.words[w] ?? 0) }
        else if !isKnown(w) { learned.words[w, default: 0] += 1 }
        if let p = previous?.lowercased(), !p.isEmpty {
            learned.next[p, default: [:]][word, default: 0] += 1
            if learned.next[p]!.count > 12, let low = learned.next[p]!.min(by: { $0.value < $1.value }) { learned.next[p]![low.key] = nil }
            if learned.next.count > 1500, let k = learned.next.first(where: { $0.value.values.allSatisfy { $0 == 1 } && $0.key != p })?.key { learned.next[k] = nil }
        }
        if learned.words.count > 3000, let k = learned.words.first(where: { $0.value == 1 && $0.key != w })?.key { learned.words[k] = nil }
    }

    static let fixes = ["alot": "a lot", "aswell": "as well", "infact": "in fact", "eachother": "each other", "incase": "in case", "noone": "no one", "helo": "hello"]

    // MARK: Suggestions

    static func matchCase(_ word: String, typed: String) -> String {
        let letters = typed.filter { $0.isLetter }
        if letters.count > 1, letters == letters.uppercased() { return word.uppercased() }
        if let f = letters.first, f.isUppercase { return word.prefix(1).uppercased() + word.dropFirst() }
        return word
    }

    public func nextWords(after previous: String?) -> [String] {
        var out: [String] = []
        if let p = previous?.lowercased(), !p.isEmpty {
            out += (learned.next[p] ?? [:]).filter { $0.value >= 2 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(3).map(\.key)
            if let b = Engine.ascii(p), let n = lex.node(b) { out += lex.followers(n).map(lex.word) }
        }
        out += previous == nil ? ["I", "The", "I'm"] : ["the", "I", "and"]
        var seen = Set<String>()
        return Array(out.filter { seen.insert($0.lowercased()).inserted }.prefix(3))
    }

    /// `touches` are where the finger actually landed, in key units, one per letter (optional).
    public func suggest(_ typed: String, touches: [Pt] = [], previous: String? = nil) -> Suggestions {
        guard !typed.isEmpty else { return Suggestions(words: nextWords(after: previous)) }
        let cased = { Engine.matchCase($0, typed: typed) }
        guard let bytes = Engine.ascii(typed), bytes.count <= 24 else { return Suggestions(words: [typed]) }
        let known = isKnown(typed)
        let boost = boosts(previous)

        var ranked: [(String, Float)] = []
        if typed.count >= 2 || typed.lowercased() == "i" {
            for c in corrections(bytes, touches: touches.count == bytes.count ? touches : [], boost: boost) {
                ranked.append((lex.word(c.node), c.score))
            }
        }
        var correction: String?
        if let fixed = Engine.fixes[typed.lowercased()] {
            correction = cased(fixed)
        } else if !known || typed == "i", let best = ranked.first(where: { $0.0.lowercased() != typed.lowercased() || $0.0 != typed }) {
            correction = cased(best.0)
        } else if known, let n = lex.node(bytes), lex.isWord(n), lex.isCapitalized(n), lex.word(n) != typed, typed == typed.lowercased() {
            // "tennessee" -> "Tennessee"
            correction = lex.word(n)
        }
        if !known, correction == nil, let pair = splitWords(bytes) { correction = cased(pair); ranked.insert((pair, 999), at: 0) }
        if correction == typed { correction = nil }

        for c in completions(bytes, boost: boost) { ranked.append(c) }
        let low = typed.lowercased()
        for (w, n) in learned.words where n >= 2 && w.count > low.count && w.hasPrefix(low) { ranked.append((w, 150 + Float(min(n, 30)))) }
        ranked.sort { $0.1 > $1.1 }

        var words: [String] = [], seen = Set<String>()
        func add(_ w: String) { if words.count < 3, seen.insert(w.lowercased()).inserted { words.append(w) } }
        if let c = correction { add(c) }
        add(typed)
        ranked.forEach { add(cased($0.0)) }
        return Suggestions(words: words, correction: correction)
    }

    private func boosts(_ previous: String?) -> [Int: Float] {
        guard let p = previous, let b = Engine.ascii(p) else { return [:] }
        var out: [Int: Float] = [:]
        if let n = lex.node(b) { for (i, f) in lex.followers(n).enumerated() { out[f] = 40 - Float(i) * 5 } }
        for (w, c) in learned.next[p.lowercased()] ?? [:] {
            if let wb = Engine.ascii(w), let n = lex.node(wb) { out[n] = max(out[n] ?? 0, min(60, 15 + Float(c) * 8)) }
        }
        return out
    }

    private func splitWords(_ b: [UInt8]) -> String? {
        guard b.count >= 5 else { return nil }
        var best: (String, Int)?
        for i in 1..<b.count {
            if i == 1 && b[0] != 97 && b[0] != 105 || b.count - i == 1 { continue }
            guard let l = lex.node(Array(b[..<i])), let r = lex.node(Array(b[i...])), lex.isSuggestable(l), lex.isSuggestable(r) else { continue }
            let s = min(lex.freq(l), lex.freq(r))
            if s > 120, s > best?.1 ?? 0 { best = (lex.word(l) + " " + lex.word(r), s) }
        }
        return best?.0
    }

    // MARK: Completions (best-first walk of the trie)

    private func completions(_ prefix: [UInt8], boost: [Int: Float]) -> [(String, Float)] {
        guard let start = lex.node(prefix) else { return [] }
        var open: [(node: Int, best: Int)] = [(start, 255)], found: [(String, Float)] = [], steps = 0
        for (n, b) in boost {
            let w = lex.bytes(n)
            if w.count > prefix.count, w.starts(with: prefix) { found.append((lex.word(n), Float(lex.freq(n)) + b)) }
        }
        var direct = 0
        while !open.isEmpty, direct < 4, steps < 600 {
            steps += 1
            var k = 0
            for i in open.indices where open[i].best > open[k].best { k = i }
            let top = open.remove(at: k)
            if top.node < 0 {
                found.append((lex.word(-top.node), Float(top.best) - 25)); direct += 1
                continue
            }
            lex.forEachChild(top.node) { c in
                if lex.isSuggestable(c) { open.append((-c, lex.freq(c))) }
                if lex.firstChild(c) != 0 { open.append((c, lex.bestBelow(c))) }
            }
        }
        return found
    }

    // MARK: Corrections (weighted edit distance over the trie)

    private func corrections(_ typed: [UInt8], touches: [Pt], boost: [Int: Float]) -> [(node: Int, score: Float)] {
        let n = typed.count, w = n + 1
        let limit: Float = n <= 2 ? 0.62 : n == 3 ? 0.95 : n <= 5 ? 1.35 : n <= 8 ? 1.9 : 2.3
        // Cost of reading typed letter i as letter c, from how far the finger was from c.
        var sub = [Float](repeating: 1.3, count: n * 128)
        for i in 0..<n {
            let at = touches.isEmpty ? KeyGrid.center(typed[i]) : touches[i]
            for c in 97...122 {
                let d = at.dist(KeyGrid.center(UInt8(c)))
                var v: Float = d < 1.35 ? max(0.3, 0.2 + 0.38 * d) : d < 1.8 ? 0.95 : 1.3
                if c == Int(typed[i]) { v = 0 } else if i == 0 { v += 0.25 }
                sub[i * 128 + c] = v
            }
            if typed[i] == 39 { sub[i * 128 + 39] = 0 }
        }
        let maxDepth = n + 4
        var rows = [Float](repeating: 0, count: (maxDepth + 1) * w)
        for i in 1...n { rows[i] = rows[i - 1] + 0.75 }
        var results: [(node: Int, score: Float)] = []

        rows.withUnsafeMutableBufferPointer { rows in
            sub.withUnsafeBufferPointer { sub in
                func walk(_ parent: Int, _ depth: Int, _ prev: UInt8) {
                    if depth > maxDepth { return }
                    let above = (depth - 1) * w, here = depth * w
                    lex.forEachChild(parent) { c in
                        let ch = lex.char(c)
                        let skip: Float = ch == 39 ? 0.1 : ch == prev ? 0.15 : 0.75
                        rows[here] = rows[above] + skip
                        var low = rows[here]
                        for i in 1...n {
                            let extra: Float = i > 1 && typed[i - 1] == typed[i - 2] ? 0.4 : 0.75
                            var v = min(rows[above + i - 1] + sub[(i - 1) * 128 + Int(ch)], rows[above + i] + skip, rows[here + i - 1] + extra)
                            if depth > 1, i > 1, typed[i - 1] == prev, typed[i - 2] == ch, prev != ch {
                                v = min(v, rows[here - 2 * w + i - 2] + 0.55)
                            }
                            rows[here + i] = v
                            low = min(low, v)
                        }
                        let cost = rows[here + n]
                        if cost <= limit, lex.isSuggestable(c) {
                            // Only an apostrophe missing ("im", "dont") is nearly always what was meant.
                            let bare: Float = cost > 0.05 && cost < 0.15 ? 60 : 0
                            results.append((c, Float(lex.freq(c)) - 95 * cost + (boost[c] ?? 0) + bare))
                        }
                        if low <= limit, lex.firstChild(c) != 0 { walk(c, depth + 1, ch) }
                    }
                }
                walk(0, 1, 0)
            }
        }
        results.sort { $0.score > $1.score }
        return Array(results.prefix(4))
    }

    // MARK: Swipe typing

    private static let samples = 28

    static func resample(_ p: [Pt], _ n: Int) -> [Pt] {
        guard let first = p.first else { return [] }
        var total: Float = 0
        for i in 1..<max(1, p.count) { total += p[i].dist(p[i - 1]) }
        if total < 0.001 { return [Pt](repeating: first, count: n) }
        let step = total / Float(n - 1)
        var out = [first]; out.reserveCapacity(n)
        var acc: Float = 0
        for i in 1..<p.count {
            var a = p[i - 1]; let b = p[i]
            var d = a.dist(b)
            while acc + d >= step, out.count < n, d > 0 {
                let t = (step - acc) / d
                a = Pt(a.x + t * (b.x - a.x), a.y + t * (b.y - a.y))
                out.append(a); d = a.dist(b); acc = 0
            }
            acc += d
        }
        while out.count < n { out.append(p[p.count - 1]) }
        return out
    }

    private func buildGlideIndex() {
        glideIndex = [[Int32]](repeating: [], count: 26)
        for n in 1..<lex.nodeCount where lex.isSuggestable(n) && lex.freq(n) >= 45 && lex.parent(n) != 0 {
            var r = n; while lex.parent(r) != 0 { r = lex.parent(r) }
            let i = Int(lex.char(r)) - 97
            if i >= 0, i < 26 { glideIndex[i].append(Int32(n)) }
        }
    }

    /// Call off the main thread ahead of the first swipe.
    public func warmUp() { if glideIndex.isEmpty { buildGlideIndex() } }

    /// `path` is the finger's track in key units.
    public func glide(_ path: [Pt], previous: String? = nil) -> [String] {
        warmUp()
        guard path.count > 2, let start = path.first, let end = path.last else { return [] }
        var length: Float = 0
        for i in 1..<path.count { length += path[i].dist(path[i - 1]) }
        let track = Engine.resample(path, Engine.samples), boost = boosts(previous)
        var found: [(String, Float)] = []

        func score(_ letters: [UInt8]) -> Float? {
            var pts: [Pt] = []
            for c in letters where c != 39 {
                let p = KeyGrid.center(c)
                if pts.last != p { pts.append(p) }
            }
            guard pts.count > 1 else { return nil }
            var len: Float = 0
            for i in 1..<pts.count { len += pts[i].dist(pts[i - 1]) }
            if abs(len - length) > 1.6 + 0.3 * length { return nil }
            let t = Engine.resample(pts, Engine.samples)
            var sum: Float = 0
            for i in 0..<t.count { sum += t[i].dist(track[i]) * (i == 0 || i == t.count - 1 ? 2 : 1) }
            let mean = sum / Float(t.count + 2)
            return mean > 1.3 ? nil : mean
        }

        for f in 0..<26 where KeyGrid.center(UInt8(97 + f)).dist(start) < 1.25 {
            for n32 in glideIndex[f] {
                let n = Int(n32)
                if KeyGrid.center(lex.char(n)).dist(end) > 1.35 { continue }
                if let m = score(lex.bytes(n)) { found.append((lex.word(n), Float(lex.freq(n)) * 0.55 - 290 * m + (boost[n] ?? 0) * 0.5)) }
            }
        }
        for (w, c) in learned.words where c >= 2 {
            guard let b = Engine.ascii(w), let a = b.first, let z = b.last, lex.node(b).map({ !lex.isSuggestable($0) }) ?? true,
                  KeyGrid.center(a).dist(start) < 1.25, KeyGrid.center(z).dist(end) < 1.35, let m = score(b) else { continue }
            found.append((w, 85 - 290 * m))
        }
        found.sort { $0.1 > $1.1 }
        return found.prefix(4).map(\.0)
    }
}
