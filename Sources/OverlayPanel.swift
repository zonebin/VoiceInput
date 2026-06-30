import Cocoa

/// Controller for the floating capsule overlay panel.
/// A refined, Apple-style translucent capsule with waveform visualization and live transcript.
final class OverlayPanelController {

    private var panel: NSPanel?
    private var waveformView: WaveformView?
    private var transcribeLabel: NSTextField?
    private var statusLabel: NSTextField?
    private var containerView: NSVisualEffectView?
    private var shadowView: NSView?

    private var isShown = false
    private var currentRMS: Float = 0.0
    private var dismissCallback: (() -> Void)?

    // ── Layout ──────────────────────────────────────────────
    private let capsuleHeight: CGFloat = 52
    private let capsuleRadius: CGFloat = 26
    private let hPadding: CGFloat = 20
    private let waveformW: CGFloat = 36
    private let waveformH: CGFloat = 28
    private let itemGap: CGFloat = 12
    private let minCapsuleWidth: CGFloat = 160
    private let maxCapsuleWidth: CGFloat = 560

    // ── Colours (all sRGB-safe) ─────────────────────────────
    private let textWhite = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    private let textWhiteDim = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.55)

    // MARK: - Show / Hide

    func show() {
        if panel == nil { createPanel() }
        guard let panel = panel else { return }

        currentRMS = 0.0
        waveformView?.resetAnimation()
        positionPanel()

        let cv = panel.contentView!
        cv.layer?.transform = CATransform3DMakeScale(0.88, 0.88, 1)
        cv.layer?.opacity = 0
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        // Apple-style spring: fast, slight overshoot, quick settle
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.5
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.34, 1.56, 0.64, 1)

            let scale = CASpringAnimation(keyPath: "transform")
            scale.fromValue = CATransform3DMakeScale(0.88, 0.88, 1)
            scale.toValue = CATransform3DIdentity
            scale.damping = 16
            scale.stiffness = 180
            scale.mass = 1
            scale.duration = 0.5
            cv.layer?.add(scale, forKey: "in_scale")
            cv.layer?.transform = CATransform3DIdentity

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.0
            fade.toValue = 1.0
            fade.duration = 0.25
            fade.fillMode = .forwards
            fade.isRemovedOnCompletion = false
            cv.layer?.add(fade, forKey: "in_fade")
            cv.layer?.opacity = 1
        }

        isShown = true
    }

    func hide(completion: (() -> Void)? = nil) {
        guard isShown else { completion?(); return }
        isShown = false

        self.dismissCallback = completion
        guard let panel = panel, let cv = panel.contentView else {
            completion?(); return
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 0.2, 1)

            let scale = CABasicAnimation(keyPath: "transform")
            scale.fromValue = cv.layer?.presentation()?.transform ?? CATransform3DIdentity
            scale.toValue = CATransform3DMakeScale(0.85, 0.85, 1)
            scale.duration = 0.22
            scale.fillMode = .forwards
            scale.isRemovedOnCompletion = false
            cv.layer?.add(scale, forKey: "out_scale")
            cv.layer?.transform = CATransform3DMakeScale(0.85, 0.85, 1)

            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            panel.orderOut(nil)
            self?.dismissCallback?()
            self?.dismissCallback = nil
            self?.transcribeLabel?.stringValue = ""
            self?.statusLabel?.isHidden = true
            self?.transcribeLabel?.isHidden = false
            self?.waveformView?.isHidden = false
            // restore label colour (may have been changed during refining)
            self?.transcribeLabel?.textColor = self?.textWhite
            self?.updatePanelWidth(true)
        })
    }

    // MARK: - Panel Creation

    private func createPanel() {
        let w = minCapsuleWidth
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: w, height: capsuleHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false           // we draw our own richer shadow
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false

        // ── Root content view (clear, layer-backed) ─────────
        let root = NSView(frame: NSRect(x: 0, y: 0, width: w, height: capsuleHeight))
        root.wantsLayer = true
        root.layer?.backgroundColor = .clear

        // ── Soft shadow view (drawn behind the capsule) ─────
        let shadowView = ShadowView(frame: root.bounds,
                                    cornerRadius: capsuleRadius,
                                    blurRadius: 24,
                                    shadowOpacity: 0.35,
                                    yOffset: -2)
        shadowView.autoresizingMask = [.width, .height]
        root.addSubview(shadowView)

        // ── Vibrancy capsule ────────────────────────────────
        let capsule = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: w, height: capsuleHeight))
        capsule.material = .popover          // lighter, more modern than .hudWindow
        capsule.blendingMode = .behindWindow
        capsule.state = .active
        capsule.wantsLayer = true
        capsule.layer?.cornerRadius = capsuleRadius
        capsule.layer?.masksToBounds = true

        // Hairline border for edge definition
        let border = CALayer()
        border.frame = capsule.bounds
        border.cornerRadius = capsuleRadius
        border.borderWidth = 0.5
        border.borderColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.1).cgColor
        border.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        capsule.layer?.addSublayer(border)

        // ── Waveform ────────────────────────────────────────
        let wave = WaveformView(
            frame: NSRect(x: hPadding,
                          y: (capsuleHeight - waveformH) / 2,
                          width: waveformW, height: waveformH))
        wave.wantsLayer = true

        // ── Transcript label ────────────────────────────────
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 14, weight: .regular)
        label.textColor = textWhite
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.usesSingleLineMode = true
        label.isBezeled = false
        label.drawsBackground = false
        label.isEditable = false
        label.isSelectable = false
        label.translatesAutoresizingMaskIntoConstraints = false

        // ── Status label (Refining…) ────────────────────────
        let status = NSTextField(labelWithString: "Refining…")
        status.font = .systemFont(ofSize: 14, weight: .regular)
        status.textColor = textWhiteDim
        status.isHidden = true
        status.translatesAutoresizingMaskIntoConstraints = false

        capsule.addSubview(wave)
        capsule.addSubview(label)
        capsule.addSubview(status)
        root.addSubview(capsule)

        let fixed: CGFloat = hPadding + waveformW + itemGap + hPadding
        let maxLabelW = maxCapsuleWidth - fixed

        NSLayoutConstraint.activate([
            wave.leadingAnchor.constraint(equalTo: capsule.leadingAnchor, constant: hPadding),
            wave.centerYAnchor.constraint(equalTo: capsule.centerYAnchor),
            wave.widthAnchor.constraint(equalToConstant: waveformW),
            wave.heightAnchor.constraint(equalToConstant: waveformH),

            label.leadingAnchor.constraint(equalTo: wave.trailingAnchor, constant: itemGap),
            label.trailingAnchor.constraint(equalTo: capsule.trailingAnchor, constant: -hPadding),
            label.centerYAnchor.constraint(equalTo: capsule.centerYAnchor),
            label.heightAnchor.constraint(equalToConstant: 22),

            status.leadingAnchor.constraint(equalTo: wave.trailingAnchor, constant: itemGap),
            status.trailingAnchor.constraint(equalTo: capsule.trailingAnchor, constant: -hPadding),
            status.centerYAnchor.constraint(equalTo: capsule.centerYAnchor),
            status.heightAnchor.constraint(equalToConstant: 22),
        ])

        panel.contentView = root
        panel.contentView?.wantsLayer = true

        self.panel = panel
        self.waveformView = wave
        self.transcribeLabel = label
        self.statusLabel = status
        self.containerView = capsule
        self.shadowView = shadowView

        updatePanelWidth(true)
    }

    // MARK: - Positioning

    private func positionPanel() {
        guard let panel = panel else { return }
        let screen = NSScreen.main ?? NSScreen.screens.first!
        let sf = screen.visibleFrame
        let pf = panel.frame
        let x = sf.midX - pf.width / 2
        let y = sf.minY + 80
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    // MARK: - Updates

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
        waveformView?.isHidden = true
        updatePanelWidth(false)
    }

    // MARK: - Dynamic Width

    private func updatePanelWidth(_ immediate: Bool) {
        guard let panel = panel,
              let capsule = containerView,
              let label = transcribeLabel,
              let status = statusLabel else { return }

        let activeLabel = status.isHidden ? label : status
        let text = activeLabel.stringValue

        let attrs: [NSAttributedString.Key: Any] = [
            .font: activeLabel.font ?? .systemFont(ofSize: 14, weight: .regular)
        ]
        let tw = ceil((text as NSString).size(withAttributes: attrs).width)

        let fixed: CGFloat = hPadding + waveformW + itemGap + hPadding
        let newW = max(minCapsuleWidth, min(maxCapsuleWidth, tw + fixed))
        let maxLabelW = maxCapsuleWidth - fixed

        if immediate {
            capsule.frame.size.width = newW
            capsule.layer?.sublayers?.forEach { layer in
                if layer.borderWidth > 0 { layer.frame = capsule.bounds }
            }
            // also resize the root view contents
            panel.contentView?.frame.size.width = newW
            panel.contentView?.subviews.forEach { sv in
                if sv is ShadowView {
                    sv.frame.size.width = newW
                } else if let ve = sv as? NSVisualEffectView {
                    ve.frame.size.width = newW
                    ve.layer?.sublayers?.forEach { layer in
                        if layer.borderWidth > 0 { layer.frame = ve.bounds }
                    }
                }
            }
            panel.setContentSize(NSSize(width: newW, height: capsuleHeight))
            label.preferredMaxLayoutWidth = maxLabelW
            status.preferredMaxLayoutWidth = maxLabelW
            positionPanel()
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 0.2, 1)
                capsule.animator().frame.size.width = newW
                panel.animator().setContentSize(NSSize(width: newW, height: capsuleHeight))
            }
            label.preferredMaxLayoutWidth = maxLabelW
            status.preferredMaxLayoutWidth = maxLabelW
            DispatchQueue.main.async { [weak self] in self?.positionPanel() }
        }
    }
}

// MARK: - Shadow View

/// Draws a soft, diffused shadow behind the capsule — richer than NSWindow's default shadow.
final class ShadowView: NSView {
    private let cornerRadius: CGFloat
    private let blurRadius: CGFloat
    private let shadowOpacity: Float
    private let yOffset: CGFloat

    init(frame: NSRect, cornerRadius: CGFloat, blurRadius: CGFloat,
         shadowOpacity: Float, yOffset: CGFloat) {
        self.cornerRadius = cornerRadius
        self.blurRadius = blurRadius
        self.shadowOpacity = shadowOpacity
        self.yOffset = yOffset
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = .clear
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = shadowOpacity
        layer?.shadowRadius = blurRadius
        layer?.shadowOffset = CGSize(width: 0, height: yOffset)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        // Shadow path follows the capsule shape
        let inset = blurRadius
        let r = bounds.insetBy(dx: inset, dy: inset)
        let path = CGMutablePath()
        path.addRoundedRect(in: r, cornerWidth: cornerRadius, cornerHeight: cornerRadius)
        layer?.shadowPath = path
    }
}

// MARK: - Waveform View

/// 7-bar waveform with gradient colour and pill-shaped caps.
final class WaveformView: NSView {
    private let barWeights: [Float] = [0.4, 0.65, 0.85, 1.0, 0.85, 0.65, 0.4]
    private let barCount = 7
    private let barWidth: CGFloat = 3.5
    private let barSpacing: CGFloat = 3
    private let pillRadius: CGFloat = 1.75  // = barWidth / 2 → perfect pill

    private var currentRMS: Float = 0.0
    private var displayRMS: Float = 0.0
    private var barHeights: [CGFloat] = Array(repeating: 3, count: 7)
    private var timer: Timer?

    // Idle = dim grey-blue, active = bright white
    private let idleColor = NSColor(srgbRed: 0.75, green: 0.78, blue: 0.85, alpha: 0.45)
    private let activeColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    func updateRMS(_ rms: Float) { currentRMS = rms }

    func resetAnimation() {
        displayRMS = 0
        currentRMS = 0
        barHeights = Array(repeating: 3, count: barCount)
        needsDisplay = true
    }

    private func tick() {
        displayRMS += (currentRMS - displayRMS) * 0.3

        for i in 0..<barCount {
            let weight = barWeights[i]
            let jitter = Float.random(in: -0.04...0.04)
            let amp = max(0, displayRMS * weight * (1 + jitter))
            barHeights[i] = max(3, CGFloat(amp) * bounds.height)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let totalW = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * barSpacing
        let startX = (bounds.width - totalW) / 2

        let blend = min(1.0, displayRMS * 2.5)
        let color = blendColor(from: idleColor, to: activeColor, t: CGFloat(blend))
        ctx.setFillColor(color.cgColor)

        for (i, h) in barHeights.enumerated() {
            let x = startX + CGFloat(i) * (barWidth + barSpacing)
            let y = (bounds.height - h) / 2
            let rect = NSRect(x: x, y: y, width: barWidth, height: h)
            let path = NSBezierPath(roundedRect: rect, xRadius: pillRadius, yRadius: pillRadius)
            path.fill()
        }
    }

    private func blendColor(from c1: NSColor, to c2: NSColor, t: CGFloat) -> NSColor {
        let s1 = c1.usingColorSpace(.sRGB) ?? NSColor.white
        let s2 = c2.usingColorSpace(.sRGB) ?? NSColor.white
        let r = s1.redComponent + (s2.redComponent - s1.redComponent) * t
        let g = s1.greenComponent + (s2.greenComponent - s1.greenComponent) * t
        let b = s1.blueComponent + (s2.blueComponent - s1.blueComponent) * t
        let a = s1.alphaComponent + (s2.alphaComponent - s1.alphaComponent) * t
        return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    deinit { timer?.invalidate() }
}
