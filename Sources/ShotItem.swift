import AppKit
import AVFoundation
import ImageIO

final class ShotItem: Identifiable {
    let id = UUID()
    let url: URL
    let isVideo: Bool
    let thumbnail: CGImage
    /// The count sits on the top of the picture and takes its ink from there.
    let topAppearance: NSAppearance?
    let overallAppearance: NSAppearance?

    init(url: URL, isVideo: Bool, thumbnail: CGImage) {
        self.url = url
        self.isVideo = isVideo
        self.thumbnail = thumbnail

        var bands = [UInt8](repeating: 255, count: 4)
        bands.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: 1, height: 4, bitsPerComponent: 8, bytesPerRow: 1,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
            context?.interpolationQuality = .high
            context?.draw(thumbnail, in: CGRect(x: 0, y: 0, width: 1, height: 4))
        }
        func appearance(for luminance: Int) -> NSAppearance? {
            NSAppearance(named: luminance > 115 ? .aqua : .darkAqua)
        }
        topAppearance = appearance(for: Int(bands[0]))
        overallAppearance = appearance(for: bands.reduce(0) { $0 + Int($1) } / bands.count)
    }

    var name: String { url.deletingPathExtension().lastPathComponent }
    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }
    var pixelSize: CGSize { CGSize(width: thumbnail.width, height: thumbnail.height) }

    /// The thumbnail cropped to `size` with rounded corners, for drag images and menus.
    func image(size: CGSize, cornerRadius: CGFloat) -> NSImage {
        let thumbnail = thumbnail
        let pixels = pixelSize
        return NSImage(size: size, flipped: false) { bounds in
            NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius).addClip()
            let scale = max(bounds.width / pixels.width, bounds.height / pixels.height)
            let fill = CGSize(width: pixels.width * scale, height: pixels.height * scale)
            let origin = CGPoint(x: bounds.midX - fill.width / 2, y: bounds.midY - fill.height / 2)
            NSGraphicsContext.current?.imageInterpolation = .high
            NSGraphicsContext.current?.cgContext.draw(thumbnail, in: CGRect(origin: origin, size: fill))
            return true
        }
    }

    /// PNG files pass through untouched; anything else is converted.
    func pngData() -> Data? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if url.pathExtension.lowercased() == "png" { return data }
        return NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
    }

    static func load(url: URL, isVideo: Bool) async -> ShotItem? {
        let thumbnail = isVideo ? await videoThumbnail(url) : await imageThumbnail(url)
        let fallback = NSWorkspace.shared.icon(forFile: url.path)
        guard let image = thumbnail ?? fallback.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        return ShotItem(url: url, isVideo: isVideo, thumbnail: image)
    }

    private static func videoThumbnail(_ url: URL) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        return try? await generator.image(at: CMTime(seconds: 0.1, preferredTimescale: 600)).image
    }

    @concurrent
    private static func imageThumbnail(_ url: URL) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 640,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
