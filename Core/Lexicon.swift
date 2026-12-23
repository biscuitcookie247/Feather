import Foundation

public struct Pt: Equatable {
    public var x: Float, y: Float
    public init(_ x: Float, _ y: Float) { self.x = x; self.y = y }
    @inline(__always) func dist(_ o: Pt) -> Float { let a = x - o.x, b = y - o.y; return (a * a + b * b).squareRoot() }
}

/// Letter centres in "key units": x runs 0...10 across the board, y goes down.
/// Every pose (folded, open, split) maps touches into this space, so correction and swipe
/// typing behave the same on all of them.
public enum KeyGrid {
    public static let rowStep: Float = 1.25
    public static let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    static let starts: [Float] = [0.5, 1.0, 2.0]
    static let centers: [Pt] = {
        var t = [Pt](repeating: Pt(5, 1.9), count: 128)
        for (r, row) in rows.enumerated() {
            for (i, c) in row.utf8.enumerated() {
                t[Int(c)] = Pt(starts[r] + Float(i), (Float(r) + 0.5) * rowStep)
            }
        }
        return t
    }()
    @inline(__always) public static func center(_ c: UInt8) -> Pt { centers[Int(c & 127)] }
}

/// Memory-mapped word trie. Opening it costs almost nothing: no parsing, no big heap.
public final class Lexicon {
    private let data: NSData
    private let base: UnsafeRawPointer
    public let nodeCount: Int
    private let pairCount: Int
    private let pairBase: Int

    public init?(url: URL) {
        guard let d = try? NSData(contentsOf: url, options: .alwaysMapped), d.length > 24 else { return nil }
        data = d
        base = d.bytes
        guard base.loadUnaligned(as: UInt32.self).littleEndian == 0x3148_5446 else { return nil }
        nodeCount = Int(base.loadUnaligned(fromByteOffset: 4, as: UInt32.self).littleEndian)
        pairCount = Int(base.loadUnaligned(fromByteOffset: 8, as: UInt32.self).littleEndian)
        pairBase = 12 + nodeCount * 12
        guard d.length >= pairBase + pairCount * 20 else { return nil }
    }

    @inline(__always) private func u8(_ n: Int, _ o: Int) -> UInt8 { base.load(fromByteOffset: 12 + n * 12 + o, as: UInt8.self) }
    @inline(__always) private func u32(_ off: Int) -> Int { Int(base.loadUnaligned(fromByteOffset: off, as: UInt32.self).littleEndian) }
    @inline(__always) func char(_ n: Int) -> UInt8 { u8(n, 0) }
    @inline(__always) func isWord(_ n: Int) -> Bool { u8(n, 1) & 1 != 0 }
    @inline(__always) func isSuggestable(_ n: Int) -> Bool { u8(n, 1) & 2 != 0 }
    @inline(__always) func isCapitalized(_ n: Int) -> Bool { u8(n, 1) & 4 != 0 }
    @inline(__always) func isLast(_ n: Int) -> Bool { u8(n, 1) & 8 != 0 }
    @inline(__always) func freq(_ n: Int) -> Int { Int(u8(n, 2)) }
    @inline(__always) func bestBelow(_ n: Int) -> Int { Int(u8(n, 3)) }
    @inline(__always) func firstChild(_ n: Int) -> Int { u32(12 + n * 12 + 4) }
    @inline(__always) func parent(_ n: Int) -> Int { u32(12 + n * 12 + 8) }

    @inline(__always) func forEachChild(_ n: Int, _ body: (Int) -> Void) {
        var c = firstChild(n)
        if c == 0 { return }
        while true { body(c); if isLast(c) { return }; c += 1 }
    }

    func node(_ word: [UInt8]) -> Int? {
        var n = 0
        for ch in word {
            var c = firstChild(n), hit = 0
            if c == 0 { return nil }
            while true { if char(c) == ch { hit = c; break }; if isLast(c) { break }; c += 1 }
            if hit == 0 { return nil }
            n = hit
        }
        return n
    }

    func bytes(_ node: Int) -> [UInt8] {
        var out: [UInt8] = [], n = node
        while n != 0 { out.append(char(n)); n = parent(n) }
        return out.reversed()
    }

    func word(_ node: Int) -> String {
        let s = String(decoding: bytes(node), as: UTF8.self)
        return isCapitalized(node) ? s.prefix(1).uppercased() + s.dropFirst() : s
    }

    func followers(_ node: Int) -> [Int] {
        var lo = 0, hi = pairCount
        while lo < hi {
            let m = (lo + hi) / 2, v = u32(pairBase + m * 20)
            if v < node { lo = m + 1 } else { hi = m }
        }
        guard lo < pairCount, u32(pairBase + lo * 20) == node else { return [] }
        return (1...4).map { u32(pairBase + lo * 20 + $0 * 4) }.filter { $0 != 0 }
    }
}
