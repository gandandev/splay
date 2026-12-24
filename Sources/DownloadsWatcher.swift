import Foundation

final class DownloadsWatcher {
    private let directoryURL: URL
    private let queue = DispatchQueue(label: "com.gandan.shotstack.watcher", qos: .utility)
    private var fileDescriptor: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private var knownFiles = Set<String>()
    private var pendingFiles = Set<String>()
    private var onNewShot: ((URL, Bool) -> Void)?

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "tiff", "tif", "gif"
    ]
    private static let videoExtensions: Set<String> = [
        "mov", "mp4"
    ]
    private static let namePrefixes: [String] = [
        "screenshot",
        "screen recording",
        "screen shot",
        "스크린샷",
        "화면 기록"
    ]

    init(directoryURL: URL, onNewShot: @escaping (URL, Bool) -> Void) {
        self.directoryURL = directoryURL
        self.onNewShot = onNewShot
    }

    deinit {
        stop()
    }

    func start() {
        stop()
        snapshotExisting()

        fileDescriptor = open(directoryURL.path, O_EVTONLY)
        guard fileDescriptor >= 0 else { return }

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fileDescriptor,
            eventMask: [.write, .rename, .extend],
            queue: queue
        )
        src.setEventHandler { [weak self] in
            self?.scanDirectory()
        }
        src.setCancelHandler { [weak self] in
            if let fd = self?.fileDescriptor, fd >= 0 {
                close(fd)
                self?.fileDescriptor = -1
            }
        }
        source = src
        src.resume()
    }

    func stop() {
        source?.cancel()
        source = nil
    }

    private func snapshotExisting() {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: directoryURL.path) else {
            return
        }
        knownFiles = Set(entries)
    }

    private func scanDirectory() {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: directoryURL.path) else {
            return
        }
        let currentSet = Set(entries)
        // Prune deleted files from knownFiles so re-created names still trigger
        knownFiles = knownFiles.intersection(currentSet)

        let added = currentSet.subtracting(knownFiles).subtracting(pendingFiles)
        let now = Date()

        for name in added {
            // Ignore hidden temporary files (macOS screencapture writes .Screenshot... first, then renames)
            if name.hasPrefix(".") { continue }

            let fileURL = directoryURL.appendingPathComponent(name)
            let ext = fileURL.pathExtension.lowercased()
            let isImage = Self.imageExtensions.contains(ext)
            let isVideo = Self.videoExtensions.contains(ext)
            guard isImage || isVideo else {
                knownFiles.insert(name)
                continue
            }

            // Ensure it's a recent file (not an old moved file) unless it explicitly has screen capture xattr
            let isCapture = isScreenCapture(url: fileURL, filename: name)
            guard isCapture else {
                knownFiles.insert(name)
                continue
            }

            if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
               let mdate = attrs[.modificationDate] as? Date,
               now.timeIntervalSince(mdate) > 30 {
                knownFiles.insert(name)
                continue
            }

            pendingFiles.insert(name)
            waitUntilReady(url: fileURL, name: name, isVideo: isVideo, attemptsLeft: 30, lastSize: -1)
        }
    }

    private func isScreenCapture(url: URL, filename: String) -> Bool {
        // 1. Check macOS screencapture extended attribute
        let attrName = "com.apple.metadata:kMDItemIsScreenCapture"
        let size = getxattr(url.path, attrName, nil, 0, 0, 0)
        if size > 0 {
            return true
        }
        // 2. Fallback: filename prefix check (for CLI screencapture or localized names)
        let lower = filename.lowercased()
        for prefix in Self.namePrefixes {
            if lower.hasPrefix(prefix) {
                return true
            }
        }
        return false
    }

    private func waitUntilReady(url: URL, name: String, isVideo: Bool, attemptsLeft: Int, lastSize: Int64) {
        queue.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            guard FileManager.default.fileExists(atPath: url.path) else {
                self.pendingFiles.remove(name)
                return
            }
            let currentSize: Int64 = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0

            if currentSize > 0 && currentSize == lastSize {
                self.pendingFiles.remove(name)
                self.knownFiles.insert(name)
                DispatchQueue.main.async {
                    self.onNewShot?(url, isVideo)
                }
                return
            }

            if attemptsLeft <= 1 {
                self.pendingFiles.remove(name)
                self.knownFiles.insert(name)
                if currentSize > 0 {
                    DispatchQueue.main.async {
                        self.onNewShot?(url, isVideo)
                    }
                }
                return
            }

            self.waitUntilReady(
                url: url,
                name: name,
                isVideo: isVideo,
                attemptsLeft: attemptsLeft - 1,
                lastSize: currentSize
            )
        }
    }
}
