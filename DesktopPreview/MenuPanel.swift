import AppKit
import QuartzCore

struct FormatRow {
    let title: String
    let symbol: String
    let suffix: String

    init(_ template: FileTemplate) {
        let ext = template.source.pathExtension
        suffix = ext.isEmpty ? "" : "." + ext
        title = template.title
        let icons = ["txt": "doc.plaintext", "docx": "doc.richtext", "xlsx": "tablecells", "pptx": "play.rectangle",
                     "md": "text.alignleft", "csv": "tablecells", "rtf": "textformat", "json": "curlybraces",
                     "py": "chevron.left.forwardslash.chevron.right", "env": "slider.horizontal.3"]
        symbol = icons[ext.lowercased()] ?? "doc"
    }
}

private final class MenuSurface: NSVisualEffectView {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }

    func updateBorder() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.20).cgColor
        }
    }

    override var allowsVibrancy: Bool { true }
}

final class MenuRow: NSButton {
    static let height: CGFloat = 23
    private let label: String
    private let glyph: NSImage?
    private let trailing: String
    private var arrow: NSImage?
    private var arrowPointsRight = true
    private var selectedRow = false
    private let fontForMenu = NSFont.menuFont(ofSize: 0)

    init(title: String, symbol: String, suffix: String = "", arrowSymbol: String? = nil) {
        label = title
        trailing = suffix
        let iconConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(iconConfig)
        arrow = arrowSymbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .bold))
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        setAccessibilityLabel(suffix.isEmpty ? title : title + " (" + suffix + ")")
        sendAction(on: .leftMouseDown)
    }

    required init?(coder: NSCoder) { nil }

    func select(_ value: Bool) {
        guard selectedRow != value else { return }
        selectedRow = value
        needsDisplay = true
    }

    func pointArrow(right: Bool) {
        guard right != arrowPointsRight else { return }
        arrowPointsRight = right
        arrow = NSImage(systemSymbolName: right ? "chevron.right" : "chevron.left", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .bold))
        needsDisplay = true
    }

    var idealWidth: CGFloat {
        let labelWidth = (label as NSString).size(withAttributes: [.font: fontForMenu]).width
        let suffixWidth = (trailing as NSString).size(withAttributes: [.font: fontForMenu]).width
        return ceil(34 + labelWidth + 22 + suffixWidth + 9)
    }

    // The gutter, label and trailing accessory follow Finder's menu columns.
    override func draw(_ dirtyRect: NSRect) {
        let primary: NSColor = selectedRow ? .selectedMenuItemTextColor : .labelColor.withAlphaComponent(0.88)
        let secondary: NSColor = selectedRow ? primary : .secondaryLabelColor
        if selectedRow {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        func drawSymbol(_ image: NSImage?, centerX: CGFloat, maxSize: CGFloat) {
            guard let image else { return }
            let size = image.size
            let scale = min(maxSize / max(size.width, size.height), 1)
            let w = size.width * scale, h = size.height * scale
            // The palette keeps SF Symbols legible in the highlighted row in either appearance.
            image.withSymbolConfiguration(.init(paletteColors: [primary]))?.draw(in: NSRect(
                x: centerX - w / 2, y: bounds.midY - h / 2, width: w, height: h))
        }
        func text(_ value: String, at x: CGFloat, color: NSColor, alignRight: Bool = false) {
            let attr: [NSAttributedString.Key: Any] = [.font: fontForMenu, .foregroundColor: color]
            let str = value as NSString
            let size = str.size(withAttributes: attr)
            str.draw(at: NSPoint(x: alignRight ? x - size.width : x,
                                 y: (bounds.height - size.height) / 2), withAttributes: attr)
        }
        drawSymbol(glyph, centerX: 16, maxSize: 15)
        text(label, at: 32, color: primary)
        if arrow != nil { drawSymbol(arrow, centerX: bounds.maxX - 15, maxSize: 10) }
        if !trailing.isEmpty { text(trailing, at: bounds.maxX - 9, color: secondary, alignRight: true) }
    }
}

final class MenuPanel: NSPanel {
    static let padding: CGFloat = 5
    let rows: [MenuRow]
    private var transitionVersion = 0
    private var selectedIndex: Int?
    let fullWidth: CGFloat
    private var scroll: NSScrollView?

    init(frame: NSRect, rows: [MenuRow]) {
        self.rows = rows
        self.fullWidth = frame.width
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .init(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let surface = MenuSurface(frame: NSRect(origin: .zero, size: frame.size))
        surface.material = .menu
        surface.blendingMode = .behindWindow
        surface.state = .active
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 12
        surface.layer?.cornerCurve = .continuous
        surface.layer?.masksToBounds = true
        surface.layer?.borderWidth = 0.5
        contentView = surface
        for (index, row) in rows.enumerated() {
            row.frame = NSRect(x: Self.padding, y: frame.height - Self.padding - CGFloat(index + 1) * MenuRow.height,
                               width: frame.width - 2 * Self.padding, height: MenuRow.height)
            row.autoresizingMask = [.width, .minYMargin]
            surface.addSubview(row)
        }
        surface.updateBorder()
        invalidateShadow()
    }

    func resizeForMenu(_ size: NSSize) {
        guard size != frame.size || scroll != nil else { return }
        let fullHeight = CGFloat(rows.count) * MenuRow.height + 2 * Self.padding
        setContentSize(size)
        if size.height < fullHeight, scroll == nil, let surface = contentView {
            let scroller = NSScrollView(frame: surface.bounds.insetBy(dx: Self.padding, dy: Self.padding))
            scroller.drawsBackground = false
            scroller.hasVerticalScroller = true
            scroller.scrollerStyle = .overlay
            scroller.autoresizingMask = [.width, .height]
            let document = NSView(frame: NSRect(x: 0, y: 0, width: scroller.frame.width, height: fullHeight - 2 * Self.padding))
            scroller.documentView = document
            surface.addSubview(scroller)
            for (i, row) in rows.enumerated() {
                row.frame = NSRect(x: 0, y: document.frame.height - CGFloat(i + 1) * MenuRow.height,
                                   width: document.frame.width, height: MenuRow.height)
                document.addSubview(row)
            }
            scroll = scroller
        }
        if let scroll, let document = scroll.documentView {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, document.bounds.height - scroll.contentSize.height)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    func rowIndex(at point: NSPoint) -> Int? {
        guard frame.contains(point) else { return nil }
        let delta: CGFloat
        if let scroll, let document = scroll.documentView {
            let windowPoint = convertPoint(fromScreen: point)
            guard scroll.contentView.bounds.contains(scroll.contentView.convert(windowPoint, from: nil)) else { return nil }
            delta = document.bounds.maxY - document.convert(windowPoint, from: nil).y
        } else {
            delta = frame.maxY - Self.padding - point.y
        }
        guard delta >= 0 else { return nil }
        let index = Int(delta / MenuRow.height)
        return rows.indices.contains(index) ? index : nil
    }

    func highlight(_ index: Int?) {
        guard index != selectedIndex else { return }
        if let previous = selectedIndex { rows[previous].select(false) }
        if let index { rows[index].select(true) }
        selectedIndex = index
    }

    // Finder has already started displaying (or removing) its root menu when AX notifies us.
    // Ordering a prepared window in the same callback avoids adding a second entrance or exit.
    func showWithFinder() {
        transitionVersion += 1
        ignoresMouseEvents = false
        alphaValue = 1
        orderFrontRegardless()
    }

    func hideWithFinder() {
        transitionVersion += 1
        ignoresMouseEvents = true
        if isVisible { orderOut(nil) }
        highlight(nil)
    }

    func fadeWithFinder(duration: TimeInterval) {
        guard isVisible else { return }
        transitionVersion += 1
        let version = transitionVersion
        ignoresMouseEvents = true
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { hideWithFinder(); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0, 0.23, 1)
            animator().alphaValue = 0
        } completionHandler: {
            if self.transitionVersion == version { self.hideWithFinder() }
        }
    }

    func appear() {
        transitionVersion += 1
        let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        ignoresMouseEvents = false
        alphaValue = motion ? 0 : 1
        orderFrontRegardless()
        if motion { fade(to: 1, duration: 0.105) }
    }

    func dismiss() {
        ignoresMouseEvents = true
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { orderOut(nil); return }
        transitionVersion += 1
        let version = transitionVersion
        fade(to: 0, duration: 0.08) { if self.transitionVersion == version { self.orderOut(nil) } }
    }

    private func fade(to alpha: CGFloat, duration: TimeInterval, completion: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = alpha
        } completionHandler: { completion?() }
    }
}
