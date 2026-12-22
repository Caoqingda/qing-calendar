import Cocoa
import SwiftUI
import Combine
import Carbon.HIToolbox

final class StatusHoverTrackerView: NSView {
    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    private var trackingArea: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Let all left/right clicks pass straight through to NSStatusBarButton
        return nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onMouseEntered?()
    }

    override func mouseExited(with event: NSEvent) {
        onMouseExited?()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var settingsWindow: NSWindow?
    private var statusTimer: Timer?
    private var cancellables = Set<AnyCancellable>()
    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyHandlerRef: EventHandlerRef?
    private var outsideClickMonitor: Any?
    private var globalMouseMoveMonitor: Any?
    private var hoverOpenWorkItem: DispatchWorkItem?
    private var hoverWatchTimer: Timer?
    private var mouseOutsideSince: TimeInterval?
    private var isMouseOverStatusButton: Bool = false
    private var hoverAutoCloseArmed: Bool = false
    private var lastHoverOpenedAt: TimeInterval = 0
    private var suppressHoverUntilExit: Bool = false
    private var isContextMenuOpen: Bool = false
    private var lastAutoClosedAt: TimeInterval = 0

    private let settings = AppSettings.shared
    private let weather = WeatherService.shared
    private let holidaySync = HolidaySyncService.shared
    private let eventService = CalendarEventService.shared
    private let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    private var lastStatusSignature: String = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupPopover()
        setupStatusItem()
        observeSettings()
        registerGlobalHotKey()
        eventService.requestAccessIfNeeded()
    }

    private func setupPopover() {
        popover = NSPopover()
        popover.contentSize = NSSize(
            width: settings.showWeekNumbers ? 544 : 520,
            height: settings.showSystemEvents ? 448 : 394
        )
        popover.animates = true
        popover.delegate = self
        popover.behavior = .applicationDefined

        let rootView = CalendarPopoverView(
            onOpenSettings: { [weak self] in self?.openSettings() },
            onTogglePin: { [weak self] in self?.syncPopoverBehavior() },
            onClosePopover: { [weak self] in self?.popover.performClose(nil) }
        )
        popover.contentViewController = NSHostingController(rootView: rootView)
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        installStatusHoverTracker(on: button)
        startGlobalMouseMoveMonitor()
        updateStatusItemDisplay()

        statusTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.updateStatusItemDisplay()
        }
        if let timer = statusTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func observeSettings() {
        settings.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.updateStatusItemDisplay()
                    self?.syncPopoverBehavior()
                }
            }
            .store(in: &cancellables)

        weather.$snapshot
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusItemDisplay()
            }
            .store(in: &cancellables)
    }

    private func syncPopoverBehavior() {
        popover.behavior = .applicationDefined
        if settings.pinPopover {
            mouseOutsideSince = nil
        }
        let targetWidth: CGFloat = settings.showWeekNumbers ? 544 : 520
        let targetHeight: CGFloat = settings.showSystemEvents ? 448 : 394
        if popover.contentSize.width != targetWidth || popover.contentSize.height != targetHeight {
            popover.contentSize = NSSize(width: targetWidth, height: targetHeight)
        }
    }

    private func updateStatusItemDisplay() {
        guard let button = statusItem?.button else { return }
        let now = Date()
        let info = ChineseCalendarEngine.shared.dayInfo(for: now)

        var parts: [String] = []
        if settings.showMenuBarDate {
            parts.append("\(info.month)月\(info.day)日")
        }
        if settings.showMenuBarWeekday {
            parts.append(info.shortWeekdayChinese)
        }
        if settings.showMenuBarTime {
            parts.append(timeFormatter.string(from: now))
        }
        if settings.showMenuBarLunar {
            parts.append(info.fullLunarString)
        }
        if settings.showMenuBarWeather, let snap = weather.snapshot {
            parts.append("\(snap.emoji)\(snap.tempC)°")
        }

        let showIcon = settings.showMenuBarIcon || parts.isEmpty
        // Use hair space (\u{200A}) between segments to keep spacing tight without shrinking font size
        let titleText = parts.joined(separator: "\u{200A}")
        let signature = "\(showIcon)|\(titleText)"
        if signature == lastStatusSignature {
            return
        }
        lastStatusSignature = signature

        let desiredPos: NSControl.ImagePosition = showIcon ? (parts.isEmpty ? .imageOnly : .imageLeading) : .noImage
        var iconWidth: CGFloat = 0
        if showIcon {
            let symConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            if let img = NSImage(systemSymbolName: "calendar", accessibilityDescription: "轻万年历")?.withSymbolConfiguration(symConfig) {
                img.isTemplate = true
                button.image = img
                iconWidth = img.size.width
            }
        } else if button.image != nil {
            button.image = nil
        }
        if button.imagePosition != desiredPos {
            button.imagePosition = desiredPos
        }
        button.contentTintColor = nil

        if parts.isEmpty {
            button.attributedTitle = NSAttributedString(string: "")
            let iconOnlyLength = max(22, ceil(iconWidth) + 4)
            if abs(statusItem.length - iconOnlyLength) > 0.5 {
                statusItem.length = iconOnlyLength
            }
            return
        }

        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font
        ]
        let attrTitle = NSAttributedString(string: titleText, attributes: attrs)
        button.attributedTitle = attrTitle

        // macOS ControlCenter already adds ~16pt horizontal outer padding around statusItem.length,
        // so keep statusItem.length tight to the actual icon + text width to minimize outer gaps.
        let textWidth = ceil(attrTitle.size().width)
        let iconGap: CGFloat = showIcon ? (ceil(iconWidth) + 2) : 0
        let compactLength = iconGap + textWidth
        if abs(statusItem.length - compactLength) > 0.5 {
            statusItem.length = compactLength
        }
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        cancelPendingHoverOpen()
        guard let event = NSApp.currentEvent else {
            togglePopover(fromStatusButtonClick: true)
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            togglePopover(fromStatusButtonClick: true)
        }
    }

    func togglePopover(fromStatusButtonClick: Bool = false) {
        guard statusItem?.button != nil else { return }
        if popover.isShown {
            // If popover just opened via hover moments before the user clicked the status item,
            // keep it open and promote it to focused click-opened mode instead of snapping shut.
            if fromStatusButtonClick,
               hoverAutoCloseArmed,
               Date().timeIntervalSinceReferenceDate - lastHoverOpenedAt < 0.55 {
                hoverAutoCloseArmed = false
                mouseOutsideSince = nil
                NSApp.activate(ignoringOtherApps: true)
                popover.contentViewController?.view.window?.makeKey()
                return
            }
            if fromStatusButtonClick {
                suppressHoverUntilExit = true
            }
            popover.performClose(nil)
        } else {
            if Date().timeIntervalSinceReferenceDate - lastAutoClosedAt < 0.22 {
                return
            }
            openPopover(byHover: false)
        }
    }

    private func openPopover(byHover: Bool) {
        guard let button = statusItem?.button, !popover.isShown else { return }
        NotificationCenter.default.post(name: .qingCalendarJumpToToday, object: nil)
        hoverAutoCloseArmed = byHover
        mouseOutsideSince = nil
        if byHover {
            lastHoverOpenedAt = Date().timeIntervalSinceReferenceDate
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if !byHover {
            NSApp.activate(ignoringOtherApps: true)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    // MARK: - Hover-to-Open & Hover-Out-to-Close

    private func installStatusHoverTracker(on button: NSStatusBarButton) {
        let tracker = StatusHoverTrackerView(frame: button.bounds)
        tracker.autoresizingMask = [.width, .height]
        tracker.onMouseEntered = { [weak self] in
            self?.handleStatusButtonMouseEntered()
        }
        tracker.onMouseExited = { [weak self] in
            self?.handleStatusButtonMouseExited()
        }
        button.addSubview(tracker)
    }

    private func startGlobalMouseMoveMonitor() {
        stopGlobalMouseMoveMonitor()
        globalMouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            guard let self, self.settings.hoverToOpen else { return }
            let loc = NSEvent.mouseLocation
            // Fast-path rejection: ignore moves far below any menu bar when popover is closed
            if !self.popover.isShown {
                let nearTopBar = NSScreen.screens.contains { loc.y >= $0.frame.maxY - 42 }
                if !nearTopBar {
                    if self.isMouseOverStatusButton {
                        self.handleStatusButtonMouseExited()
                    }
                    return
                }
            }
            if let btnRect = self.statusButtonScreenRect(), btnRect.contains(loc) {
                if !self.isMouseOverStatusButton {
                    self.handleStatusButtonMouseEntered()
                }
            } else if self.isMouseOverStatusButton {
                self.handleStatusButtonMouseExited()
            }
        }
    }

    private func stopGlobalMouseMoveMonitor() {
        if let monitor = globalMouseMoveMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMoveMonitor = nil
        }
    }

    private func handleStatusButtonMouseEntered() {
        isMouseOverStatusButton = true
        mouseOutsideSince = nil
        guard settings.hoverToOpen, !isContextMenuOpen, !suppressHoverUntilExit, !popover.isShown else {
            return
        }
        cancelPendingHoverOpen()
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.settings.hoverToOpen,
                  !self.isContextMenuOpen,
                  !self.suppressHoverUntilExit,
                  !self.popover.isShown else { return }
            let loc = NSEvent.mouseLocation
            if let rect = self.statusButtonScreenRect(), rect.insetBy(dx: -4, dy: -4).contains(loc) {
                self.openPopover(byHover: true)
            }
        }
        hoverOpenWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
    }

    private func handleStatusButtonMouseExited() {
        isMouseOverStatusButton = false
        suppressHoverUntilExit = false
        cancelPendingHoverOpen()
    }

    private func cancelPendingHoverOpen() {
        hoverOpenWorkItem?.cancel()
        hoverOpenWorkItem = nil
    }

    private func statusButtonScreenRect() -> NSRect? {
        guard let button = statusItem?.button, let btnWin = button.window else { return nil }
        return btnWin.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private func startHoverWatchTimer() {
        stopHoverWatchTimer()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            self?.checkHoverClose()
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverWatchTimer = timer
    }

    private func stopHoverWatchTimer() {
        hoverWatchTimer?.invalidate()
        hoverWatchTimer = nil
        mouseOutsideSince = nil
    }

    private func checkHoverClose() {
        guard popover.isShown else {
            stopHoverWatchTimer()
            return
        }
        // Pinned ("长盯住") or non-hover-opened or context-menu open -> never hover-close
        guard settings.hoverToOpen, hoverAutoCloseArmed, !settings.pinPopover, !isContextMenuOpen else {
            mouseOutsideSince = nil
            return
        }

        let loc = NSEvent.mouseLocation
        if isPointInHoverSafeZone(loc) {
            mouseOutsideSince = nil
            return
        }

        let now = Date().timeIntervalSinceReferenceDate
        if let since = mouseOutsideSince {
            if now - since >= 0.28 {
                popover.performClose(nil)
            }
        } else {
            mouseOutsideSince = now
        }
    }

    private func isPointInHoverSafeZone(_ loc: NSPoint) -> Bool {
        let btnRect = statusButtonScreenRect()
        if let btnRect, btnRect.insetBy(dx: -6, dy: -6).contains(loc) {
            return true
        }

        var popoverWindowFrame: NSRect?
        for win in NSApp.windows where win.isVisible && win !== statusItem?.button?.window && win !== settingsWindow {
            let expanded = win.frame.insetBy(dx: -8, dy: -8)
            if expanded.contains(loc) {
                return true
            }
            if win === popover.contentViewController?.view.window {
                popoverWindowFrame = win.frame
            }
        }

        // Bridge corridor between status bar button and popover top edge so diagonal cursor travel stays open
        if let btnRect, let popFrame = popoverWindowFrame {
            let bridgeMinX = min(btnRect.minX, popFrame.minX) - 6
            let bridgeMaxX = max(btnRect.maxX, popFrame.maxX) + 6
            let bridgeMinY = min(btnRect.minY, popFrame.maxY) - 6
            let bridgeMaxY = max(btnRect.maxY, popFrame.maxY) + 4
            let bridge = NSRect(
                x: bridgeMinX,
                y: bridgeMinY,
                width: max(0, bridgeMaxX - bridgeMinX),
                height: max(0, bridgeMaxY - bridgeMinY)
            )
            if bridge.contains(loc) {
                return true
            }
        }
        return false
    }

    private func startOutsideClickMonitor() {
        stopOutsideClickMonitor()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            guard let self, self.popover.isShown, !self.settings.pinPopover else { return }
            let loc = NSEvent.mouseLocation
            // Ignore clicks inside our own popover / child popovers / settings window
            for win in NSApp.windows where win.isVisible && win !== self.statusItem?.button?.window {
                if win.frame.contains(loc) { return }
            }
            // If user clicked the status bar item itself, let handleStatusItemClick toggle cleanly
            if let button = self.statusItem?.button, let btnWin = button.window {
                let btnRect = btnWin.convertToScreen(button.convert(button.bounds, to: nil))
                if btnRect.contains(loc) {
                    self.lastAutoClosedAt = Date().timeIntervalSinceReferenceDate
                }
            }
            self.popover.performClose(nil)
        }
    }

    private func stopOutsideClickMonitor() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }

    func popoverDidShow(_ notification: Notification) {
        startOutsideClickMonitor()
        startHoverWatchTimer()
    }

    func popoverDidClose(_ notification: Notification) {
        stopOutsideClickMonitor()
        stopHoverWatchTimer()
        hoverAutoCloseArmed = false
    }

    func applicationDidResignActive(_ notification: Notification) {
        guard popover.isShown, !settings.pinPopover else { return }
        if let button = statusItem?.button, let btnWin = button.window {
            let btnRect = btnWin.convertToScreen(button.convert(button.bounds, to: nil))
            if btnRect.contains(NSEvent.mouseLocation) {
                lastAutoClosedAt = Date().timeIntervalSinceReferenceDate
            }
        }
        popover.performClose(nil)
    }

    private func showContextMenu() {
        isContextMenuOpen = true
        cancelPendingHoverOpen()
        let menu = NSMenu()
        menu.addItem(withTitle: "打开万年历 (⇧⌘P)", action: #selector(menuTogglePopover), keyEquivalent: "")
        menu.addItem(withTitle: "返回今天", action: #selector(menuJumpToday), keyEquivalent: "")
        menu.addItem(withTitle: settings.pinPopover ? "取消固定弹窗" : "固定弹窗（长盯不关闭）", action: #selector(menuTogglePin), keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "偏好设置...", action: #selector(menuOpenSettings), keyEquivalent: ",")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "退出轻万年历", action: #selector(menuQuit), keyEquivalent: "q")

        for item in menu.items {
            item.target = self
        }
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
        isContextMenuOpen = false
    }

    @objc private func menuTogglePopover() { togglePopover() }

    @objc private func menuTogglePin() {
        settings.pinPopover.toggle()
        syncPopoverBehavior()
        if settings.pinPopover && !popover.isShown {
            openPopover(byHover: false)
        }
    }

    @objc private func menuJumpToday() {
        NotificationCenter.default.post(name: .qingCalendarJumpToToday, object: nil)
        if !popover.isShown { togglePopover() }
    }

    @objc private func menuOpenSettings() { openSettings() }

    @objc private func menuQuit() { NSApp.terminate(nil) }

    func openSettings() {
        if popover.isShown && !settings.pinPopover {
            popover.performClose(nil)
        }

        if let win = settingsWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let settingsView = SettingsView(onQuit: { NSApp.terminate(nil) })
        let hosting = NSHostingController(rootView: settingsView)
        let win = NSWindow(contentViewController: hosting)
        win.title = "轻万年历 · 偏好设置"
        win.styleMask = [.titled, .closable]
        win.isReleasedWhenClosed = false
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.settingsWindow = win
    }

    // MARK: - Global Hotkey: Shift + Command + P

    private func registerGlobalHotKey() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { (_, _, userData) -> OSStatus in
                guard let ptr = userData else { return noErr }
                let delegate = Unmanaged<AppDelegate>.fromOpaque(ptr).takeUnretainedValue()
                DispatchQueue.main.async {
                    delegate.togglePopover()
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &hotKeyHandlerRef
        )
        guard status == noErr else { return }

        let hotKeyID = EventHotKeyID(signature: OSType(0x5143414C), id: 1) // 'QCAL'
        RegisterEventHotKey(
            UInt32(kVK_ANSI_P),
            UInt32(cmdKey | shiftKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        cancelPendingHoverOpen()
        stopHoverWatchTimer()
        stopGlobalMouseMoveMonitor()
        stopOutsideClickMonitor()
        if let ref = hotKeyRef { UnregisterEventHotKey(ref) }
        if let h = hotKeyHandlerRef { RemoveEventHandler(h) }
    }
}

@main
struct QingCalendarAppMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
