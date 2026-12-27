import Foundation

/// Reports new screenshots and screen recordings in one folder.
/// Runs on its own queue so a slow folder never stalls the interface.
actor DirectoryWatcher {
    typealias Handler = @MainActor (URL, _ isVideo: Bool) -> Void

    nonisolated let directory: URL
    private let onNewShot: Handler
    private let queue = DispatchSerialQueue(label: "com.supersquare.splay.watcher", qos: .userInitiated)
    private var source: (any DispatchSourceFileSystemObject)?
    private var knownFiles: Set<String> = []
    private var pendingFiles: Set<String> = []

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "tiff", "tif", "gif"
    ]
    static let videoExtensions: Set<String> = ["mov", "mp4"]
    /// Screen recordings do not carry `kMDItemIsScreenCapture`, so we match macOS's localized prefixes.
    private static let recordingPrefixes = [
        "screen recording", "화면 기록", "画面収録",
        "屏幕录制", "螢幕錄影", "bildschirmaufnahme",
        "enregistrement de l’écran", "enregistrement de l'écran",
        "grabación de pantalla"
    ]

    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    init(directory: URL, onNewShot: @escaping Handler) {
        self.directory = directory
        self.onNewShot = onNewShot
    }

    /// Every file dealt with so far, or nil before the folder is being watched.
    var reportedFiles: Set<String>? { source == nil ? nil : knownFiles }

    /// With `knownFiles` from before a restart, anything that arrived in between is reported right away.
    func start(knownFiles handedOver: Set<String>? = nil) {
        guard source == nil else { return }
        knownFiles = handedOver ?? Set(contents() ?? [])

        let descriptor = open(directory.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .rename, .extend], queue: queue
        )
        source.setEventHandler { [weak self] in
            self?.assumeIsolated { $0.scan() }
        }
        source.setCancelHandler { close(descriptor) }
        source.activate()
        self.source = source
        if handedOver != nil { scan() }
    }

    func stop() {
        source?.cancel()
        source = nil
    }

    private func contents() -> [String]? {
        try? FileManager.default.contentsOfDirectory(atPath: directory.path)
    }

    private func scan() {
        guard source != nil, let entries = contents() else { return }
        let current = Set(entries)
        // Forget deleted files, so a name that comes back counts as new.
        knownFiles.formIntersection(current)

        for name in current.subtracting(knownFiles).subtracting(pendingFiles) {
            // screencapture writes a hidden file first, then renames it.
            if name.hasPrefix(".") { continue }

            let url = directory.appending(path: name)
            let ext = url.pathExtension.lowercased()
            let isVideo = Self.videoExtensions.contains(ext)
            let isImage = !isVideo && Self.imageExtensions.contains(ext)
            guard isVideo || isImage, isRecent(url), !isQuarantined(url) else {
                knownFiles.insert(name)
                continue
            }
            if isVideo, !isScreenCapture(url, isVideo: true) {
                knownFiles.insert(name)
                continue
            }
            pendingFiles.insert(name)
            Task { await self.reportWhenWritten(url, name: name, isVideo: isVideo) }
        }
    }

    private func isQuarantined(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) >= 0
    }

    private func isScreenCapture(_ url: URL, isVideo: Bool) -> Bool {
        // Downloads and AirDrop files carry a quarantine attribute; local captures never do.
        if isQuarantined(url) { return false }
        if getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0 { return true }
        guard isVideo else { return false }

        let name = url.lastPathComponent.lowercased()
        if Self.recordingPrefixes.contains(where: { name.hasPrefix($0) }) { return true }
        if let custom = customCapturePrefix(), name.hasPrefix(custom) { return true }
        return false
    }

    private func customCapturePrefix() -> String? {
        guard let raw = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "name") else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Old screenshots moved into the folder are not new shots.
    private func isRecent(_ url: URL) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        guard let modified = attributes?[.modificationDate] as? Date else { return true }
        return Date.now.timeIntervalSince(modified) <= 30
    }

    /// Waits until the file stops growing and (for images) macOS finishes writing its capture metadata.
    private func reportWhenWritten(_ url: URL, name: String, isVideo: Bool) async {
        var lastSize = -1
        var stableTicks = 0
        let requiredStableTicks = isVideo ? 2 : 1
        // `mdwrite` sets `kMDItemIsScreenCapture` asynchronously over XPC after `screencapture`
        // renames the file visible, which can take ~1s+ when the Mac is busy.
        let maxChecks = isVideo ? 100 : 50
        for _ in 0..<maxChecks {
            try? await Task.sleep(for: .milliseconds(100))
            guard source != nil else {
                pendingFiles.remove(name)
                return
            }
            if isQuarantined(url) {
                pendingFiles.remove(name)
                knownFiles.insert(name)
                return
            }
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            guard let size = (attributes?[.size] as? NSNumber)?.intValue else {
                pendingFiles.remove(name)
                return
            }
            if size > 0, size == lastSize {
                stableTicks += 1
            } else {
                stableTicks = 0
            }
            lastSize = size
            if stableTicks >= requiredStableTicks, isScreenCapture(url, isVideo: isVideo) {
                break
            }
        }
        pendingFiles.remove(name)
        knownFiles.insert(name)
        guard source != nil, lastSize > 0, isScreenCapture(url, isVideo: isVideo) else { return }
        await onNewShot(url, isVideo)
    }
}
