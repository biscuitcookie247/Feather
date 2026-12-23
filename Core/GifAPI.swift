import Foundation

public enum GifProvider: String, CaseIterable { case klipy = "KLIPY", giphy = "GIPHY" }
public enum GifType: String, CaseIterable { case gifs = "GIFs", stickers = "Stickers" }

public struct Gif: Equatable, Codable {
    public let id: String, title: String
    public let preview: URL
    /// The one that gets sent.
    public let full: URL
    public let aspect: Double
}

public struct GifPage: Equatable { public let gifs: [Gif]; public let hasMore: Bool }

public struct GifAPI {
    public let provider: GifProvider, key: String
    public init(provider: GifProvider, key: String) { self.provider = provider; self.key = key }
    static let perPage = 24

    /// Empty query means trending. Pages start at 1.
    public func url(query: String, type: GifType, page: Int) -> URL? {
        var c = URLComponents()
        c.scheme = "https"
        let q = query.trimmingCharacters(in: .whitespaces), t = type.rawValue.lowercased()
        let end = q.isEmpty ? "trending" : "search"
        var items: [URLQueryItem] = q.isEmpty ? [] : [.init(name: "q", value: q)]
        switch provider {
        case .klipy:
            c.host = "api.klipy.com"; c.path = "/api/v1/\(key)/\(t)/\(end)"
            items += [.init(name: "page", value: "\(page)"), .init(name: "per_page", value: "\(GifAPI.perPage)"), .init(name: "rating", value: "pg-13")]
        case .giphy:
            c.host = "api.giphy.com"; c.path = "/v1/\(t)/\(end)"
            items += [.init(name: "api_key", value: key), .init(name: "limit", value: "\(GifAPI.perPage)"),
                      .init(name: "offset", value: "\((page - 1) * GifAPI.perPage)"), .init(name: "rating", value: "pg-13")]
        }
        c.queryItems = items
        return c.url
    }

    public func parse(_ data: Data) -> GifPage? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? Double(v as? String ?? "") ?? 0 }
        func pick(_ d: [String: Any], _ names: [String]) -> (URL, Double)? {
            for n in names {
                var m = d[n] as? [String: Any]
                if provider == .klipy { m = m?["gif"] as? [String: Any] }
                if let m, let s = m["url"] as? String, !s.isEmpty, let u = URL(string: s) {
                    let w = num(m["width"]), h = num(m["height"])
                    return (u, w > 0 && h > 0 ? w / h : 1)
                }
            }
            return nil
        }
        let list: [[String: Any]], more: Bool
        switch provider {
        case .klipy:
            guard let d = root["data"] as? [String: Any], let l = d["data"] as? [[String: Any]] else { return nil }
            list = l; more = d["has_next"] as? Bool ?? false
        case .giphy:
            guard let l = root["data"] as? [[String: Any]] else { return nil }
            list = l
            let p = root["pagination"] as? [String: Any]
            more = num(p?["offset"]) + num(p?["count"]) < num(p?["total_count"])
        }
        let gifs = list.compactMap { e -> Gif? in
            guard let files = e[provider == .klipy ? "file" : "images"] as? [String: Any] else { return nil }
            let small = provider == .klipy ? ["xs", "sm", "md", "hd"] : ["fixed_width_downsampled", "fixed_width", "original"]
            let large = provider == .klipy ? ["md", "hd", "sm"] : ["downsized_medium", "downsized", "original"]
            guard let p = pick(files, small), let f = pick(files, large) else { return nil }
            let id = e["slug"] as? String ?? e["id"].map { "\($0)" } ?? f.0.absoluteString
            return Gif(id: id, title: e["title"] as? String ?? "", preview: p.0, full: f.0, aspect: p.1)
        }
        return GifPage(gifs: gifs, hasMore: more)
    }
}
