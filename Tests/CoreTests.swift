import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import Core

final class CoreTests: XCTestCase {
    static let engine: Engine = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return Engine(lexicon: Lexicon(url: root.appendingPathComponent("Data/lexicon.bin"))!)
    }()
    var e: Engine { Self.engine }
    override func setUp() { e.learned = Learned() }

    func testCorrections() {
        let cases = ["teh": "the", "dont": "don't", "im": "I'm", "i": "I", "recieve": "receive", "becuase": "because", "definately": "definitely",
                     "tomorow": "tomorrow", "helo": "hello", "wprk": "work", "thsi": "this", "abd": "and", "yoi": "you", "keybaord": "keyboard",
                     "Teh": "The", "TEH": "THE", "cant": "can't", "wierd": "weird", "goimg": "going", "probaly": "probably", "tennessee": "Tennessee",
                     "alot": "a lot", "ofthe": "of the", "seperate": "separate", "whats": "what's", "didnt": "didn't", "tommorow": "tomorrow", "somthing": "something"]
        for (a, b) in cases { XCTAssertEqual(e.suggest(a).correction, b, a) }
    }
    func testLeavesGoodWordsAlone() {
        for w in ["the", "gonna", "lol", "well", "its", "were", "ill", "shed", "hell", "cool", "gif", "iPhone", "omg", "wifi", "app", "u", "k", "hockey", "keyboard", "Nashville", "fold", "duo", "ok", "yeah", "haha", "tbh"] {
            XCTAssertNil(e.suggest(w).correction, w)
        }
    }
    func testLearning() {
        XCTAssertFalse(e.isKnown("zorblax"))
        e.learn("zorblax", after: nil); e.learn("zorblax", after: nil)
        XCTAssertNil(e.suggest("zorblax").correction)
        XCTAssertTrue(e.suggest("zorb").words.contains("zorblax"))
        e.learn("pizza", after: "want"); e.learn("pizza", after: "want")
        XCTAssertEqual(e.nextWords(after: "want").first, "pizza")
    }
    func testCompletionAndNext() {
        XCTAssertTrue(e.suggest("tomorr").words.contains("tomorrow"), "\(e.suggest("tomorr"))")
        XCTAssertTrue(e.suggest("keyb").words.contains("keyboard"))
        XCTAssertEqual(e.nextWords(after: "thank").first, "you")
        XCTAssertEqual(e.nextWords(after: nil).count, 3)
    }
    func testNoSwearSuggestions() {
        for w in ["fuc", "shi", "bitc"] { XCTAssertFalse(e.suggest(w).words.contains { ["fuck", "shit", "bitch"].contains($0) }) }
        XCTAssertNil(e.suggest("shit").correction)
    }

    static let common = """
    the and you that have for not with this but his from they say her she will one all would there their what out about who get which when make can like time just him know take people into year your good some could them see other than then now look only come its over think also back after use two how our work first well way even new want because any these give day most us going tomorrow tonight hockey thanks please sorry really great awesome morning dinner coffee movie weekend birthday friend phone keyboard
    """.split { $0.isWhitespace }.map(String.init)

    struct RNG: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s } }
    func gauss(_ r: inout RNG) -> Float { let u = Float.random(in: 1e-6..<1, using: &r), v = Float.random(in: 0..<1, using: &r); return (-2 * log(u)).squareRoot() * cos(2 * .pi * v) }

    /// Simulated sloppy swipes: finger misses each key centre by about a quarter key and cuts corners.
    func testGlide() {
        var r = RNG(s: 42), top1 = 0, top4 = 0, total = 0, miss: [String] = []
        for w in Self.common where w.count > 2 {
            for _ in 0..<5 {
                var pts = w.utf8.map { c -> Pt in let k = KeyGrid.center(c); return Pt(k.x + 0.24 * gauss(&r), k.y + 0.24 * gauss(&r)) }
                pts = Engine.resample(pts, 60)
                var s = pts
                for i in 2..<58 { s[i] = Pt((pts[i-2].x + pts[i-1].x + pts[i].x + pts[i+1].x + pts[i+2].x) / 5, (pts[i-2].y + pts[i-1].y + pts[i].y + pts[i+1].y + pts[i+2].y) / 5) }
                let g = e.glide(s).map { $0.lowercased() }
                total += 1; if g.first == w { top1 += 1 } else { miss.append("\(w)>\(g.first ?? "-")") }; if g.contains(w) { top4 += 1 }
            }
        }
        print("GLIDE top1 \(top1 * 100 / total)% top4 \(top4 * 100 / total)%", miss.prefix(40))
        XCTAssertGreaterThan(top1 * 100 / total, 80); XCTAssertGreaterThan(top4 * 100 / total, 93)
    }
    /// Simulated sloppy taps, using real touch positions.
    func testFatFingers() {
        var r = RNG(s: 7), ok = 0, total = 0, touchedOK = 0, miss: [String] = []
        for w in Self.common where w.count > 3 {
            for _ in 0..<5 {
                let t = w.utf8.map { c -> Pt in let k = KeyGrid.center(c); return Pt(k.x + 0.33 * gauss(&r), k.y + 0.3 * gauss(&r)) }
                let typed = String(decoding: t.map { p in (97...122).map(UInt8.init).min { KeyGrid.center($0).dist(p) < KeyGrid.center($1).dist(p) }! }, as: UTF8.self)
                total += 1; if typed == w { touchedOK += 1 }
                let f = e.suggest(typed, touches: t).correction ?? typed
                if f.lowercased() == w { ok += 1 } else { miss.append("\(w):\(typed)>\(f)") }
            }
        }
        print("TAPS typed right \(touchedOK * 100 / total)%, after correction \(ok * 100 / total)%", miss.prefix(30))
        XCTAssertGreaterThan(ok * 100 / total, 85)
    }
    func testSpeed() {
        let words = ["becuase", "definately", "keybaord", "th", "somethin", "internationalizaton", "wprk"]
        var worst = 0.0, sum = 0.0
        for _ in 0..<10 { for w in words { let t = Date(); _ = e.suggest(w, previous: "of"); let d = -t.timeIntervalSinceNow * 1000; worst = max(worst, d); sum += d } }
        e.warmUp()
        let path = Engine.resample("something".utf8.map(KeyGrid.center), 60)
        let t = Date(); for _ in 0..<20 { _ = e.glide(path) }
        print(String(format: "SPEED suggest avg %.2f ms worst %.2f ms, swipe %.2f ms", sum / 70, worst, -t.timeIntervalSinceNow * 50))
    }

    func testPosesFit() {
        // screen, width iOS gives a third-party keyboard there
        let duo: [(CGSize, CGFloat, Bool)] = [(CGSize(width: 466, height: 678), 452, false), (CGSize(width: 678, height: 466), 528, false),
            (CGSize(width: 669, height: 951), 655, false), (CGSize(width: 951, height: 669), 801, true),
            (CGSize(width: 393, height: 852), 393, false), (CGSize(width: 852, height: 393), 734, false)]
        for (screen, w, split) in duo { for layer in [Layer.letters, .numbers, .symbols] { for nr in [false, true] { for gl in [false, true] {
            var o = LayoutOptions(); o.layer = layer; o.numberRow = nr; o.showsGlobe = gl
            let l = KeyLayout(width: w, pose: Pose(screen: screen), options: o)
            XCTAssertEqual(l.isSplit, split)
            for (i, k) in l.keys.enumerated() {
                XCTAssertGreaterThanOrEqual(k.frame.minX, 0); XCTAssertLessThanOrEqual(k.frame.maxX, w); XCTAssertLessThanOrEqual(k.frame.maxY, l.size.height)
                XCTAssertGreaterThan(k.frame.width, 28)
                XCTAssertEqual(l.key(at: CGPoint(x: k.frame.midX, y: k.frame.midY)), i, "\(k)")
                for j in l.keys[(i + 1)...] { XCTAssertFalse(k.frame.intersects(j.frame), "\(k) \(j)") }
                if layer == .letters, k.row < 3, k.row >= 0, case .char(let c) = k.kind {
                    XCTAssertLessThan(l.unit(CGPoint(x: k.frame.midX, y: k.frame.midY)).dist(KeyGrid.center(c.utf8.first!)), 0.05, c)
                }
                if split { XCTAssertFalse(k.frame.minX < w / 2 && k.frame.maxX > w / 2, "key on the fold") }
            }
        } } } }
        let l = KeyLayout(width: 801, pose: Pose(screen: CGSize(width: 951, height: 669)), options: LayoutOptions())
        XCTAssertNil(l.key(at: CGPoint(x: 400, y: 30)))
    }
    func testRules() {
        XCTAssertTrue(TypingRules.shouldCapitalize(before: nil, style: .sentences))
        XCTAssertTrue(TypingRules.shouldCapitalize(before: "Hi. ", style: .sentences))
        XCTAssertTrue(TypingRules.shouldCapitalize(before: "He said \"hi.\" ", style: .sentences))
        XCTAssertFalse(TypingRules.shouldCapitalize(before: "Hi.", style: .sentences))
        XCTAssertFalse(TypingRules.shouldCapitalize(before: "hi there ", style: .sentences))
        XCTAssertTrue(TypingRules.shouldCapitalize(before: "a\n", style: .sentences))
        XCTAssertEqual(TypingRules.words(before: "I don't kno").current, "kno")
        XCTAssertEqual(TypingRules.words(before: "I don't kno").previous, "don't")
        XCTAssertNil(TypingRules.words(before: "Hi. the").previous)
        XCTAssertTrue(TypingRules.doubleSpaceMakesPeriod(before: "hi ")); XCTAssertFalse(TypingRules.doubleSpaceMakesPeriod(before: "hi.  "))
    }
    func testGifParsing() {
        let k = GifAPI(provider: .klipy, key: "K")
        XCTAssertEqual(k.url(query: "lets go", type: .gifs, page: 1)?.absoluteString, "https://api.klipy.com/api/v1/K/gifs/search?q=lets%20go&page=1&per_page=24&rating=pg-13")
        let j = #"{"result":true,"data":{"data":[{"id":1,"slug":"cat","title":"Cat","file":{"xs":{"gif":{"url":"https://a/x.gif","width":90,"height":60}},"md":{"gif":{"url":"https://a/m.gif","width":300,"height":200}}}},{"type":"ad"}],"has_next":true}}"#
        let p = k.parse(Data(j.utf8))!
        XCTAssertEqual(p.gifs, [Gif(id: "cat", title: "Cat", preview: URL(string: "https://a/x.gif")!, full: URL(string: "https://a/m.gif")!, aspect: 1.5)]); XCTAssertTrue(p.hasMore)
        let g = #"{"data":[{"id":"z","title":"T","images":{"fixed_width":{"url":"https://g/w.gif","width":"200","height":"100"},"original":{"url":"https://g/o.gif","width":"400","height":"200"}}}],"pagination":{"offset":0,"count":1,"total_count":9}}"#
        let q = GifAPI(provider: .giphy, key: "K").parse(Data(g.utf8))!
        XCTAssertEqual(q.gifs.first?.aspect, 2); XCTAssertEqual(q.gifs.first?.full.absoluteString, "https://g/o.gif"); XCTAssertTrue(q.hasMore)
    }
}
