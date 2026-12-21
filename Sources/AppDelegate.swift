import Cocoa
import SwiftUI
import Combine
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var settingsWindow: NSWindow?
    private var statusTimer: Timer?
    private var cancellables = Set<AnyCancellable>()
    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyHandlerRef: EventHandlerRef?
    private var outsideClickMonitor: Any?
    private var lastAutoClosedAt: TimeInterval = 0

    private let settings = AppSettings.shared
    private let weather = WeatherService.shared
    private let holidaySync = HolidaySyncService.shared
    private let eventService = CalendarEventService.shared
    private let larkService = LarkCalendarService.shared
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
        if settings.showLarkEvents {
            larkService.refreshIfStale()
        }
    }

    private func setupPopover() {
        popover = NSPopover()
        popover.contentSize = NSSize(
            width: settings.showWeekNumbers ? 544 : 520,
            height: settings.hasAgendaStrip ? 474 : 394
        )
        popover.animates = true
        popover.delegate = self
        popover.behavior = settings.pinPopover ? .applicationDefined : .transient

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
        popover.behavior = settings.pinPopover ? .applicationDefined : .transient
        let targetWidth: CGFloat = settings.showWeekNumbers ? 544 : 520
        let targetHeight: CGFloat = settings.hasAgendaStrip ? 474 : 394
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
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    func togglePopover() {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            if Date().timeIntervalSinceReferenceDate - lastAutoClosedAt < 0.22 {
                return
            }
            NotificationCenter.default.post(name: .qingCalendarJumpToToday, object: nil)
            if settings.showLarkEvents {
                larkService.refreshIfStale()
            }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
            popover.contentViewController?.view.window?.makeKey()
        }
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
    }

    func popoverDidClose(_ notification: Notification) {
        stopOutsideClickMonitor()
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
        let menu = NSMenu()
        menu.addItem(withTitle: "打开万年历 (⇧⌘P)", action: #selector(menuTogglePopover), keyEquivalent: "")
        menu.addItem(withTitle: "返回今天", action: #selector(menuJumpToday), keyEquivalent: "")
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
    }

    @objc private func menuTogglePopover() { togglePopover() }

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
