import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public enum Layer: Equatable { case letters, numbers, symbols }

public enum KeyKind: Equatable {
    case char(String), shift, delete, layer(Layer), space, enter, emoji, globe
}

public struct Key: Equatable {
    public let kind: KeyKind
    public let frame: CGRect
    public let row: Int
}

public enum SplitMode: Int, CaseIterable { case auto, on, off }

/// The shape the phone is in. A keyboard extension gets no hinge signal on iPhone Duo,
/// so this is worked out from the screen it is on.
public struct Pose: Equatable {
    public enum Form { case phone, phoneSideways, openUpright, openSideways }
    public let form: Form
    public init(screen: CGSize) {
        let sideways = screen.width > screen.height
        if min(screen.width, screen.height) >= 540 { form = sideways ? .openSideways : .openUpright }
        else { form = sideways ? .phoneSideways : .phone }
    }
    public var isLarge: Bool { form == .openUpright || form == .openSideways }
    public func isSplit(_ mode: SplitMode) -> Bool {
        switch mode {
        case .auto: return form == .openSideways
        case .on: return isLarge
        case .off: return false
        }
    }
    var rowHeight: CGFloat {
        switch form { case .phone: return 54; case .phoneSideways: return 40; case .openUpright: return 58; case .openSideways: return 55 }
    }
    public var barHeight: CGFloat { form == .phoneSideways ? 38 : 44 }
}

public struct LayoutOptions: Equatable {
    public var layer = Layer.letters
    public var split = SplitMode.auto
    public var numberRow = false
    public var showsGlobe = false
    public var heightScale: CGFloat = 1
    /// Key left of the emoji key: "," normally, "@" for email, "/" for web addresses.
    public var sideKey = ","
    public init() {}
}

public struct KeyLayout: Equatable {
    public let size: CGSize
    public let keys: [Key]
    public let isSplit: Bool
    public let pose: Pose
    let rowHeight: CGFloat
    let pitch: CGFloat
    let margin: CGFloat
    let letterTop: CGFloat
    static let inset = CGSize(width: 2.5, height: 4.5)

    public static func height(pose: Pose, options: LayoutOptions) -> CGFloat {
        let extra: CGFloat = options.numberRow ? 0.8 : 0
        return ((4 + extra) * pose.rowHeight * options.heightScale).rounded() + 4
    }

    public init(width: CGFloat, pose: Pose, options o: LayoutOptions) {
        let rh = (pose.rowHeight * o.heightScale)
        let split = pose.isSplit(o.split) && width >= 600
        let p: CGFloat, m: CGFloat
        if split {
            // 5.5 keys a side. Leaves at least 100 pt free over the fold.
            p = min(62, (width - 8 - 100) / 11); m = 4
        } else {
            p = min(pose.isLarge ? 68 : width, (width - 6) / 10); m = (width - p * 10) / 2
        }
        self.pose = pose; isSplit = split; rowHeight = rh; pitch = p; margin = m
        let extraRow = o.numberRow
        let top: CGFloat = extraRow ? rh * 0.8 : 0
        size = CGSize(width: width, height: KeyLayout.height(pose: pose, options: o))
        var out: [Key] = []

        func add(_ kind: KeyKind, _ a: CGFloat, _ b: CGFloat, row: Int, y: CGFloat, h: CGFloat) {
            func put(_ x0: CGFloat, _ x1: CGFloat) {
                let r = CGRect(x: x0, y: y, width: x1 - x0, height: h).insetBy(dx: KeyLayout.inset.width, dy: min(KeyLayout.inset.height, h * 0.1))
                out.append(Key(kind: kind, frame: r, row: row))
            }
            guard split else { put(m + a * p, m + b * p); return }
            let left = { (u: CGFloat) in m + u * p }, right = { (u: CGFloat) in width - m - (10 - u) * p }
            if kind == .space { put(left(a), left(5.5)); put(right(4.5), right(b)); return }
            let mid = (a + b) / 2
            if mid < 5.25 { put(left(a), left(b)) }
            if mid > 4.75 { put(right(a), right(b)) }
        }
        func run(_ s: [String], from start: CGFloat, step: CGFloat = 1, row: Int) {
            for (i, c) in s.enumerated() {
                let a = start + CGFloat(i) * step
                add(.char(c), a, a + step, row: row, y: top + CGFloat(row) * rh, h: rh)
            }
        }
        let chars = { (s: String) in s.map(String.init) }

        if extraRow {
            // Digits normally; on the number layer, where digits are already there, the symbols.
            for (i, c) in chars(o.layer == .numbers ? "[]{}#%^*+=" : "1234567890").enumerated() {
                add(.char(c), CGFloat(i), CGFloat(i) + 1, row: -1, y: 0, h: rh * 0.8)
            }
        }
        let y2 = top + 2 * rh
        switch o.layer {
        case .letters:
            run(chars(KeyGrid.rows[0]), from: 0, row: 0)
            run(chars(KeyGrid.rows[1]), from: 0.5, row: 1)
            add(.shift, 0, 1.4, row: 2, y: y2, h: rh)
            run(chars(KeyGrid.rows[2]), from: 1.5, row: 2)
        case .numbers:
            run(chars("1234567890"), from: 0, row: 0)
            run(chars("-/:;()$&@\""), from: 0, row: 1)
            add(.layer(.symbols), 0, 1.4, row: 2, y: y2, h: rh)
            run([".", ",", "?", "!", "'"], from: 1.5, step: 1.4, row: 2)
        case .symbols:
            run(chars("[]{}#%^*+="), from: 0, row: 0)
            run(chars("_\\|~<>€£¥•"), from: 0, row: 1)
            add(.layer(.numbers), 0, 1.4, row: 2, y: y2, h: rh)
            run([".", ",", "?", "!", "'"], from: 1.5, step: 1.4, row: 2)
        }
        add(.delete, 8.6, 10, row: 2, y: y2, h: rh)

        let y3 = top + 3 * rh
        var x: CGFloat = 0
        func bottom(_ k: KeyKind, _ w: CGFloat) { add(k, x, x + w, row: 3, y: y3, h: rh); x += w }
        bottom(.layer(o.layer == .letters ? .numbers : .letters), 1.35)
        bottom(.char(o.sideKey), 1)
        if o.showsGlobe { bottom(.globe, 1) }
        bottom(.emoji, 1)
        bottom(.space, 7.3 - x)
        bottom(.char("."), 1)
        bottom(.enter, 1.7)
        keys = out
        letterTop = top
    }

    /// The key a touch belongs to. There are no dead zones between keys, only over the fold when split.
    public func key(at p: CGPoint) -> Int? {
        let row = p.y < letterTop ? -1 : min(3, max(0, Int((p.y - letterTop) / rowHeight)))
        var best: (Int, CGFloat)?
        for (i, k) in keys.enumerated() where k.row == row {
            let d = max(k.frame.minX - p.x, p.x - k.frame.maxX, 0)
            if d < best?.1 ?? .greatestFiniteMagnitude { best = (i, d) }
        }
        guard let b = best else { return nil }
        let edge = p.x < pitch || p.x > size.width - pitch
        return isSplit && b.1 > pitch * 0.5 && !edge ? nil : b.0
    }

    /// Screen point to key units (see KeyGrid).
    public func unit(_ p: CGPoint) -> Pt {
        let y = Float((p.y - letterTop) / rowHeight) * KeyGrid.rowStep
        guard isSplit else { return Pt(Float((p.x - margin) / pitch), y) }
        let l = margin + 5.5 * pitch, r = size.width - margin - 5.5 * pitch
        if p.x <= l { return Pt(min(5.0, Float((p.x - margin) / pitch)), y) }
        if p.x >= r { return Pt(max(5.0, Float(10 - (size.width - margin - p.x) / pitch)), y) }
        return Pt(5, y)
    }
}
