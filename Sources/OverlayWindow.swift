import Cocoa

// MARK: - OverlayWindow
/// A borderless, click-through window that sits above all other windows.
class OverlayWindow: NSWindow {

    var dimOpacity: CGFloat = 0.75 {
        didSet { overlayView?.dimOpacity = dimOpacity }
    }
    private(set) var overlayView: OverlayView?

    init(screen: NSScreen) {
        super.init(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )

        // Window configuration
        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 1)
        self.isOpaque = false
        self.backgroundColor = .clear
        self.ignoresMouseEvents = true
        self.hasShadow = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        self.isReleasedWhenClosed = false
        self.animationBehavior = .none

        // Blur underlay: wrap NSVisualEffectView in a plain container so the
        // CAShapeLayer mask is applied to the container's layer — setting mask
        // directly on NSVisualEffectView's layer is ignored by AppKit.
        let blurView = NSVisualEffectView(frame: screen.frame)
        blurView.material = .underWindowBackground   // lightest available material
        blurView.blendingMode = .behindWindow
        blurView.state = .active
        blurView.alphaValue = 0.4                    // keep blur very subtle
        blurView.autoresizingMask = [.width, .height]

        let blurContainer = NSView(frame: screen.frame)
        blurContainer.wantsLayer = true
        blurContainer.autoresizingMask = [.width, .height]
        blurContainer.addSubview(blurView)

        // The mask is updated each frame by OverlayView to match the dim path
        let blurMask = CAShapeLayer()
        blurMask.fillRule = .evenOdd
        blurContainer.layer?.mask = blurMask

        let view = OverlayView(frame: screen.frame)
        view.dimOpacity = dimOpacity
        view.blurMaskLayer = blurMask
        view.autoresizingMask = [.width, .height]
        overlayView = view

        let container = NSView(frame: screen.frame)
        container.wantsLayer = true
        container.autoresizingMask = [.width, .height]
        container.addSubview(blurContainer)
        container.addSubview(view)
        self.contentView = container
    }
}

// MARK: - OverlayView
/// Draws the dim overlay with a cutout for the focused window.
class OverlayView: NSView {

    var focusedWindowFrame: CGRect = .zero {
        didSet { if oldValue != focusedWindowFrame { needsDisplay = true } }
    }
    var screenFrame: CGRect = .zero
    var dimOpacity: CGFloat = 0.75 {
        didSet { if oldValue != dimOpacity { needsDisplay = true } }
    }
    /// Kept in sync with the dim path so blur covers the same region.
    weak var blurMaskLayer: CAShapeLayer?

    // Track the displayed frame for smooth animation
    private var displayedFrame: CGRect = .zero
    private var animationTimer: Timer?
    private var targetFrame: CGRect = .zero

    override var isFlipped: Bool { false }
    override var isOpaque: Bool { false }
    override var wantsUpdateLayer: Bool { false }

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.wantsLayer = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ctx.saveGState()

        // Animate toward the target frame
        let target = focusedWindowFrame
        let hasWindow = target != .zero

        // Smooth lerp
        if hasWindow {
            if displayedFrame == .zero {
                displayedFrame = target
            } else {
                let t: CGFloat = 0.35
                displayedFrame = CGRect(
                    x: displayedFrame.minX + (target.minX - displayedFrame.minX) * t,
                    y: displayedFrame.minY + (target.minY - displayedFrame.minY) * t,
                    width: displayedFrame.width + (target.width - displayedFrame.width) * t,
                    height: displayedFrame.height + (target.height - displayedFrame.height) * t
                )
            }
        } else {
            displayedFrame = .zero
        }

        // Build path: full screen minus the focused window cutout
        let fullPath = CGMutablePath()
        fullPath.addRect(bounds)

        if hasWindow && displayedFrame != .zero {
            // Convert window frame (global AppKit coords) to local view coords
            let localCutout = CGRect(
                x: displayedFrame.minX - screenFrame.minX,
                y: displayedFrame.minY - screenFrame.minY,
                width: displayedFrame.width,
                height: displayedFrame.height
            )
            // Add a small padding so window borders are fully visible
            let padded = localCutout.insetBy(dx: -2, dy: -2)
            fullPath.addRect(padded)
        }

        // Even-odd fill punches the cutout hole
        ctx.addPath(fullPath)
        ctx.setFillColor(NSColor.black.withAlphaComponent(dimOpacity).cgColor)
        ctx.fillPath(using: .evenOdd)

        // Keep the blur mask in sync (same even-odd path, no animation needed on the layer)
        if let mask = blurMaskLayer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            mask.path = fullPath
            CATransaction.commit()
        }

        // If still animating, request another redraw
        if hasWindow && displayedFrame != target {
            DispatchQueue.main.async { [weak self] in
                self?.needsDisplay = true
            }
        }

        ctx.restoreGState()
    }
}
