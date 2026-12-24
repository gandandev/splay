import AppKit
import AVFoundation
import ImageIO

final class ShotItem: Identifiable {
    let id = UUID()
    let url: URL
    let isVideo: Bool
    let createdAt: Date
    var thumbnail: NSImage

    init(url: URL, isVideo: Bool, thumbnail: NSImage) {
        self.url = url
        self.isVideo = isVideo
        self.createdAt = Date()
        self.thumbnail = thumbnail
    }

    static func loadThumbnail(for url: URL, isVideo: Bool) -> NSImage? {
        if isVideo {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 480, height: 360)
            let time = CMTime(seconds: 0.1, preferredTimescale: 600)
            let sem = DispatchSemaphore(value: 0)
            var result: NSImage?
            generator.generateCGImageAsynchronously(for: time) { cg, _, _ in
                if let cg {
                    result = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                }
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 2.0)
            return result ?? NSWorkspace.shared.icon(forFile: url.path)
        } else {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                return NSImage(contentsOf: url)
            }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 520,
                kCGImageSourceShouldCacheImmediately: true
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }
            return NSImage(contentsOf: url)
        }
    }
}
