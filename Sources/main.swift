import AppKit
import SwiftUI
import ServiceManagement
import ApplicationServices

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private lazy var catalog = FormatCatalog.live(resources: Bundle.main.resourceURL!)
    private lazy var settings = PreferencesModel(catalog: catalog)
    private var creation: CreationMenu?
    private var address: PathEditor?
    private var window: NSWindow?
    private var statusItem: NSStatusItem?
    private var permissionTimer: Timer?
    private let home = FileManager.default.homeDirectoryForCurrentUser

    func applicationDidFinishLaunching(_ notification: Notification) {
        let defaults = UserDefaults.standard
        defaults.register(defaults: ["showStatusItem": true, "renameNewFile": true])
        settings.changedStatusIcon = { [weak self] in self?.configureIcon() }
        configureIcon()
        DesktopDocumentIcons.shared.start()
        enableIntegration()
        if !defaults.bool(forKey: "configuredLogin") {
            let initial = SMAppService.mainApp.status
            if initial != .enabled && initial != .requiresApproval { settings.setLogin(true) }
            if settings.login == .enabled || settings.login == .requiresApproval { defaults.set(true, forKey: "configuredLogin") }
        }
        if !AXIsProcessTrusted() { showSettings() }
    }

    func applicationDidBecomeActive(_ notification: Notification) { enableIntegration(); settings.refresh() }

    private func enableIntegration() {
        guard creation == nil, AXIsProcessTrusted() else { return }
        let controller = CreationMenu(catalog: catalog)
        if controller.start() {
            creation = controller
            do {
                try FileManager.default.createDirectory(at: catalog.directory, withIntermediateDirectories: true)
                try String(getpid()).write(to: catalog.companionPIDFile, atomically: true, encoding: .utf8)
            } catch { NSLog("FinderCreate: %@", error.localizedDescription) }
            let path = PathEditor()
            path.start()
            address = path
            permissionTimer?.invalidate()
            permissionTimer = nil
        }
    }

    @objc private func showSettings() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 790, height: 585),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "FinderCreate"
            w.contentView = NSHostingView(rootView: PreferencesView(model: settings))
            w.setContentSize(NSSize(width: 790, height: 585))
            w.minSize = NSSize(width: 730, height: 505)
            w.center()
            w.setFrameAutosaveName("FinderCreateSettings")
            w.isReleasedWhenClosed = false
            w.delegate = self
            window = w
        }
        settings.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if !AXIsProcessTrusted(), permissionTimer == nil {
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.25, repeats: true) { [weak self] _ in
                guard AXIsProcessTrusted() else { return }
                self?.settings.refresh()
                self?.enableIntegration()
            }
        }
    }

    func windowWillClose(_ notification: Notification) { permissionTimer?.invalidate(); permissionTimer = nil }

    private func configureIcon() {
        if !UserDefaults.standard.bool(forKey: "showStatusItem") {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "doc.badge.plus", accessibilityDescription: "FinderCreate")
        item.button?.toolTip = "FinderCreate"
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "Settings…"), action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Quit FinderCreate"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        item.menu = menu
        statusItem = item
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showSettings(); return false }
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        let launch = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        return launch != keyAELaunchedAsLogInItem
    }
    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool { showSettings(); return true }

    func application(_ application: NSApplication, open urls: [URL]) {
        for request in urls {
            let queue = home.appendingPathComponent("Library/Containers/local.george.FinderCreate.Extension/Data/Library/Caches/")
                .appendingPathComponent(CreationRequest.queueName)
            guard request.isFileURL, request.pathExtension == CreationRequest.suffix,
                  UUID(uuidString: request.deletingPathExtension().lastPathComponent) != nil,
                  request.deletingLastPathComponent().standardizedFileURL.path == queue.standardizedFileURL.path else { continue }
            let access = request.startAccessingSecurityScopedResource()
            defer { if access { request.stopAccessingSecurityScopedResource() }; try? FileManager.default.removeItem(at: request) }
            do {
                let (directory, template) = try CreationRequest.read(request, resources: catalog.resources)
                guard let file = try FolderAccess.create(template, in: directory) else { continue }
                DesktopDocumentIcons.shared.created(file)
                let desktop = directory.resolvingSymlinksInPath().path == home.appendingPathComponent("Desktop").resolvingSymlinksInPath().path
                if UserDefaults.standard.bool(forKey: "renameNewFile") { FinderActions.rename(file, desktop: desktop) }
                else if !desktop { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            } catch { NSApp.presentError(error) }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
