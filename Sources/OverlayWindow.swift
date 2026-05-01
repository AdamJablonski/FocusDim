import Cocoa

// MARK: - Configuration
private let windowCornerRadius: CGFloat  = 16    // cutout corner radius (pts)
private let blurAlpha: CGFloat           = 0.4   // blur layer opacity (0 = none, 1 = full)
private let defaultDimOpacity: CGFloat   = 0.75  // dim darkness (0 = clear, 1 = black)
private let cutoutPadding: CGFloat       = 0.0   // extra space around focused window (pts; negative = expand)
private let animationLerp: CGFloat       = 0.1  // cutout animation speed (0 = instant, 1 = no movement)

// MARK: - OverlayWindow
/// A borderless, click-through window that sits above all other windows.
class OverlayWindow: NSWindow {

    var dimOpacity: CGFloat = defaultDimOpacity {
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

        // Level just below popUpMenuWindow so menus (including our own status bar
        // menu) always render above the overlay. Still above the Dock (~20) and
        // menu bar extras (~25). ignoresMouseEvents keeps everything interactive.
        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)) - 1)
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
        blurView.alphaValue = blurAlpha
        blurView.autoresizingMask = [.width, .height]

        let blurContainer = NSView(frame: screen.frame)
        blurContainer.wantsLayer = true
        blurContainer.autoresizingMask = [.width, .height]
        blurContainer.addSubview(blurView)

        // Mask the blur container with an even-odd CAShapeLayer so blur covers
        // only the dimmed region and is excluded from the focused window cutout.
        // No sublayers — any sublayer added to the mask layer is composited into
        // the mask and would make the cutout area opaque, leaking blur through.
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
    var dimOpacity: CGFloat = defaultDimOpacity {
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
                let t = animationLerp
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
            // Pad slightly so window border is fully visible
            let padded = localCutout.insetBy(dx: -cutoutPadding, dy: -cutoutPadding)
            // Use probed system corner radius for the dim cutout path
            fullPath.addRoundedRect(in: padded, cornerWidth: windowCornerRadius, cornerHeight: windowCornerRadius)
        }

        // Even-odd fill punches the cutout hole
        ctx.addPath(fullPath)
        ctx.setFillColor(NSColor.black.withAlphaComponent(dimOpacity).cgColor)
        ctx.fillPath(using: .evenOdd)

        // Sync the even-odd path mask so blur covers only the dimmed region.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        blurMaskLayer?.path = fullPath
        CATransaction.commit()

        // If still animating, request another redraw
        if hasWindow && displayedFrame != target {
            DispatchQueue.main.async { [weak self] in
                self?.needsDisplay = true
            }
        }

        ctx.restoreGState()
    }
}
