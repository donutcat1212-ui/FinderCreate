import AppKit
import ApplicationServices

private final class AddressPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command, let edit = firstResponder as? NSTextView {
            let letters = ["a", "c", "v", "x"]
            let typed = event.charactersIgnoringModifiers?.lowercased() ?? ""
            // Non-Latin input sources can return a Cyrillic character for the standard editing shortcuts.
            let key = letters.contains(typed) ? typed : [0: "a", 8: "c", 9: "v", 7: "x"][event.keyCode]
            switch key {
            case "a": edit.selectAll(nil)
            case "c": edit.copy(nil)
            case "v": edit.paste(nil)
            case "x": edit.cut(nil)
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class PathEditor: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    private let field = NSTextField()
    private let panel = AddressPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var monitor: Any?
    private var observer: AXObserver?
    private var windowID: CGWindowID?
    private var base: URL?
    private var generation = 0
    private var owner: AXUIElement?

    override init() {
        super.init()
        panel.delegate = self
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.transient, .fullScreenAuxiliary, .moveToActiveSpace]
        field.font = .systemFont(ofSize: 13)
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.lineBreakMode = .byClipping
        field.cell?.usesSingleLineMode = true
        (field.cell as? NSTextFieldCell)?.isScrollable = true
        field.focusRingType = .none
        field.setAccessibilityLabel(String(localized: "Finder Path"))
        field.delegate = self
        panel.contentView = field
    }

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in self?.click(e) }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(appChanged(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    @objc private func spaceChanged() { close() }
    @objc private func appChanged(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app?.bundleIdentifier != "com.apple.finder" && app?.processIdentifier != getpid() { close() }
    }

    private func click(_ event: NSEvent) {
        close()
        guard event.type == .leftMouseDown, let cg = event.cgEvent,
              let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { return }
        // Global NSEvent monitors can report the observer as the target. Use the AX hit below.
        let point = cg.location
        var hit: AXUIElement?
        let system = AXUIElementCreateSystemWide()
        AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit)
        guard let hit else { return }
        var pid: pid_t = 0
        AXUIElementGetPid(hit, &pid)
        guard pid == finder.processIdentifier else { return }
        let bar: AXUIElement
        if attribute(hit, kAXRoleAttribute) as? String == kAXListRole { bar = hit }
        else if let parent = attribute(hit, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() { bar = parent as! AXUIElement }
        else { return }
        guard attribute(bar, kAXRoleAttribute) as? String == kAXListRole,
              attribute(bar, kAXOrientationAttribute) as? String == kAXHorizontalOrientationValue,
              let rect = screenRect(bar), rect.height <= 45, rect.contains(point),
              let raw = attribute(bar, kAXWindowAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID(),
              let crumbs = attribute(bar, kAXChildrenAttribute) as? [AXUIElement],
              let last = crumbs.last, attribute(last, kAXURLAttribute) != nil else { return }
        let wnd = raw as! AXUIElement
        guard let bounds = screenRect(wnd), rect.minY > bounds.midY else { return }
        // Earlier segments retain Finder's click and context menu even when labels are compressed.
        if let segment = crumbs.first(where: { screenRect($0)?.contains(point) == true }),
           !(CFEqual(segment, last) && event.modifierFlags.contains(.option)) { return }
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        guard let row = windows.first(where: { w in
            guard w[kCGWindowOwnerPID as String] as? Int32 == pid, w[kCGWindowLayer as String] as? Int == 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { return false }
            return abs(r.minX - bounds.minX) <= 1 && abs(r.minY - bounds.minY) <= 1 && abs(r.width - bounds.width) <= 1 && abs(r.height - bounds.height) <= 1
        }), let id = row[kCGWindowNumber as String] as? CGWindowID else { return }
        let serial = generation
        owner = wnd
        windowID = id
        observe(wnd, finder: finder.processIdentifier)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                // URLs are percent-encoded, so even paths containing a newline survive the two-line reply.
                let reply = try FinderActions.run("""
                tell application "Finder"
                    set w to Finder window id ((item 1 of argv) as integer)
                    if id of front Finder window is not id of w then error (item 2 of argv)
                    set folderURL to URL of target of w
                    set picked to selection
                    if (count of picked) is 1 then return folderURL & linefeed & (URL of item 1 of picked)
                    return folderURL
                end tell
                """, [String(id), String(localized: "The active Finder window changed.")])
                let urls = reply.components(separatedBy: "\n").compactMap(URL.init(string:))
                guard let folder = urls.first, let shown = urls.last, folder.isFileURL, shown.isFileURL else { return }
                DispatchQueue.main.async {
                    guard self.generation == serial, screenRect(wnd) == bounds, let top = NSScreen.screens.first?.frame.maxY else { return }
                    self.base = folder
                    self.field.stringValue = shown.path
                    self.field.toolTip = nil
                    self.field.textColor = .labelColor
                    self.panel.setFrame(NSRect(x: rect.minX + 2, y: top - rect.maxY + 2,
                                               width: rect.width - 4, height: rect.height - 4), display: true)
                    self.panel.makeKeyAndOrderFront(nil)
                    self.panel.makeFirstResponder(self.field)
                    self.field.selectText(nil)
                }
            } catch { DispatchQueue.main.async { if self.generation == serial { self.close(); NSApp.presentError(error) } } }
        }
    }

    private func observe(_ window: AXUIElement, finder: pid_t) {
        var ob: AXObserver?
        guard AXObserverCreate(finder, { _, _, _, ctx in
            if let ctx { Unmanaged<PathEditor>.fromOpaque(ctx).takeUnretainedValue().close() }
        }, &ob) == .success, let ob else { return }
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        for n in [kAXMovedNotification, kAXResizedNotification, kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification, kAXTitleChangedNotification] {
            AXObserverAddNotification(ob, window, n as CFString, ctx)
        }
        AXObserverAddNotification(ob, AXUIElementCreateApplication(finder), kAXFocusedWindowChangedNotification as CFString, ctx)
        observer = ob
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(ob), .commonModes)
    }

    private func close() {
        generation += 1
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        observer = nil
        owner = nil
        base = nil
        windowID = nil
        if panel.isVisible { panel.orderOut(nil) }
    }

    func windowDidResignKey(_ notification: Notification) { if panel.isVisible { close() } }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(NSResponder.cancelOperation(_:)) { close(); return true }
        guard command == #selector(NSResponder.insertNewline(_:)), let base, let id = windowID else { return false }
        let text = (field.stringValue as NSString).expandingTildeInPath
        let dest = URL(fileURLWithPath: text, relativeTo: base).standardizedFileURL
        var directory: ObjCBool = false
        guard !text.isEmpty, FileManager.default.fileExists(atPath: dest.path, isDirectory: &directory) else {
            field.textColor = .systemRed
            field.toolTip = String(localized: "This file or folder doesn’t exist.")
            NSSound.beep()
            return true
        }
        close()
        let folder = directory.boolValue ? dest : dest.deletingLastPathComponent()
        let selected = directory.boolValue ? "" : dest.path
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                _ = try FinderActions.run("""
                set folderRef to POSIX file (item 2 of argv) as alias
                tell application "Finder"
                    set w to Finder window id ((item 1 of argv) as integer)
                    set index of w to 1
                    set target of w to folderRef
                    if (item 3 of argv) is not "" then select (POSIX file (item 3 of argv) as alias)
                    activate
                end tell
                """, [String(id), folder.path, selected])
            } catch { DispatchQueue.main.async { NSApp.presentError(error) } }
        }
        return true
    }

    func controlTextDidChange(_ obj: Notification) { field.textColor = .labelColor; field.toolTip = nil }
}
