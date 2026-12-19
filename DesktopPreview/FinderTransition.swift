import AppKit

/// Sample the system window only during entry. Exit uses an AppKit animation.
final class FinderTransition {
    private(set) var isClosing = false
    private var id: CGWindowID?
    private var timer: Timer?
    private var frameInterval = 1.0 / 60

    func attach(to bounds: CGRect, finder: pid_t, screen: NSScreen, anchor: MenuPanel) {
        cancel()
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let native = windows.first { row in
            guard row[kCGWindowOwnerPID as String] as? Int32 == finder,
                  row[kCGWindowLayer as String] as? Int == NSWindow.Level.popUpMenu.rawValue,
                  let raw = row[kCGWindowBounds as String] as? NSDictionary else { return false }
            return CGRect(dictionaryRepresentation: raw as CFDictionary) == bounds
        }
        id = native?[kCGWindowNumber as String] as? CGWindowID
        frameInterval = 1.0 / Double(max(60, screen.maximumFramesPerSecond))
        guard let alpha = native?[kCGWindowAlpha as String] as? CGFloat, alpha < 1, id != nil else { return }
        anchor.alphaValue = alpha
        sample { current in
            guard let current, current < 1 else { anchor.alphaValue = 1; return false }
            anchor.alphaValue = current
            return true
        }
    }

    // Finder's menu contents fade inside a window whose WindowServer alpha stays at one.
    // AXMenuClosed is the end of that fade. An input that dismisses the menu starts ours.
    func close(anchor: MenuPanel, list: MenuPanel, receivedOnlyEnd: Bool = false) {
        guard !isClosing else { return }
        isClosing = true
        timer?.invalidate()
        timer = nil
        let duration: TimeInterval = receivedOnlyEnd ? 0.075 : 0.23
        anchor.fadeWithFinder(duration: duration)
        list.fadeWithFinder(duration: duration)
    }

    func cancel() {
        isClosing = false
        timer?.invalidate()
        timer = nil
        id = nil
    }

    private func opacity() -> CGFloat? {
        guard let id, let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id)
                                  as? [[String: Any]])?.first,
              info[kCGWindowNumber as String] as? CGWindowID == id,
              info[kCGWindowIsOnscreen as String] as? Bool == true else { return nil }
        return info[kCGWindowAlpha as String] as? CGFloat
    }

    private func sample(_ update: @escaping (CGFloat?) -> Bool) {
        let until = ProcessInfo.processInfo.systemUptime + 0.16
        let source = Timer(timeInterval: frameInterval, repeats: true) { [weak self] source in
            guard let self else { source.invalidate(); return }
            let alpha = ProcessInfo.processInfo.systemUptime < until ? self.opacity() : nil
            if !update(alpha) { source.invalidate(); self.timer = nil }
        }
        timer = source
        RunLoop.main.add(source, forMode: .common)
    }
}
