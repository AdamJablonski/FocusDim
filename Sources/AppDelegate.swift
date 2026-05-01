import Cocoa
import ApplicationServices
import Carbon.HIToolbox

class AppDelegate: NSObject, NSApplicationDelegate {

    // MARK: - Configuration
    // Toggle hotkey: read from UserDefaults key "hotkey" (format: "opt+cmd+d").
    // Override via: defaults write com.focusdim.app hotkey "ctrl+cmd+d"
    // Supported modifiers: cmd, ctrl, shift, opt/alt.
    static let defaultHotkey = "opt+cmd+d"
    var isEnabled: Bool      = true    // whether dimming is active on launch
    var dimOpacity: CGFloat  = 0.75   // dim darkness (0 = clear, 1 = black)

    // MARK: - Properties
    var overlayWindows: [NSScreen: OverlayWindow] = [:]
    var statusItem: NSStatusItem?
    var trackingTimer: Timer?
    var hotKeyRef: EventHotKeyRef?

    var hotkeyString: String {
        UserDefaults.standard.string(forKey: "hotkey") ?? AppDelegate.defaultHotkey
    }

    /// Parse a string like "ctrl+cmd+d" into (keyCode, carbonModifiers, NSEventModifierFlags, displayKey).
    func parseHotkey(_ s: String) -> (UInt32, UInt32, NSEvent.ModifierFlags, String)? {
        let parts = s.lowercased().split(separator: "+").map(String.init)
        guard let keyStr = parts.last, keyStr.count == 1, let scalar = keyStr.unicodeScalars.first else { return nil }
        let modTokens = parts.dropLast()

        var carbon: UInt32 = 0
        var ns: NSEvent.ModifierFlags = []
        for token in modTokens {
            switch token {
            case "cmd", "command":  carbon |= UInt32(cmdKey);     ns.insert(.command)
            case "ctrl", "control": carbon |= UInt32(controlKey); ns.insert(.control)
            case "shift":            carbon |= UInt32(shiftKey);   ns.insert(.shift)
            case "opt", "alt", "option": carbon |= UInt32(optionKey); ns.insert(.option)
            default: return nil
            }
        }

        // Map letter to ANSI key code
        let ansiMap: [Character: UInt32] = [
            "a":0,"s":1,"d":2,"f":3,"h":4,"g":5,"z":6,"x":7,"c":8,"v":9,
            "b":11,"q":12,"w":13,"e":14,"r":15,"y":16,"t":17,"1":18,"2":19,
            "3":20,"4":21,"6":22,"5":23,"=":24,"9":25,"7":26,"-":27,"8":28,
            "0":29,"]":30,"o":31,"u":32,"[":33,"i":34,"p":35,"l":37,"j":38,
            "'":39,"k":40,";":41,"\\":42,",":43,"/":44,"n":45,"m":46,".":47
        ]
        guard let keyCode = ansiMap[Character(String(scalar))] else { return nil }
        return (keyCode, carbon, ns, keyStr.uppercased())
    }

    // MARK: - Lifecycle
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupGlobalHotkey()
        setupStatusBarMenu()
        setupOverlayWindows()
        startTracking()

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
        if let ref = hotKeyRef { UnregisterEventHotKey(ref) }
    }

    // MARK: - Global Hotkey (Carbon HIToolbox)
    func setupGlobalHotkey() {
        guard let (keyCode, carbonMods, _, _) = parseHotkey(hotkeyString) else {
            NSLog("FocusDim: invalid hotkey string '%@', using default", hotkeyString)
            return
        }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { (_, _, userData) -> OSStatus in
                guard let ptr = userData else { return OSStatus(eventNotHandledErr) }
                let delegate = Unmanaged<AppDelegate>.fromOpaque(ptr).takeUnretainedValue()
                DispatchQueue.main.async { delegate.toggleEnabled() }
                return noErr
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            nil
        )
        let hotkeyID = EventHotKeyID(signature: OSType(0x4644494D), id: UInt32(1))
        RegisterEventHotKey(keyCode, carbonMods, hotkeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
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
            if isEnabled { win.orderFrontRegardless() }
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
            guard let view = overlayWin.overlayView else { continue }
            view.screenFrame = screen.frame
            view.focusedWindowFrame = focusedFrame
            view.needsDisplay = true
        }
    }

    func getFocusedWindowFrame() -> CGRect {
        // Use CGWindowListCopyWindowInfo instead of NSWorkspace/AX so that
        // transient changes in "frontmostApplication" (e.g. when a Carbon
        // hotkey fires and briefly activates this process) never affect the result.
        // Windows are returned in front-to-back Z-order; the first normal-layer
        // window that doesn't belong to FocusDim is the focused window.
        let myPID = Int32(ProcessInfo.processInfo.processIdentifier)
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return .zero }

        for info in list {
            guard
                let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                let pid   = info[kCGWindowOwnerPID as String] as? Int32, pid != myPID,
                let bounds = info[kCGWindowBounds as String] as? [String: CGFloat]
            else { continue }

            let x = bounds["X"] ?? 0
            let y = bounds["Y"] ?? 0
            let w = bounds["Width"] ?? 0
            let h = bounds["Height"] ?? 0
            guard w > 100 && h > 100 else { continue } // skip tiny panels/popovers

            // CGWindowListCopyWindowInfo uses Quartz coords (top-left origin).
            // Convert to AppKit coords (bottom-left origin).
            let screenH = NSScreen.screens.first?.frame.height ?? 0
            return CGRect(x: x, y: screenH - y - h, width: w, height: h)
        }
        return .zero
    }

    // MARK: - Status Bar
    func setupStatusBarMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem?.button else { return }

        button.image = NSImage(systemSymbolName: "rectangle.inset.filled", accessibilityDescription: "FocusDim")
        button.image?.isTemplate = true

        let menu = NSMenu()

        // Toggle — label shows current hotkey
        let hotkeyDisplay: String
        let hotkeyEquiv: String
        var hotkeyNSMods: NSEvent.ModifierFlags = []
        if let (_, _, nsMods, key) = parseHotkey(hotkeyString) {
            hotkeyNSMods = nsMods
            hotkeyEquiv = key.lowercased()
            let modStr = hotkeyString.lowercased()
                .split(separator: "+").dropLast()
                .map { t -> String in
                    switch t {
                    case "cmd", "command": return "⌘"
                    case "ctrl", "control": return "⌃"
                    case "shift": return "⇧"
                    case "opt", "alt", "option": return "⌥"
                    default: return String(t)
                    }
                }.joined() + key
            hotkeyDisplay = hotkeyString  // shown in tooltip / accessibility
            _ = hotkeyDisplay
            let toggleItem = NSMenuItem(title: "Enable FocusDim  (\(modStr))", action: #selector(toggleEnabled), keyEquivalent: hotkeyEquiv)
            toggleItem.keyEquivalentModifierMask = hotkeyNSMods
            toggleItem.state = isEnabled ? .on : .off
            toggleItem.tag = 1
            menu.addItem(toggleItem)
        } else {
            let toggleItem = NSMenuItem(title: "Enable FocusDim", action: #selector(toggleEnabled), keyEquivalent: "")
            toggleItem.state = isEnabled ? .on : .off
            toggleItem.tag = 1
            menu.addItem(toggleItem)
        }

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
            overlayWindows.values.forEach { $0.orderFrontRegardless() }
            updateOverlay()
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
            win.overlayView?.dimOpacity = val
            win.overlayView?.needsDisplay = true
        }

        // Update checkmarks
        sender.menu?.items.forEach { $0.state = .off }
        sender.state = .on
    }
}
