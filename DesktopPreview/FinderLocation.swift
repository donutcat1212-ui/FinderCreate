import AppKit
import ApplicationServices

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(element, name as CFString, &value)
    return value
}

func firstChild(_ element: AXUIElement) -> AXUIElement? {
    var first: CFArray?
    guard AXUIElementCopyAttributeValues(element, kAXChildrenAttribute as CFString, 0, 1, &first) == .success else { return nil }
    return (first as? [AXUIElement])?.first
}

private func rect(from pair: [AnyObject]) -> CGRect? {
    guard pair.count >= 2, CFGetTypeID(pair[0]) == AXValueGetTypeID(),
          CFGetTypeID(pair[1]) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero, size = CGSize.zero
    guard AXValueGetValue(pair[0] as! AXValue, .cgPoint, &point),
          AXValueGetValue(pair[1] as! AXValue, .cgSize, &size) else { return nil }
    return CGRect(origin: point, size: size)
}

func backgroundMenuRect(_ element: AXUIElement, near click: CGPoint) -> CGRect? {
    var values: CFArray?
    let keys = [kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute] as CFArray
    guard AXUIElementCopyMultipleAttributeValues(element, keys, [], &values) == .success,
          let fields = values as? [AnyObject], fields.count == 3,
          let bounds = rect(from: fields), bounds.insetBy(dx: -12, dy: -12).contains(click),
          let items = fields[2] as? [AXUIElement] else { return nil }
    // Some providers insert a command before Finder's own section.
    for item in items {
        var action: CFArray?
        let properties = [kAXIdentifierAttribute, kAXEnabledAttribute] as CFArray
        guard AXUIElementCopyMultipleAttributeValues(item, properties, [], &action) == .success,
              let state = action as? [Any], state.count == 2 else { continue }
        if state[0] as? String == "cmdNewFolderAtMouseLocation:" {
            return state[1] as? Bool == true ? bounds : nil
        }
        // The normal item menu starts with Open. Avoid walking its services.
        if state[0] as? String == "cmdOpen:" { return nil }
    }
    return nil
}

func screenRect(_ element: AXUIElement) -> CGRect? {
    var values: CFArray?
    let keys = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
    guard AXUIElementCopyMultipleAttributeValues(element, keys, [], &values) == .success,
          let pair = values as? [AnyObject] else { return nil }
    return rect(from: pair)
}

private func fileURL(_ value: CFTypeRef?) -> URL? {
    let url: URL?
    if let object = value as? NSURL { url = object.filePathURL }
    else if let string = value as? String { url = URL(string: string) }
    else { return nil }
    guard let url, url.isFileURL else { return nil }
    return (url as NSURL).filePathURL ?? url
}

struct FinderLocation {
    let windowID: CGWindowID?
    let columnURL: URL?
    let placeIcon: Bool

    init?(at point: CGPoint, menu: AXUIElement, finder: AXUIElement, pid: pid_t) {
        let items = attribute(menu, kAXChildrenAttribute) as? [AXUIElement] ?? []
        if items.contains(where: { attribute($0, kAXIdentifierAttribute) as? String == "cmdChangeWallpaper:" }) {
            windowID = nil
            columnURL = nil
            let stacks = items.first { attribute($0, kAXIdentifierAttribute) as? String == "cmdUseGroupsOrStacks:" }
            placeIcon = stacks.map { (attribute($0, kAXMenuItemMarkCharAttribute) as? String ?? "").isEmpty } ?? false
            return
        }
        // Read the stack once when the user enters our action in an ordinary folder.
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        for entry in windows {
            guard entry[kCGWindowOwnerPID as String] as? Int32 == pid,
                  entry[kCGWindowLayer as String] as? Int == 0,
                  let raw = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw as CFDictionary), bounds.contains(point),
                  let id = entry[kCGWindowNumber as String] as? CGWindowID else { continue }
            windowID = id
            let axWindows = attribute(finder, kAXWindowsAttribute) as? [AXUIElement] ?? []
            let window = axWindows.first { window in
                guard let frame = screenRect(window) else { return false }
                return abs(frame.minX - bounds.minX) <= 1 && abs(frame.minY - bounds.minY) <= 1
                    && abs(frame.width - bounds.width) <= 1 && abs(frame.height - bounds.height) <= 1
            }
            switch window.flatMap({ Self.directoryInColumn(of: $0, at: point) }) {
            case .directory(let url): columnURL = url
            case .ambiguous: return nil
            case nil: columnURL = nil
            }
            placeIcon = false
            return
        }
        return nil
    }

    // Finder's window target can be the deepest open folder even when the click was in a parent column.
    private enum Column { case directory(URL), ambiguous }

    private static func directoryInColumn(of element: AXUIElement, at point: CGPoint) -> Column? {
        let role = attribute(element, kAXRoleAttribute) as? String
        if role == kAXBrowserRole {
            let columns = attribute(element, kAXColumnsAttribute) as? [AXUIElement] ?? []
            guard let index = columns.indices.reversed().first(where: { screenRect(columns[$0])?.contains(point) == true }) else { return nil }
            let column = columns[index]
            if let list = firstChild(column), let row = firstChild(list), let url = itemURL(row) {
                return .directory(url.deletingLastPathComponent())
            }
            if index > 0, let previous = firstChild(columns[index - 1]),
               let selected = (attribute(previous, kAXSelectedChildrenAttribute) as? [AXUIElement])?.first,
               let url = itemURL(selected) { return .directory(url) }
            return index == columns.count - 1 ? nil : .ambiguous
        }
        guard role == kAXWindowRole || role == kAXSplitGroupRole || role == kAXGroupRole else { return nil }
        for child in attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            if let url = directoryInColumn(of: child, at: point) { return url }
        }
        return nil
    }

    private static func itemURL(_ row: AXUIElement) -> URL? {
        for child in attribute(row, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            if let url = fileURL(attribute(child, kAXURLAttribute)) { return url }
        }
        return nil
    }

    func directory() throws -> URL {
        if let columnURL { return columnURL }
        guard let windowID else { return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0] }
        return try Self.directory(of: windowID)
    }

    static func directory(of windowID: CGWindowID) throws -> URL {
        // Address the clicked window by ID, including a background window. Never substitute the front one.
        let query = """
        tell application "Finder"
            try
                return POSIX path of (target of Finder window id \(windowID) as alias)
            on error number n
                return n as text
            end try
        end tell
        """
        let task = Process(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", query]
        task.standardOutput = output
        try task.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        var path = String(decoding: data, as: UTF8.self)
        if path.last == "\n" { path.removeLast() }
        if task.terminationStatus == 0, path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        throw NSError(domain: "FinderCreate", code: 2, userInfo: [NSLocalizedDescriptionKey:
            (path == "-1743") ? String(localized: "Allow Finder access in System Settings → Privacy & Security → Automation.") : String(localized: "Finder couldn’t locate the selected folder.")])
    }
}
