import Foundation

/// Owns the typing engine and keeps it on its own queue, off the main thread.
final class Brain: @unchecked Sendable {
    private let queue = DispatchQueue(label: "feather.engine", qos: .userInitiated)
    private var engine: Engine?

    func load(_ learned: Learned, ready: @escaping () -> Void) {
        queue.async { [self] in
            guard let u = Bundle.main.url(forResource: "lexicon", withExtension: "bin"), let lex = Lexicon(url: u) else { return }
            let e = Engine(lexicon: lex)
            e.learned = learned
            engine = e
            DispatchQueue.main.async(execute: ready)
        }
        queue.async { [self] in engine?.warmUp() }
    }
    func suggest(_ word: String, _ touches: [Pt], _ previous: String?, done: @escaping (Suggestions) -> Void) {
        queue.async { [self] in
            guard let s = engine?.suggest(word, touches: touches, previous: previous) else { return }
            DispatchQueue.main.async { done(s) }
        }
    }
    func suggestNow(_ word: String, _ touches: [Pt], _ previous: String?) -> Suggestions {
        queue.sync { engine?.suggest(word, touches: touches, previous: previous) ?? Suggestions() }
    }
    func glide(_ path: [Pt], _ previous: String?) -> [String] { queue.sync { engine?.glide(path, previous: previous) ?? [] } }
    func learn(_ word: String, after previous: String?, force: Bool) { queue.async { [self] in engine?.learn(word, after: previous, force: force) } }
    func forget() { queue.async { [self] in engine?.learned = Learned() } }
    var learned: Learned? { queue.sync { engine?.learned } }
}
