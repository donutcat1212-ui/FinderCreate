import AppKit
import ApplicationServices

enum FinderActions {
    // Paths are passed as AppleScript arguments, including quotes, spaces and line breaks.
    static func run(_ body: String, _ arguments: [String]) throws -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "on run argv\n" + body + "\nend run"] + arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        var text = String(decoding: bytes, as: UTF8.self)
        if text.last == "\n" { text.removeLast() }
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "FinderCreate", code: 4, userInfo: [NSLocalizedDescriptionKey:
                text.contains("-1743") ? String(localized: "Allow FinderCreate to control Finder in Automation settings.") : text])
        }
        return text
    }

    static func rename(_ file: URL, desktop: Bool, at click: CGPoint? = nil) {
        DispatchQueue.global(qos: .userInitiated).async {
            if desktop {
                renameDesktopIcon(file, at: click)
                return
            }
            do {
                let response = try run("""
                set a to (POSIX file (item 1 of argv)) as alias
                tell application "Finder"
                    activate
                    reveal a
                    set picked to selection
                    if (count picked) is not 1 then return "no"
                    if (item 1 of picked as alias) is not a then return "no"
                    return "ready"
                end tell
                """, [file.path])
                if response == "ready",
                   let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first,
                   NSWorkspace.shared.frontmostApplication?.processIdentifier == finder.processIdentifier {
                    pressReturn(in: finder)
                }
            } catch { NSLog("FinderCreate: %@", error.localizedDescription) }
        }
    }

    // The desktop is a separate Finder AX group. Finder's AppleScript "select" can
    // reveal its directory in a window, even for an item addressed as "of desktop".
    private static func renameDesktopIcon(_ file: URL, at click: CGPoint?) {
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { return }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        let groups = children(app).filter { role($0) == kAXScrollAreaRole }.flatMap(children)
            .filter { role($0) == kAXGroupRole }
        // Finder receives the filesystem event asynchronously. Retry only this new file.
        for delay in [0, 80, 160, 320, 480] {
            if delay > 0 { Thread.sleep(forTimeInterval: Double(delay) / 1000) }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == finder.processIdentifier else { return }
            for group in groups {
                guard let icon = children(group).first(where: { attribute($0, "AXFilename") as? String == file.lastPathComponent }) else { continue }
                if !isFocused(group, in: app) {
                    // A context menu can leave keyboard focus inside an older Finder window.
                    // Only click a verified desktop target, never a window over the icon.
                    let center = screenRect(icon).map { CGPoint(x: $0.midX, y: $0.midY) }
                    guard let point = [click, center].compactMap({ $0 }).first(where: { point in
                        var hit: AXUIElement?
                        AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit)
                        return hit.map { CFEqual($0, icon) } ?? false
                    }) else { continue }
                    focusDesktopIcon(at: point)
                    guard isFocused(group, in: app) else { continue }
                }
                guard AXUIElementSetAttributeValue(group, kAXSelectedChildrenAttribute as CFString, [icon] as CFArray) == .success,
                      let picked = attribute(group, kAXSelectedChildrenAttribute) as? [AXUIElement],
                      picked.count == 1, CFEqual(picked[0], icon), isFocused(group, in: app),
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == finder.processIdentifier else { return }
                pressReturn(in: finder)
                return
            }
        }
    }

    private static func role(_ element: AXUIElement) -> String? { attribute(element, kAXRoleAttribute) as? String }
    private static func children(_ element: AXUIElement) -> [AXUIElement] { attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] }

    private static func isFocused(_ element: AXUIElement, in app: AXUIElement) -> Bool {
        guard let focus = attribute(app, kAXFocusedUIElementAttribute) else { return false }
        return CFEqual(focus, element)
    }

    private static func focusDesktopIcon(at point: CGPoint) {
        let original = CGEvent(source: nil)?.location
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            event?.setIntegerValueField(.mouseEventClickState, value: 1)
            event?.post(tap: .cghidEventTap)
        }
        // Wait for Finder to handle the single click before checking keyboard focus.
        Thread.sleep(forTimeInterval: 0.035)
        if let original, let current = CGEvent(source: nil)?.location, current == point, current != original {
            CGWarpMouseCursorPosition(original)
        }
    }

    private static func pressReturn(in finder: NSRunningApplication) {
        for down in [true, false] {
            CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: down)?.postToPid(finder.processIdentifier)
        }
    }
}
