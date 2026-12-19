import AppKit
import FinderSync
import os

@objc(FinderCreateExtension)
final class FinderCreateExtension: FIFinderSync {
    private let controller = FIFinderSyncController.default()
    private let log = Logger(subsystem: "local.george.FinderCreate", category: "Finder")
    private var nextTag = 1
    private var commands: [Int: (folder: URL, template: FileTemplate)] = [:]
    private let personal = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("FinderCreate/Шаблоны", isDirectory: true)
    // App extensions have a container home. Finder uses the login user's Desktop.
    private let loginHome = URL(fileURLWithPath: String(cString: getpwuid(getuid()).pointee.pw_dir), isDirectory: true)

    override init() {
        super.init()
        updateRoots()
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(updateRoots), name: name, object: nil)
        }
        log.info("Extension started")
    }

    @objc private func updateRoots() {
        let desktop = loginHome.appendingPathComponent("Desktop", isDirectory: true)
        let cloud = loginHome.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []
        controller.directoryURLs = Set(volumes + [URL(fileURLWithPath: "/", isDirectory: true), loginHome, desktop,
            loginHome.appendingPathComponent("Downloads", isDirectory: true), cloud, cloud.appendingPathComponent("Desktop", isDirectory: true)])
    }

    override func menu(for kind: FIMenuKind) -> NSMenu? {
        log.debug("Finder requested menu of type \(kind.rawValue, privacy: .public)")
        guard kind == .contextualMenuForContainer || kind == .contextualMenuForItems || kind == .contextualMenuForSidebar,
              let directory = destination(for: kind), let resources = Bundle(for: Self.self).resourceURL else { return nil }
        let catalog = FormatCatalog.live(resources: resources, inExtension: true)
        // The companion draws the background action in both local and cloud folders.
        // Its process exits with the session; the native action then becomes available again.
        if kind == .contextualMenuForContainer,
           let marker = try? String(contentsOf: catalog.companionPIDFile, encoding: .utf8), let pid = Int32(marker),
           NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "local.george.FinderCreate" {
            return nil
        }
        commands.removeAll(keepingCapacity: true)
        let menu = NSMenu()
        let parent = NSMenuItem(title: String(localized: "New"), action: nil, keyEquivalent: "")
        let formats = NSMenu(title: String(localized: "New"))
        let rows = catalog.rows()
        let option = NSEvent.modifierFlags.contains(.option)
        let visible = rows.filter { $0.group == .always } + (option ? rows.filter { $0.group == .option } : [])
        for row in visible {
            let template = row.file
            let item = NSMenuItem(title: template.title, action: #selector(create(_:)), keyEquivalent: "")
            item.target = self
            // Finder sends the tag back through XPC and strips representedObject.
            item.tag = nextTag
            commands[nextTag] = (directory, template)
            nextTag += 1
            formats.addItem(item)
        }
        formats.addItem(.separator())
        let templates = NSMenuItem(title: String(localized: "Templates Folder…"), action: #selector(openTemplates), keyEquivalent: "")
        templates.target = self
        formats.addItem(templates)
        parent.submenu = formats
        menu.addItem(parent)
        return menu
    }

    private func destination(for kind: FIMenuKind) -> URL? {
        guard let url = controller.targetedURL() ?? controller.selectedItemURLs()?.first, url.isFileURL else { return nil }
        if kind == .contextualMenuForContainer || kind == .contextualMenuForSidebar { return url }
        let selected = controller.selectedItemURLs() ?? []
        let item = selected.count == 1 ? selected[0] : url
        let info = try? item.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        if selected.count <= 1 && (info?.isDirectory ?? item.hasDirectoryPath) && info?.isPackage != true { return item }
        if selected.count > 1 { return selected[0].deletingLastPathComponent() }
        return item.deletingLastPathComponent()
    }

    @objc private func create(_ sender: NSMenuItem) {
        guard let (directory, template) = commands[sender.tag] else { return }
        let extensionURL = Bundle(for: Self.self).bundleURL
        let app = extensionURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.promptsUserIfNeeded = false
        do {
            let request = try CreationRequest.write(folder: directory, template: template)
            NSWorkspace.shared.open([request], withApplicationAt: app, configuration: config) { _, error in
                if let error {
                    try? FileManager.default.removeItem(at: request)
                    self.log.error("Failed to open app: \(error.localizedDescription, privacy: .private)")
                }
            }
        } catch { log.error("Failed to send command: \(error.localizedDescription, privacy: .private)") }
    }

    @objc private func openTemplates() {
        do {
            try FileManager.default.createDirectory(at: personal, withIntermediateDirectories: true)
            NSWorkspace.shared.open(personal)
        } catch { present(error) }
    }

    private func present(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Couldn’t create the file")
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}
