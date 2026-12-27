import AppKit
import Security

/// Keeps Splay current from GitHub Releases without ever showing anything.
/// Every failure is silent: the running version carries on and the next check tries again.
final class Updater {
    /// A newer version, downloaded and verified, waiting next to the app for a quiet moment.
    nonisolated struct Update: Sendable {
        let version: String
        let app: URL
        let folder: URL
    }

    private nonisolated static let feed = URL(string: "https://api.github.com/repos/gandandev/splay/releases/latest")!
    private nonisolated static let asset = "Splay.zip"
    /// Only a build signed with Splay's own certificate is ever installed, wherever the download came from.
    /// build.sh signs with it. Changing it would cut every installed copy off from updates.
    private nonisolated static let signature =
        #"identifier "com.supersquare.splay" and certificate leaf = H"1EADB15C0168B38183EA7897A1BEFAE2663DF7AC""#

    private var loop: Task<Void, Never>?

    /// `install` is called with a verified update. It normally ends the process.
    func start(install: @escaping (Update) async -> Void) {
        // The LaunchAgent brings Splay back after an update. Started any other way, it would stay gone.
        guard loop == nil, ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == Bundle.main.bundleIdentifier,
              let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        else { return }

        loop = Task {
            // Stays out of the way at login. launchd also restarts at once only what has run for a while.
            try? await Task.sleep(for: .seconds(60), tolerance: .seconds(30))
            while !Task.isCancelled {
                if let update = try? await Self.fetch(newerThan: current) {
                    await install(update)
                    try? FileManager.default.removeItem(at: update.folder)
                }
                try? await Task.sleep(for: .seconds(6 * 3600), tolerance: .seconds(1800))
            }
        }
    }

    /// Trades places with the running app in one step, so there is never a moment without one.
    static func swapIn(_ update: Update) -> Bool {
        let swapped = renamex_np(update.app.path, Bundle.main.bundlePath, UInt32(RENAME_SWAP)) == 0
        if swapped { try? FileManager.default.removeItem(at: update.folder) }
        return swapped
    }

    // MARK: - Download

    private nonisolated struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
        }
        let tag_name: String
        let assets: [Asset]
    }

    private nonisolated enum Failure: Error {
        case badResponse, badSignature, wrongVersion, doesNotRun
    }

    private nonisolated static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForResource = 3600
        configuration.allowsExpensiveNetworkAccess = false
        configuration.allowsConstrainedNetworkAccess = false
        return URLSession(configuration: configuration)
    }()

    @concurrent
    private nonisolated static func fetch(newerThan current: String) async throws -> Update? {
        let (data, response) = try await session.data(from: feed)
        try check(response)
        let release = try JSONDecoder().decode(Release.self, from: data)
        let version = String(release.tag_name.trimmingPrefix("v"))
        guard isVersion(version, newerThan: current),
              let asset = release.assets.first(where: { $0.name == asset }) else { return nil }

        let (archive, download) = try await session.download(from: asset.browser_download_url)
        defer { try? FileManager.default.removeItem(at: archive) }
        try check(download)

        // On the same volume as the app, which the swap needs.
        let folder = try FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: Bundle.main.bundleURL, create: true
        )
        do {
            guard try await run("/usr/bin/ditto", ["-x", "-k", archive.path, folder.path]) else {
                throw Failure.badResponse
            }
            let app = folder.appending(path: "Splay.app")
            try await verify(app, version: version)
            return Update(version: version, app: app, folder: folder)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    private nonisolated static func check(_ response: URLResponse) throws {
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw Failure.badResponse }
    }

    private nonisolated static func isVersion(_ a: String, newerThan b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedDescending
    }

    // MARK: - Checks

    @concurrent
    private nonisolated static func verify(_ app: URL, version: String) async throws {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(signature as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
        else { throw Failure.badSignature }

        // A mislabeled release would otherwise install itself again and again.
        guard let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")),
              info["CFBundleShortVersionString"] as? String == version else { throw Failure.wrongVersion }

        // Proves that this Mac can load it. A version that cannot start could never replace itself.
        guard try await run(app.appending(path: "Contents/MacOS/Splay").path, [Self.selfCheck]) else {
            throw Failure.doesNotRun
        }
    }

    nonisolated static let selfCheck = "--self-check"

    private nonisolated static func run(_ path: String, _ arguments: [String]) async throws -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = {
                continuation.resume(returning: $0.terminationReason == .exit && $0.terminationStatus == 0)
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}

/// What the old version leaves for the new one, so the restart loses nothing.
struct Handoff: Codable {
    /// Files already seen in each folder. Anything else arrived during the restart.
    var knownFiles: [String: Set<String>]
    var lastStack: [Shot]

    struct Shot: Codable {
        let url: URL
        let isVideo: Bool
    }

    private static let key = "SplayHandoff"

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
        // The process is about to end, so this cannot wait for the usual delayed write.
        UserDefaults.standard.synchronize()
    }

    static func take() -> Handoff? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        UserDefaults.standard.removeObject(forKey: key)
        return try? JSONDecoder().decode(Handoff.self, from: data)
    }
}
