import AppKit
import ApplicationServices

final class CreationMenu: NSObject {
    private let catalog: FormatCatalog
    private var entries: [CatalogRow] = []
    private var formats: [FileTemplate] = []
    private var advanced = false
    private var layoutBounds: NSRect?
    private var maxListHeight: CGFloat = 0
    private var maxListWidth: CGFloat = 0
    private var finderApp: AXUIElement?
    private var finderPID: pid_t = 0
    private let transition = FinderTransition()
    private let anchor: MenuPanel
    private var list: MenuPanel!
    private var observer: AXObserver?
    private var rightClicks: Any?
    private var menuMonitors: [Any] = []
    private var recoverTracking: DispatchWorkItem?
    private var pendingClick: (point: CGPoint, time: TimeInterval)?
    private var clickPoint: CGPoint?
    private var menu: AXUIElement?
    private var location: FinderLocation?
    private var closeList: DispatchWorkItem?

    init(catalog: FormatCatalog) {
        self.catalog = catalog
        let heading = MenuRow(title: String(localized: "Quick Actions"), symbol: "bolt.circle", arrowSymbol: "chevron.right")
        let rowHeight = MenuRow.height + 2 * MenuPanel.padding
        anchor = MenuPanel(frame: NSRect(x: 0, y: 0, width: 202, height: rowHeight), rows: [heading])
        super.init()
        anchor.setAccessibilityLabel(String(localized: "FinderCreate Quick Actions"))
        anchor.acceptsMouseMovedEvents = true
        refreshFormats()
        anchor.display()
    }

    private func refreshFormats() {
        entries = catalog.rows()
        let enabled = entries.filter { $0.group != .hidden }
        maxListHeight = CGFloat(max(1, enabled.count)) * MenuRow.height + 2 * MenuPanel.padding
        let font = NSFont.menuFont(ofSize: 0)
        maxListWidth = max(200, enabled.map { entry -> CGFloat in
            let text = entry.file.title + "." + entry.file.source.pathExtension
            return ceil((text as NSString).size(withAttributes: [.font: font]).width) + 80
        }.max() ?? 200)
        loadFormats()
    }

    private func loadFormats() {
        let base = entries.filter { $0.group == .always }
        let current = (base + (advanced ? entries.filter { $0.group == .option } : [])).map(\.file)
        guard list == nil || current != formats else { return }
        formats = current
        var rows = formats.enumerated().map { index, format -> MenuRow in
            let info = FormatRow(format)
            let row = MenuRow(title: info.title, symbol: info.symbol, suffix: info.suffix)
            row.tag = index
            row.target = self
            row.action = #selector(create(_:))
            return row
        }
        if rows.isEmpty {
            let row = MenuRow(title: String(localized: "Hold ⌥ to show file types"), symbol: "option")
            row.tag = -1
            row.isEnabled = false
            rows = [row]
        }
        list?.hideWithFinder()
        let width = (rows.map(\.idealWidth).max() ?? 250) + 2 * MenuPanel.padding
        list = MenuPanel(frame: NSRect(x: 0, y: 0, width: width, height: CGFloat(rows.count) * MenuRow.height + 2 * MenuPanel.padding), rows: rows)
        list.acceptsMouseMovedEvents = true
        list.display()
    }

    func start() -> Bool {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(finderLaunched(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(finderTerminated(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first,
           !observe(finder) { return false }
        rightClicks = NSEvent.addGlobalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            guard let point = event.cgEvent?.location else { return }
            self?.pendingClick = (point, event.timestamp)
        }
        return rightClicks != nil
    }

    @objc private func finderLaunched(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == "com.apple.finder" else { return }
        _ = observe(app)
    }

    @objc private func finderTerminated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == "com.apple.finder" else { return }
        hide()
        pendingClick = nil
    }

    private func observe(_ finder: NSRunningApplication) -> Bool {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        hide()
        observer = nil
        var newObserver: AXObserver?
        let status = AXObserverCreate(finder.processIdentifier, { _, element, note, context in
            guard let context else { return }
            let preview = Unmanaged<CreationMenu>.fromOpaque(context).takeUnretainedValue()
            preview.finderMenu(element, note as String)
        }, &newObserver)
        guard status == .success, let newObserver else { return false }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXMenuOpenedNotification, kAXMenuClosedNotification] {
            guard AXObserverAddNotification(newObserver, app, name as CFString, context) == .success else { return false }
        }
        finderPID = finder.processIdentifier
        finderApp = app
        observer = newObserver
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(newObserver), .commonModes)
        return true
    }

    private func finderMenu(_ element: AXUIElement, _ notification: String) {
        if notification == kAXMenuClosedNotification {
            guard let menu, CFEqual(element, menu) else { return }
            // WindowServer may have queued a click on the format just before Finder closed.
            if let down = NSApp.nextEvent(matching: .leftMouseDown, until: .distantPast, inMode: .default, dequeue: false),
               down.window === list, let index = list.rowIndex(at: list.convertPoint(toScreen: down.locationInWindow)) {
                create(list.rows[index])
            } else {
                hide(withFinder: true)
            }
            return
        }
        guard let click = pendingClick, ProcessInfo.processInfo.systemUptime - click.time < 2,
              let top = NSScreen.screens.first?.frame.maxY, let rect = backgroundMenuRect(element, near: click.point) else { return }
        let pointer = NSPoint(x: click.point.x, y: top - click.point.y)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) else { return }
        hide()
        pendingClick = nil
        advanced = NSEvent.modifierFlags.contains(.option)
        refreshFormats()
        guard entries.contains(where: { $0.group != .hidden }) else { return }
        menu = element
        let frame = NSRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
        layoutBounds = frame
        showAnchor(by: frame, on: screen)
        transition.attach(to: rect, finder: finderPID, screen: screen, anchor: anchor)
        clickPoint = click.point
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .keyDown, .flagsChanged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] in self?.menuInput($0, top: top) }) {
            menuMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.menuInput(event, top: top)
            return event
        }) { menuMonitors.append(local) }
    }

    private func menuInput(_ event: NSEvent, top: CGFloat) {
        guard let menu, !transition.isClosing else { return }
        switch event.type {
        case .flagsChanged:
            let pressed = event.modifierFlags.contains(.option)
            guard pressed != advanced, let root = layoutBounds, let screen = anchor.screen else { return }
            let wasOpen = list.isVisible && !list.ignoresMouseEvents
            let oldFrame = list.frame
            advanced = pressed
            loadFormats()
            showAnchor(by: root, on: screen, alreadyVisible: true)
            if wasOpen {
                let target = list.frame
                list.showWithFinder()
                if oldFrame != target && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    list.setFrame(oldFrame, display: false)
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.10
                        list.animator().setFrame(target, display: true)
                    }
                }
            }
        case .keyDown:
            if event.keyCode == 53 { beginDismissal() }
            else if event.keyCode == 36 || event.keyCode == 76,
                    let selected = (attribute(menu, kAXSelectedChildrenAttribute) as? [AXUIElement])?.first,
                    isCommand(selected) { beginDismissal() }
        case .mouseMoved:
            if let point = event.cgEvent?.location { track(NSPoint(x: point.x, y: top - point.y)) }
        case .leftMouseDown, .leftMouseUp, .rightMouseDown:
            guard let point = event.cgEvent?.location else { return }
            let screenPoint = NSPoint(x: point.x, y: top - point.y)
            if list.isVisible && list.frame.contains(screenPoint) { return } // Its button owns the click.
            let system = AXUIElementCreateSystemWide()
            var hit: AXUIElement?
            AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit)
            var owner: pid_t = 0
            if let hit { AXUIElementGetPid(hit, &owner) }
            if let hit, owner == finderPID {
                let role = attribute(hit, kAXRoleAttribute) as? String
                if role == kAXMenuRole { return }
                if role == kAXMenuItemRole {
                    if event.type == .leftMouseUp && isCommand(hit) { beginDismissal() }
                    return
                }
            }
            if event.type != .leftMouseUp { beginDismissal() }
        default: break
        }
    }

    private func isCommand(_ item: AXUIElement) -> Bool {
        guard attribute(item, kAXEnabledAttribute) as? Bool == true else { return false }
        return firstChild(item).map { attribute($0, kAXRoleAttribute) as? String != kAXMenuRole } ?? true
    }

    private func beginDismissal() {
        closeList?.cancel()
        transition.close(anchor: anchor, list: list)
        // Some Finder commands keep tracking. A real AX close or a new menu cancels this recovery.
        let recover = DispatchWorkItem { [weak self] in
            guard let self, self.menu != nil, self.transition.isClosing else { return }
            self.transition.cancel()
            self.anchor.showWithFinder()
        }
        recoverTracking = recover
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: recover)
    }

    private func showAnchor(by root: NSRect, on screen: NSScreen, alreadyVisible: Bool = false) {
        let margin: CGFloat = 2, height = MenuRow.height + 2 * MenuPanel.padding
        let visible = screen.visibleFrame
        let y = root.minY - height - margin >= visible.minY ? root.minY - height - margin : root.maxY + margin
        let frame = NSRect(x: root.minX, y: y, width: root.width, height: height)
        let fullHeight = CGFloat(list.rows.count) * MenuRow.height + 2 * MenuPanel.padding
        let size = NSSize(width: min(maxListWidth, visible.width), height: min(fullHeight, visible.height))
        list.resizeForMenu(size)
        let right = frame.maxX + size.width + margin <= visible.maxX
        anchor.rows[0].pointArrow(right: right)
        anchor.setFrame(frame, display: false)
        if !alreadyVisible { anchor.showWithFinder() }
        let x = right ? frame.maxX + margin : frame.minX - size.width - margin
        list.setFrameOrigin(NSPoint(x: min(max(x, visible.minX), visible.maxX - size.width),
                                    y: min(max(frame.maxY, visible.minY + min(maxListHeight, visible.height)), visible.maxY) - size.height))
    }

    private func track(_ point: NSPoint) {
        guard let menu else { return }
        if anchor.frame.contains(point) {
            closeList?.cancel()
            closeList = nil
            anchor.highlight(0)
            list.highlight(nil)
            if !list.isVisible || list.ignoresMouseEvents {
                list.appear()
                if location == nil, let clickPoint, let finderApp {
                    location = FinderLocation(at: clickPoint, menu: menu, finder: finderApp, pid: finderPID)
                    if location == nil { hide() }
                }
            }
        } else if list.isVisible && !list.ignoresMouseEvents && list.frame.contains(point) {
            closeList?.cancel()
            closeList = nil
            list.highlight(list.rowIndex(at: point))
        } else if list.isVisible && !list.ignoresMouseEvents && closeList == nil {
            // Give the pointer time to cross the gap on its way into the submenu.
            let task = DispatchWorkItem { [weak self] in
                self?.list.dismiss()
                self?.anchor.highlight(nil)
                self?.closeList = nil
            }
            closeList = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: task)
        }
    }

    @objc private func create(_ sender: MenuRow) {
        guard let location, menu != nil, formats.indices.contains(sender.tag) else { return }
        let point = clickPoint
        transition.close(anchor: anchor, list: list)
        hide(withFinder: true)
        let format = formats[sender.tag]
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let file = try format.create(in: location.directory())
                DesktopDocumentIcons.shared.created(file)
                if location.placeIcon, let point { DesktopPosition.place(file, at: point) }
                if UserDefaults.standard.bool(forKey: "renameNewFile") {
                    FinderActions.rename(file, desktop: location.windowID == nil, at: point)
                }
            } catch {
                DispatchQueue.main.async {
                    let alert = NSAlert(error: error)
                    alert.messageText = String(localized: "Couldn’t create file")
                    alert.runModal()
                }
            }
        }
    }

    private func hide(withFinder: Bool = false) {
        layoutBounds = nil
        closeList?.cancel()
        closeList = nil
        recoverTracking?.cancel()
        recoverTracking = nil
        menuMonitors.forEach(NSEvent.removeMonitor)
        menuMonitors.removeAll()
        if withFinder {
            transition.close(anchor: anchor, list: list, receivedOnlyEnd: true)
        } else {
            transition.cancel()
            list.hideWithFinder()
            anchor.hideWithFinder()
        }
        location = nil
        menu = nil
        clickPoint = nil
    }
}
