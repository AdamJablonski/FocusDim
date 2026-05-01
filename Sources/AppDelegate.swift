import Cocoa
import ApplicationServices

class AppDelegate: NSObject, NSApplicationDelegate {

    // MARK: - Properties
    var overlayWindows: [NSScreen: OverlayWindow] = [:]
    var statusItem: NSStatusItem?
    var trackingTimer: Timer?
    var isEnabled: Bool = true
    var dimOpacity: CGFloat = 0.30

    // MARK: - Lifecycle
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        requestAccessibilityPermissions()
        setupStatusBarMenu()
        setupOverlayWindows()

        if AXIsProcessTrusted() {
            startTracking()
        } else {
            waitForAccessibilityPermission()
        }

        // React to screen configuration changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        trackingTimer?.invalidate()
        overlayWindows.values.forEach { $0.orderOut(nil) }
    }

    // MARK: - Accessibility
    func requestAccessibilityPermissions() {
        let opts = [kAXTrustedCheckOptionPrompt.takeRetainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(opts)
    }

    func waitForAccessibilityPermission() {
        Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            if AXIsProcessTrusted() {
                timer.invalidate()
                self?.startTracking()
            }
        }
    }

    // MARK: - Screen Management
    @objc func screensChanged() {
        overlayWindows.values.forEach { $0.orderOut(nil) }
        overlayWindows.removeAll()
        setupOverlayWindows()
    }

    func setupOverlayWindows() {
        for screen in NSScreen.screens {
            let win = OverlayWindow(screen: screen)
            win.dimOpacity = dimOpacity
            if isEnabled { win.orderFront(nil) }
            overlayWindows[screen] = win
        }
    }

    // MARK: - Tracking
    func startTracking() {
        updateOverlay()
        trackingTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.updateOverlay()
        }
    }

    func updateOverlay() {
        guard isEnabled else { return }

        let focusedFrame = getFocusedWindowFrame()

        for (screen, overlayWin) in overlayWindows {
            guard let view = overlayWin.contentView as? OverlayView else { continue }
            view.screenFrame = screen.frame
            view.focusedWindowFrame = focusedFrame
            view.needsDisplay = true
        }
    }

    func getFocusedWindowFrame() -> CGRect {
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return .zero }

        // Don't dim when FocusDim itself is focused
        if frontApp.bundleIdentifier == Bundle.main.bundleIdentifier { return .zero }

        let pid = frontApp.processIdentifier
        let axApp = AXUIElementCreateApplication(pid)

        var focusedWindowRef: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            axApp,
            kAXFocusedWindowAttribute as CFString,
            &focusedWindowRef
        )
        guard result == .success, let axWindow = focusedWindowRef else { return .zero }

        var positionRef: CFTypeRef?
        var sizeRef: CFTypeRef?

        AXUIElementCopyAttributeValue(axWindow as! AXUIElement, kAXPositionAttribute as CFString, &positionRef)
        AXUIElementCopyAttributeValue(axWindow as! AXUIElement, kAXSizeAttribute as CFString, &sizeRef)

        guard let posVal = positionRef, let sizeVal = sizeRef else { return .zero }

        var origin = CGPoint.zero
        var size = CGSize.zero

        // AXValue uses top-left screen origin (Quartz coordinates)
        AXValueGetValue(posVal as! AXValue, AXValueType.cgPoint, &origin)
        AXValueGetValue(sizeVal as! AXValue, AXValueType.cgSize, &size)

        // Convert from Quartz top-left origin to AppKit bottom-left origin
        let primaryScreenHeight = NSScreen.screens.first?.frame.height ?? 0
        let cocoaY = primaryScreenHeight - origin.y - size.height

        return CGRect(x: origin.x, y: cocoaY, width: size.width, height: size.height)
    }

    // MARK: - Status Bar
    func setupStatusBarMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem?.button else { return }

        button.image = NSImage(systemSymbolName: "rectangle.inset.filled", accessibilityDescription: "FocusDim")
        button.image?.isTemplate = true

        let menu = NSMenu()

        // Toggle
        let toggleItem = NSMenuItem(title: "Enable FocusDim", action: #selector(toggleEnabled), keyEquivalent: "d")
        toggleItem.keyEquivalentModifierMask = [.command, .shift]
        toggleItem.state = isEnabled ? .on : .off
        toggleItem.tag = 1
        menu.addItem(toggleItem)

        menu.addItem(.separator())

        // Opacity submenu
        let opacityItem = NSMenuItem(title: "Dim Intensity", action: nil, keyEquivalent: "")
        let opacityMenu = NSMenu()
        for (label, val) in [("Light (40%)", 0.4), ("Medium (60%)", 0.6), ("Strong (75%)", 0.75), ("Max (90%)", 0.9)] as [(String, CGFloat)] {
            let item = NSMenuItem(title: label, action: #selector(setOpacity(_:)), keyEquivalent: "")
            item.representedObject = val
            item.state = abs(val - dimOpacity) < 0.01 ? .on : .off
            opacityMenu.addItem(item)
        }
        opacityItem.submenu = opacityMenu
        menu.addItem(opacityItem)

        menu.addItem(.separator())

        // About
        let aboutItem = NSMenuItem(title: "FocusDim 1.0", action: nil, keyEquivalent: "")
        aboutItem.isEnabled = false
        menu.addItem(aboutItem)

        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem?.menu = menu
    }

    @objc func toggleEnabled() {
        isEnabled.toggle()

        if isEnabled {
            overlayWindows.values.forEach { $0.orderFront(nil) }
        } else {
            overlayWindows.values.forEach { $0.orderOut(nil) }
        }

        // Update menu item
        statusItem?.menu?.item(withTag: 1)?.state = isEnabled ? .on : .off
    }

    @objc func setOpacity(_ sender: NSMenuItem) {
        guard let val = sender.representedObject as? CGFloat else { return }
        dimOpacity = val

        overlayWindows.values.forEach { win in
            win.dimOpacity = val
            (win.contentView as? OverlayView)?.dimOpacity = val
            win.contentView?.needsDisplay = true
        }

        // Update checkmarks
        sender.menu?.items.forEach { $0.state = .off }
        sender.state = .on
    }
}
