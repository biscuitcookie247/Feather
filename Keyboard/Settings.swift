import UIKit

/// Everything lives in the keyboard's own storage, so it needs no App Group and survives sideloading.
final class Settings {
    static let shared = Settings()
    private let d = UserDefaults.standard
    private init() {
        d.register(defaults: ["autocorrect": true, "glide": true, "haptics": true, "popups": true, "split": 0, "height": 1, "theme": 0, "provider": GifProvider.klipy.rawValue])
    }
    var autocorrect: Bool { get { d.bool(forKey: "autocorrect") } set { d.set(newValue, forKey: "autocorrect") } }
    var glide: Bool { get { d.bool(forKey: "glide") } set { d.set(newValue, forKey: "glide") } }
    var haptics: Bool { get { d.bool(forKey: "haptics") } set { d.set(newValue, forKey: "haptics") } }
    var clicks: Bool { get { d.bool(forKey: "clicks") } set { d.set(newValue, forKey: "clicks") } }
    var popups: Bool { get { d.bool(forKey: "popups") } set { d.set(newValue, forKey: "popups") } }
    var numberRow: Bool { get { d.bool(forKey: "numberRow") } set { d.set(newValue, forKey: "numberRow") } }
    var gifLinks: Bool { get { d.bool(forKey: "gifLinks") } set { d.set(newValue, forKey: "gifLinks") } }
    var split: SplitMode { get { SplitMode(rawValue: d.integer(forKey: "split")) ?? .auto } set { d.set(newValue.rawValue, forKey: "split") } }
    var height: Int { get { d.integer(forKey: "height") } set { d.set(newValue, forKey: "height") } }
    var heightScale: CGFloat { [0.94, 1.07, 1.18][max(0, min(2, height))] }
    var theme: Int { get { d.integer(forKey: "theme") } set { d.set(newValue, forKey: "theme") } }
    var provider: GifProvider { get { GifProvider(rawValue: d.string(forKey: "provider") ?? "") ?? .klipy } set { d.set(newValue.rawValue, forKey: "provider") } }
    var gifKey: String {
        get { d.string(forKey: "key-" + provider.rawValue) ?? "" }
        set { d.set(newValue, forKey: "key-" + provider.rawValue) }
    }
    var recentEmoji: [String] { get { d.stringArray(forKey: "emoji") ?? [] } set { d.set(Array(newValue.prefix(40)), forKey: "emoji") } }
    var clips: [String] { get { d.stringArray(forKey: "clips") ?? [] } set { d.set(Array(newValue.prefix(50)), forKey: "clips") } }
    var recentGifs: [Gif] {
        get { decode([Gif].self, "gifs") ?? [] }
        set { encode(Array(newValue.prefix(24)), "gifs") }
    }
    var learned: Learned {
        get { decode(Learned.self, "learned") ?? Learned() }
        set { encode(newValue, "learned") }
    }
    private func decode<T: Decodable>(_ t: T.Type, _ k: String) -> T? { d.data(forKey: k).flatMap { try? JSONDecoder().decode(t, from: $0) } }
    private func encode<T: Encodable>(_ v: T, _ k: String) { d.set(try? JSONEncoder().encode(v), forKey: k) }
}

struct Theme {
    let name: String
    /// nil keeps the system's own keyboard backdrop.
    let background: UIColor?
    let key: UIColor, special: UIColor, text: UIColor, accent: UIColor, popup: UIColor
    let dark: Bool

    private static func hex(_ v: UInt32, _ a: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a)
    }
    static let light = Theme(name: "System", background: nil, key: .white, special: hex(0xABB1BC), text: .black, accent: hex(0x0A6CFF), popup: .white, dark: false)
    static let dark = Theme(name: "System", background: nil, key: hex(0xFFFFFF, 0.28), special: hex(0xFFFFFF, 0.13), text: .white, accent: hex(0x3D8BFF), popup: hex(0x5C5C60), dark: true)
    static let custom = [
        Theme(name: "Black", background: hex(0x000000), key: hex(0x222226), special: hex(0x131316), text: hex(0xF2F2F5), accent: hex(0x5E9BFF), popup: hex(0x3A3A40), dark: true),
        Theme(name: "Dusk", background: hex(0x1E1613), key: hex(0x4A3529), special: hex(0x32241C), text: hex(0xF6E3C8), accent: hex(0xE08A3C), popup: hex(0x6B4B38), dark: true),
        Theme(name: "Neon", background: hex(0x0D0A1F), key: hex(0x241C4A), special: hex(0x171233), text: hex(0x8CF5FF), accent: hex(0xFF3CAC), popup: hex(0x3B2E78), dark: true),
        Theme(name: "Mint", background: hex(0xDDEBE4), key: hex(0xFFFFFF), special: hex(0xB4CFC2), text: hex(0x12332A), accent: hex(0x0E7A5F), popup: hex(0xFFFFFF), dark: false),
    ]
    static let names = ["System"] + custom.map(\.name)
    static func current(systemDark: Bool) -> Theme {
        let i = Settings.shared.theme
        return i >= 1 && i <= custom.count ? custom[i - 1] : systemDark ? dark : light
    }
}
