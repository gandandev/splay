import AppKit

/// Time left before the stack leaves. A single timer fires at the end; nothing ticks in between.
final class Countdown {
    /// Zero means the stack stays until dismissed.
    var duration: TimeInterval = 15
    var onFinish: (() -> Void)?

    private var elapsed: TimeInterval = 0
    private var startedAt: CFTimeInterval?
    private var timer: Timer?

    var isRunning: Bool { startedAt != nil }
    var isEndless: Bool { duration <= 0 }
    var remaining: TimeInterval { max(0, duration - currentElapsed) }
    var progress: CGFloat { isEndless ? 0 : min(1, currentElapsed / duration) }

    private var currentElapsed: TimeInterval {
        elapsed + (startedAt.map { CACurrentMediaTime() - $0 } ?? 0)
    }

    func reset() {
        pause()
        elapsed = 0
    }

    func pause() {
        elapsed = currentElapsed
        startedAt = nil
        timer?.invalidate()
        timer = nil
    }

    /// Leaves at least a moment on the clock, so the stack never vanishes under a departing pointer.
    func resume() {
        guard startedAt == nil, !isEndless else { return }
        elapsed = max(0, min(elapsed, duration - 2))
        startedAt = CACurrentMediaTime()
        let timer = Timer(timeInterval: remaining, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pause()
                self?.onFinish?()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
