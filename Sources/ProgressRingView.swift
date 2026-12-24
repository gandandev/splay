import AppKit
import QuartzCore

/// Circular countdown/loading ring that fills up smoothly so you know when the stack will dismiss.
/// Hovering over the ring morphs it into a quick dismiss (×) button.
final class ProgressRingView: NSView {
    var onDismissClick: (() -> Void)?

    private let trackLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()
    private let centerLabel = NSTextField(labelWithString: "")
    private var trackingAreaRef: NSTrackingArea?

    private var isHovered = false {
        didSet { updateCenterDisplay() }
    }

    private var currentProgress: CGFloat = 0
    private var currentRemainingSeconds: Int = 15
    private var isPausedState = false
    private var isManualMode = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupLayers()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupLayers() {
        guard let root = layer else { return }
        root.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.78).cgColor
        root.cornerRadius = bounds.width / 2
        root.borderWidth = 0.75
        root.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        trackLayer.fillColor = NSColor.clear.cgColor
        trackLayer.strokeColor = NSColor.white.withAlphaComponent(0.20).cgColor
        trackLayer.lineWidth = 2.6
        root.addSublayer(trackLayer)

        progressLayer.fillColor = NSColor.clear.cgColor
        progressLayer.strokeColor = NSColor.systemCyan.cgColor
        progressLayer.lineWidth = 2.6
        progressLayer.lineCap = .round
        progressLayer.strokeStart = 0
        progressLayer.strokeEnd = 0
        root.addSublayer(progressLayer)

        centerLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .bold)
        centerLabel.textColor = NSColor.white.withAlphaComponent(0.95)
        centerLabel.alignment = .center
        centerLabel.isEditable = false
        centerLabel.isSelectable = false
        centerLabel.isBezeled = false
        centerLabel.drawsBackground = false
        centerLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(centerLabel)

        NSLayoutConstraint.activate([
            centerLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            centerLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 0.5)
        ])

        toolTip = "Click to dismiss (stays saved in Downloads)"
        updatePaths()
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = min(bounds.width, bounds.height) / 2
        updatePaths()
    }

    private func updatePaths() {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = max(1, min(bounds.width, bounds.height) / 2 - 3.2)

        // Start at 12 o'clock (pi/2) and sweep clockwise (clockwise: true in non-flipped CoreGraphics coords)
        let path = CGMutablePath()
        path.addArc(
            center: center,
            radius: radius,
            startAngle: .pi / 2,
            endAngle: .pi / 2 - (.pi * 2),
            clockwise: true
        )
        trackLayer.path = path
        progressLayer.path = path
    }

    func update(progress: CGFloat, remainingSeconds: Int, isPaused: Bool, isManual: Bool) {
        currentProgress = max(0, min(1, progress))
        currentRemainingSeconds = max(0, remainingSeconds)
        isPausedState = isPaused
        isManualMode = isManual

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isManual {
            progressLayer.strokeEnd = 0
            trackLayer.strokeColor = NSColor.white.withAlphaComponent(0.22).cgColor
        } else {
            progressLayer.strokeEnd = currentProgress
            if isPaused {
                progressLayer.strokeColor = NSColor(calibratedRed: 0.45, green: 0.72, blue: 1.0, alpha: 0.95).cgColor
            } else if remainingSeconds <= 3 {
                progressLayer.strokeColor = NSColor(calibratedRed: 1.0, green: 0.42, blue: 0.42, alpha: 1.0).cgColor
            } else if currentProgress >= 0.72 {
                progressLayer.strokeColor = NSColor(calibratedRed: 1.0, green: 0.76, blue: 0.25, alpha: 1.0).cgColor
            } else {
                progressLayer.strokeColor = NSColor(calibratedRed: 0.30, green: 0.80, blue: 1.0, alpha: 1.0).cgColor
            }
        }
        CATransaction.commit()

        updateCenterDisplay()
    }

    private func updateCenterDisplay() {
        if isHovered || isManualMode {
            centerLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
            centerLabel.stringValue = "×"
            layer?.backgroundColor = NSColor(calibratedWhite: isHovered ? 0.22 : 0.08, alpha: 0.88).cgColor
        } else {
            centerLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .bold)
            centerLabel.stringValue = "\(currentRemainingSeconds)"
            layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.78).cgColor
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func mouseDown(with event: NSEvent) {
        onDismissClick?()
    }
}
