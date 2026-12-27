import AppKit
import AVFoundation
import CoreAudio
import os

/// The Trash from the Dock. It comes up from below the screen when something is
/// thrown away, catches it and goes back down.
final class TrashBin {
    static let side: CGFloat = 74

    /// Tactile paper crumple and bin-landing sounds with CoreAudio latency compensation
    /// and off-main-thread Bluetooth pre-warming so AirPods never clip, lag, or hitch the UI.
    enum Sound {
        static var isMuted = false

        private static let engine = SoundEngine()

        /// Wakes Bluetooth output (e.g. AirPods A2DP) asynchronously off the main thread.
        static func warmUp() {
            guard !isMuted else { return }
            engine.warmUp()
        }

        static func playCrumple(index: Int = 0) {
            guard !isMuted else { return }
            engine.playCrumple(index: index)
        }

        static func playLand() {
            guard !isMuted else { return }
            engine.playLand()
        }

        /// Instant cached output latency of the default audio device (updated off the main thread).
        static func outputLatency() -> TimeInterval {
            engine.cachedOutputLatency
        }
    }

    private nonisolated final class SoundEngine: @unchecked Sendable {
        private let queue = DispatchQueue(label: "com.supersquare.splay.sound", qos: .userInteractive)
        private let latencyLock = OSAllocatedUnfairLock(initialState: TimeInterval(0))
        private let audioEngine = AVAudioEngine()
        private let nodes: [AVAudioPlayerNode] = (0..<6).map { _ in AVAudioPlayerNode() }
        private var cursor = 0
        private var isLoaded = false
        private var isConfigured = false
        private var idleWork: DispatchWorkItem?
        private var configObserver: NSObjectProtocol?
        private var crumples: [AVAudioPCMBuffer] = []
        private var land: AVAudioPCMBuffer?

        var cachedOutputLatency: TimeInterval {
            latencyLock.withLock { $0 }
        }

        init() {
            configObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: audioEngine,
                queue: nil
            ) { [weak self] _ in
                guard let engine = self else { return }
                engine.queue.async {
                    engine.handleConfigChange()
                }
            }
            queue.async { [weak self] in
                self?.refreshLatency()
                self?.loadBuffersIfNeeded()
            }
        }

        func warmUp() {
            queue.async { [weak self] in
                guard let self else { return }
                self.refreshLatency()
                self.loadBuffersIfNeeded()
                let format = self.crumples.first?.format ?? self.land?.format
                _ = self.ensureReady(format: format)
            }
        }

        func playCrumple(index: Int) {
            queue.async { [weak self] in
                guard let self else { return }
                self.loadBuffersIfNeeded()
                guard !self.crumples.isEmpty else { return }
                self.play(self.crumples[abs(index) % self.crumples.count])
            }
        }

        func playLand() {
            queue.async { [weak self] in
                guard let self else { return }
                self.loadBuffersIfNeeded()
                guard let land = self.land else { return }
                self.play(land)
            }
        }

        private var isUIAudioEnabled: Bool {
            let domain = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)
            return (domain?["com.apple.sound.uiaudio.enabled"] as? NSNumber)?.boolValue ?? true
        }

        private var alertVolume: Float {
            let domain = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)
            let v = (domain?["com.apple.sound.beep.volume"] as? NSNumber)?.floatValue ?? 1.0
            return min(1, max(0, v))
        }

        private func loadBuffersIfNeeded() {
            guard !isLoaded else { return }
            isLoaded = true
            let bundled = ["crumple-1", "crumple-2", "crumple-3"].compactMap { loadBundled($0) }
            if !bundled.isEmpty {
                crumples = bundled
            } else {
                let fallback = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/dock/drag to trash.aif"
                crumples = loadFile(fallback).map { [$0] } ?? []
            }
            land = loadBundled("land")
        }

        private func loadBundled(_ name: String) -> AVAudioPCMBuffer? {
            guard let url = Bundle.main.url(forResource: name, withExtension: "caf", subdirectory: "Sounds") else {
                return nil
            }
            return loadURL(url)
        }

        private func loadFile(_ path: String) -> AVAudioPCMBuffer? {
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            return loadURL(URL(filePath: path))
        }

        private func loadURL(_ url: URL) -> AVAudioPCMBuffer? {
            guard let file = try? AVAudioFile(forReading: url) else { return nil }
            let frameCount = AVAudioFrameCount(file.length)
            guard frameCount > 0,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frameCount)
            else { return nil }
            do {
                try file.read(into: buffer)
                return buffer
            } catch {
                return nil
            }
        }

        private func handleConfigChange() {
            idleWork?.cancel()
            idleWork = nil
            nodes.forEach { $0.stop() }
            audioEngine.stop()
            refreshLatency()
        }

        private func ensureReady(format: AVAudioFormat?) -> Bool {
            guard isUIAudioEnabled else { return false }
            if !isConfigured {
                let nodeFormat = format ?? AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)
                for node in nodes {
                    audioEngine.attach(node)
                    audioEngine.connect(node, to: audioEngine.mainMixerNode, format: nodeFormat)
                }
                isConfigured = true
            }
            audioEngine.mainMixerNode.outputVolume = alertVolume
            if !audioEngine.isRunning {
                audioEngine.prepare()
                do {
                    try audioEngine.start()
                } catch {
                    return false
                }
            }
            scheduleIdleStop()
            return true
        }

        private func scheduleIdleStop() {
            idleWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.nodes.forEach { $0.stop() }
                self.audioEngine.stop()
            }
            idleWork = work
            queue.asyncAfter(deadline: .now() + 3.0, execute: work)
        }

        private func play(_ buffer: AVAudioPCMBuffer) {
            guard ensureReady(format: buffer.format) else { return }
            let node = nodes[cursor]
            cursor = (cursor + 1) % nodes.count
            node.scheduleBuffer(buffer, at: nil, options: .interrupts)
            if !node.isPlaying { node.play() }
        }

        private func refreshLatency() {
            let measured = Self.queryOutputLatency()
            latencyLock.withLock { $0 = measured }
        }

        private static func queryOutputLatency() -> TimeInterval {
            var devID = AudioDeviceID(0)
            var size = UInt32(MemoryLayout<AudioDeviceID>.size)
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID) == noErr else {
                return 0
            }

            var rate: Float64 = 48_000
            size = UInt32(MemoryLayout<Float64>.size)
            addr.mSelector = kAudioDevicePropertyNominalSampleRate
            AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &rate)
            guard rate > 0 else { return 0 }

            func frames(_ selector: AudioObjectPropertySelector) -> UInt32 {
                var value: UInt32 = 0
                var s = UInt32(MemoryLayout<UInt32>.size)
                var a = AudioObjectPropertyAddress(
                    mSelector: selector,
                    mScope: kAudioDevicePropertyScopeOutput,
                    mElement: kAudioObjectPropertyElementMain
                )
                return AudioObjectGetPropertyData(devID, &a, 0, nil, &s, &value) == noErr ? value : 0
            }

            var streamLatency: UInt32 = 0
            var streamAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            var streamSize: UInt32 = 0
            if AudioObjectGetPropertyDataSize(devID, &streamAddr, 0, nil, &streamSize) == noErr, streamSize > 0 {
                let count = Int(streamSize) / MemoryLayout<AudioStreamID>.size
                var streams = [AudioStreamID](repeating: 0, count: count)
                if AudioObjectGetPropertyData(devID, &streamAddr, 0, nil, &streamSize, &streams) == noErr,
                   let first = streams.first
                {
                    var v: UInt32 = 0
                    var vs = UInt32(MemoryLayout<UInt32>.size)
                    var la = AudioObjectPropertyAddress(
                        mSelector: kAudioStreamPropertyLatency,
                        mScope: kAudioObjectPropertyScopeGlobal,
                        mElement: kAudioObjectPropertyElementMain
                    )
                    if AudioObjectGetPropertyData(first, &la, 0, nil, &vs, &v) == noErr {
                        streamLatency = v
                    }
                }
            }

            let totalFrames = frames(kAudioDevicePropertyLatency)
                + streamLatency
                + frames(kAudioDevicePropertySafetyOffset)
                + frames(kAudioDevicePropertyBufferFrameSize)
            return Double(totalFrames) / rate
        }
    }

    /// Places on the icon, as a share of its size from the top left.
    enum Icon {
        static let rimTop: CGFloat = 0.107
        /// The widest line of the mouth.
        static let mouth: CGFloat = 0.172
        static let base: CGFloat = 0.903
        /// Where the first paper comes to rest.
        static let rest: CGFloat = 0.60

        /// The system's own picture of an empty Trash.
        static func load() -> CGImage? {
            let path = "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/TrashIcon.icns"
            if let source = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil) {
                let images = (0..<CGImageSourceGetCount(source)).lazy
                    .compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil) }
                if let image = images.first(where: { $0.width == 512 }) { return image }
            }
            var frame = CGRect(x: 0, y: 0, width: 512, height: 512)
            return NSImage(named: NSImage.trashEmptyName)?.cgImage(forProposedRect: &frame, context: nil, hints: nil)
        }
    }

    /// The middle of the bin's base while it waits, on the canvas. It is squashed against this line.
    var base: CGPoint
    /// How far below the canvas's origin the screen ends.
    let floor: CGFloat

    /// 0 is just below the edge of the screen, 1 is in place.
    private var rise = Spring(0, precision: 0.0005)
    /// How far a catch has pushed it down, in points.
    private var dip = Spring(0, precision: 0.02)
    private var idle: CGFloat = 0
    private(set) var isPeeking = false
    private var isLeaving = false

    var isSettled: Bool { rise.isSettled && dip.isSettled }

    private static let hold: CGFloat = 0.2

    init(base: CGPoint, floor: CGFloat) {
        self.base = base
        self.floor = floor
    }

    /// Peeks just the mouth and top edge above the bottom edge of the screen while hovering Trash.
    func peek() {
        isPeeking = true
        isLeaving = false
        idle = 0
        let hidden = floor + place(0, Icon.rimTop).y + 6
        // The base waits just above the usable screen's edge. Whatever is left below that is the Dock.
        let dock = floor + base.y - Metrics.edge
        let peekHeight: CGFloat = dock > 20 ? 38 : 22
        let target = hidden > 0 ? min(1, (peekHeight + 6) / hidden) : 0.35
        rise.aim(at: target, response: 0.22, damping: 0.92)
    }

    /// Retreats quietly back below the screen edge when the pointer leaves Trash without clicking.
    func hidePeek() {
        guard isPeeking else { return }
        isPeeking = false
        isLeaving = true
        rise.aim(at: 0, response: 0.22, damping: 1)
    }

    /// Also calls it back while it is on its way out.
    func show() {
        isPeeking = false
        isLeaving = false
        idle = 0
        rise.aim(at: 1, response: 0.24, damping: 1)
    }

    /// Something landed in it and knocks it down gently, then settles back cleanly without oscillating.
    func catchPaper() {
        dip.aim(at: 0, response: 0.22, damping: 0.82)
        dip.velocity = max(dip.velocity, 340 * max(0, 1 - max(0, dip.value) / 16))
    }

    func step(_ dt: CGFloat, isWaiting: Bool) {
        rise.step(dt)
        dip.step(dt)
        guard !isPeeking else { return }
        idle = isWaiting ? 0 : idle + dt
        if idle > Self.hold, !isLeaving {
            isLeaving = true
            rise.aim(at: 0, response: 0.3)
        }
    }

    var isGone: Bool { isLeaving && carry(place(0, Icon.rimTop)).y < -floor }

    /// Squashed, it gets wider as it gets shorter.
    private var scale: CGSize {
        CGSize(width: 1 + dip.value * 0.009, height: 1 - dip.value * 0.014)
    }

    /// How far below its place it is.
    private var drop: CGFloat {
        let hidden = floor + place(0, Icon.rimTop).y + 6
        return (1 - rise.value) * hidden + dip.value
    }

    /// A place on the icon, on the canvas, with the bin at rest.
    func place(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: base.x + (x - 0.5) * Self.side, y: base.y + (Icon.base - y) * Self.side)
    }

    /// Where something in the bin is now, given where it is with the bin at rest.
    func carry(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: base.x + (point.x - base.x) * scale.width, y: base.y + (point.y - base.y) * scale.height - drop
        )
    }

    /// The icon as it is drawn now.
    var frame: CGRect {
        let corner = carry(place(0, 1))
        return CGRect(x: corner.x, y: corner.y, width: Self.side * scale.width, height: Self.side * scale.height)
    }

    /// The room it needs, with the bounce.
    var bounds: CGRect {
        CGRect(
            x: base.x - Self.side * 0.62, y: -floor, width: Self.side * 1.24, height: floor + base.y + Self.side * 1.15
        )
    }
}
