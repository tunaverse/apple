import Foundation
import Observation

/// The Tunas the user has saved, and the one shown last.
@Observable
final class Instances {
    enum Choice: Equatable {
        case local
        case remote(URL)
    }

    private(set) var saved: [URL]
    var current: Choice? {
        didSet { defaults.set(current.map(Self.text), forKey: "current") }
    }
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = (defaults.stringArray(forKey: "instances") ?? []).compactMap(URL.init(string:))
        current = defaults.string(forKey: "current").flatMap { $0 == "local" ? .local : URL(string: $0).map(Choice.remote) }
    }

    func open(_ url: URL) {
        if !saved.contains(url) { save(saved + [url]) }
        current = .remote(url)
    }

    func remove(_ url: URL) {
        save(saved.filter { $0 != url })
        if current == .remote(url) { current = nil }
    }

    func holds(host: String, port: Int) -> Bool {
        saved.contains { $0.host() == host && ($0.port ?? 0) == port }
    }

    private func save(_ urls: [URL]) {
        saved = urls
        defaults.set(urls.map(\.absoluteString), forKey: "instances")
    }

    private static func text(_ choice: Choice) -> String {
        switch choice {
        case .local: "local"
        case .remote(let url): url.absoluteString
        }
    }

    static func url(typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // A Tuna on this computer is served without TLS.
        let local = text.wholeMatch(of: /(localhost|127\.0\.0\.1|\[::1\])([:\/].*)?/) != nil
        guard var parts = URLComponents(string: text.contains("://") ? text : "\(local ? "http" : "https")://\(text)"),
              ["http", "https"].contains(parts.scheme), let host = parts.host, !host.isEmpty else { return nil }
        if parts.path.isEmpty { parts.path = "/" }
        return parts.url
    }
}
