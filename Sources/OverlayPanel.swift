import Cocoa

/// Controller for the floating capsule overlay panel.
/// Shows a borderless capsule with real-time waveform visualization and transcript text.
final class OverlayPanelController {

    private var panel: NSPanel?
    private var waveformView: WaveformView?
    private var transcribeLabel: NSTextField?
    private var statusLabel: NSTextField?
    private var containerBox: NSView?

    private var isShown = false
    private var currentRMS: Float = 0.0
    private var dismissCallback: (() -> Void)?

    // MARK: - Show / Hide

    func show() {
        if panel == nil {
            createPanel()
        }

        guard let panel = panel else { return }
        currentRMS = 0.0

        // Position at bottom center of the screen
        positionPanel()

        // Animate in
        panel.alphaValue = 0.0
        let contentView = panel.contentView!

        // Start scale at 0.92 for spring entry
        contentView.layer?.transform = CATransform3DMakeScale(0.92, 0.92, 1)
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.35
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.34, 1.56, 0.64, 1) // spring
            panel.animator().alphaValue = 1.0

            let animation = CASpringAnimation(keyPath: "transform")
            animation.fromValue = CATransform3DMakeScale(0.92, 0.92, 1)
            animation.toValue = CATransform3DIdentity
            animation.damping = 18
            animation.stiffness = 200
            animation.mass = 1
            animation.duration = 0.35
            contentView.layer?.add(animation, forKey: "entrance")
            contentView.layer?.transform = CATransform3DIdentity
        }

        isShown = true
    }

    func hide(completion: (() -> Void)? = nil) {
        guard isShown else {
            completion?()
            return
        }
        isShown = false

        self.dismissCallback = completion
        guard let panel = panel, let contentView = panel.contentView else {
            completion?()
            return
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)

            let scaleAnimation = CABasicAnimation(keyPath: "transform")
            scaleAnimation.fromValue = CATransform3DIdentity
            scaleAnimation.toValue = CATransform3DMakeScale(0.85, 0.85, 1)
            scaleAnimation.duration = 0.22
            scaleAnimation.fillMode = .forwards
            scaleAnimation.isRemovedOnCompletion = false
            contentView.layer?.add(scaleAnimation, forKey: "exitScale")

            panel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            panel.orderOut(nil)
            self?.dismissCallback?()
            self?.dismissCallback = nil
            // Reset transcript for next session
            self?.transcribeLabel?.stringValue = ""
            self?.statusLabel?.isHidden = true
            self?.updatePanelWidth(true)
        })
    }

    // MARK: - Panel Creation

    private func createPanel() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 56),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false

        // Container with visual effect
        let containerBox = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 300, height: 56))
        containerBox.material = .hudWindow
        containerBox.blendingMode = .behindWindow
        containerBox.state = .active
        containerBox.wantsLayer = true
        containerBox.layer?.cornerRadius = 28
        containerBox.layer?.masksToBounds = true

        // Waveform view (left side, 44x32)
        let waveformView = WaveformView(frame: NSRect(x: 16, y: 12, width: 44, height: 32))
        waveformView.wantsLayer = true

        // Transcript label (flexible width)
        let transcribeLabel = NSTextField(labelWithString: "")
        transcribeLabel.font = .systemFont(ofSize: 14, weight: .medium)
        transcribeLabel.textColor = .white
        transcribeLabel.lineBreakMode = .byClipping
        transcribeLabel.maximumNumberOfLines = 1
        transcribeLabel.usesSingleLineMode = true
        transcribeLabel.isBezeled = false
        transcribeLabel.drawsBackground = false
        transcribeLabel.isEditable = false
        transcribeLabel.isSelectable = false
        transcribeLabel.translatesAutoresizingMaskIntoConstraints = false

        // Status label (shown during refining)
        let statusLabel = NSTextField(labelWithString: "Refining…")
        statusLabel.font = .systemFont(ofSize: 14, weight: .medium)
        statusLabel.textColor = .white
        statusLabel.isHidden = true
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        containerBox.addSubview(waveformView)
        containerBox.addSubview(transcribeLabel)
        containerBox.addSubview(statusLabel)

        // Layout constraints
        NSLayoutConstraint.activate([
            waveformView.leadingAnchor.constraint(equalTo: containerBox.leadingAnchor, constant: 16),
            waveformView.centerYAnchor.constraint(equalTo: containerBox.centerYAnchor),
            waveformView.widthAnchor.constraint(equalToConstant: 44),
            waveformView.heightAnchor.constraint(equalToConstant: 32),

            transcribeLabel.leadingAnchor.constraint(equalTo: waveformView.trailingAnchor, constant: 12),
            transcribeLabel.centerYAnchor.constraint(equalTo: containerBox.centerYAnchor),
            transcribeLabel.heightAnchor.constraint(equalToConstant: 22),

            statusLabel.leadingAnchor.constraint(equalTo: waveformView.trailingAnchor, constant: 12),
            statusLabel.centerYAnchor.constraint(equalTo: containerBox.centerYAnchor),
            statusLabel.heightAnchor.constraint(equalToConstant: 22),
        ])

        panel.contentView = containerBox
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.cornerRadius = 28

        self.panel = panel
        self.waveformView = waveformView
        self.transcribeLabel = transcribeLabel
        self.statusLabel = statusLabel
        self.containerBox = containerBox

        updatePanelWidth(true)
    }

    // MARK: - Positioning

    private func positionPanel() {
        guard let panel = panel else { return }
        let screen = NSScreen.main ?? NSScreen.screens.first!
        let screenFrame = screen.visibleFrame
        let panelFrame = panel.frame
        let x = screenFrame.midX - panelFrame.width / 2
        let y = screenFrame.minY + 60
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    // MARK: - Update Methods

    func updateRMS(_ rms: Float) {
        currentRMS = rms
        waveformView?.updateRMS(rms)
    }

    func updateTranscript(_ text: String) {
        guard let label = transcribeLabel else { return }
        label.stringValue = text
        updatePanelWidth(false)
    }

    func showRefining() {
        statusLabel?.isHidden = false
        transcribeLabel?.isHidden = true
        updatePanelWidth(false)
    }

    // MARK: - Dynamic Width

    /// Adjust the panel width to fit the transcript text, clamped to 160–560px content area.
    private func updatePanelWidth(_ immediate: Bool) {
        guard let panel = panel,
              let containerBox = containerBox,
              let label = transcribeLabel,
              let statusLabel = statusLabel else { return }

        // Determine which label is visible
        let activeLabel = statusLabel.isHidden ? label : statusLabel
        let text = activeLabel.stringValue

        // Calculate text width
        let attributes: [NSAttributedString.Key: Any] = [
            .font: activeLabel.font ?? NSFont.systemFont(ofSize: 14, weight: .medium)
        ]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let textWidth = ceil(textSize.width)

        // Content area = waveform(44) + gap(12) + text + paddings(16+16)
        let minContentWidth: CGFloat = 160
        let maxContentWidth: CGFloat = 560
        let contentWidth = max(minContentWidth, min(maxContentWidth, textWidth + 44 + 12 + 32))

        let newWidth = contentWidth

        // Update label max width
        let maxLabelWidth = maxContentWidth - 44 - 12 - 32

        if immediate {
            containerBox.frame.size.width = newWidth
            panel.setContentSize(NSSize(width: newWidth, height: 56))
            label.preferredMaxLayoutWidth = maxLabelWidth
            positionPanel()
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                containerBox.animator().frame.size.width = newWidth
                panel.animator().setContentSize(NSSize(width: newWidth, height: 56))
            }
            label.preferredMaxLayoutWidth = maxLabelWidth

            // Reposition to keep centered during animation
            DispatchQueue.main.async { [weak self] in
                self?.positionPanel()
            }
        }
    }
}

// MARK: - Waveform View

/// Drawing view for 5-bar waveform visualization driven by real-time RMS.
final class WaveformView: NSView {

    private let barWeights: [Float] = [0.5, 0.8, 1.0, 0.75, 0.55]
    private let barCount = 5
    private let barWidth: CGFloat = 5
    private let barSpacing: CGFloat = 4
    private let cornerRadius: CGFloat = 2.5

    private var currentRMS: Float = 0.0
    private var displayRMS: Float = 0.0
    private var barHeights: [CGFloat] = [3, 3, 3, 3, 3]
    private var animationTimer: Timer?
    private var jitters: [Float] = [0, 0, 0, 0, 0]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true
        // Start a timer for smooth animation updates
        animationTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    func updateRMS(_ rms: Float) {
        currentRMS = rms
    }

    private func tick() {
        // Smooth display RMS toward current RMS
        displayRMS += (currentRMS - displayRMS) * 0.3

        // Generate jitter
        for i in 0..<barCount {
            jitters[i] = Float.random(in: -0.04...0.04)
        }

        // Compute bar heights
        let maxHeight = self.bounds.height
        for i in 0..<barCount {
            let weight = barWeights[i]
            let jitter = jitters[i]
            let amplitude = max(0, displayRMS * weight * (1 + jitter))
            // Minimum height of 3px, scale up to maxHeight
            let h = max(3, CGFloat(amplitude) * maxHeight)
            barHeights[i] = h
        }

        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        context.clear(dirtyRect)
        context.setFillColor(NSColor.white.withAlphaComponent(0.95).cgColor)

        let totalBarsWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * barSpacing
        let startX = (bounds.width - totalBarsWidth) / 2

        for (i, height) in barHeights.enumerated() {
            let x = startX + CGFloat(i) * (barWidth + barSpacing)
            let y = (bounds.height - height) / 2
            let rect = NSRect(x: x, y: y, width: barWidth, height: height)
            let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
            path.fill()
        }
    }

    deinit {
        animationTimer?.invalidate()
    }
}
