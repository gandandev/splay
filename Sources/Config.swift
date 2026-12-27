import Foundation
import os

/// Where the stack sits on the screen.
nonisolated enum Corner: String, Codable, Sendable {
    case bottomRight = "bottom-right"
    case topRight = "top-right"
}

/// What `~/Documents/Splay/config.json` says. Written with the defaults on the first launch.
nonisolated struct Config: Codable, Sendable {
    var position = Corner.bottomRight
    var showDockIcon = false

    init() {}

    /// Anything left out keeps its default, so files from older versions still work.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        position = try values.decodeIfPresent(Corner.self, forKey: .position) ?? position
        showDockIcon = try values.decodeIfPresent(Bool.self, forKey: .showDockIcon) ?? showDockIcon
    }

    private static let log = Logger(subsystem: "com.supersquare.splay", category: "config")

    static var url: URL {
        URL.documentsDirectory.appending(path: "Splay/config.json")
    }

    /// Runs off the main thread, because macOS may hold the first access until the user allows it.
    /// A file that is already there is never written to, even when it cannot be read.
    @concurrent
    static func load() async -> Config {
        let url = Self.url
        do {
            if !FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try (encoder.encode(Config()) + Data("\n".utf8)).write(to: url, options: .withoutOverwriting)
            }
            return try JSONDecoder().decode(Config.self, from: Data(contentsOf: url))
        } catch {
            log.error("Using the defaults, config.json failed: \(error, privacy: .public)")
            return Config()
        }
    }
}
