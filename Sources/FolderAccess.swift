import AppKit

// Finder supplies a target URL for the user's click. If it has no write grant,
// the standard folder picker lets the user grant this folder or a parent once.
enum FolderAccess {
    private static let key = "GrantedFolderBookmarks"

    private static func contains(_ directory: URL, _ target: URL) -> Bool {
        let root = directory.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let path = target.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        return path.starts(with: root)
    }

    static func create(_ template: FileTemplate, in directory: URL) throws -> URL? {
        let saved = UserDefaults.standard.dictionary(forKey: key) as? [String: Data] ?? [:]
        var grants = [URL]()
        if directory.startAccessingSecurityScopedResource() { grants.append(directory) }
        defer { for url in grants { url.stopAccessingSecurityScopedResource() } }

        for (path, data) in saved {
            guard contains(URL(fileURLWithPath: path), directory) else { continue }
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                                     relativeTo: nil, bookmarkDataIsStale: &stale),
                  contains(url, directory), url.startAccessingSecurityScopedResource() else { continue }
            grants.append(url)
            if stale { try? remember(url, previousPath: path) }
            break
        }
        do {
            return try template.create(in: directory)
        } catch let error as NSError {
            guard isPermissionError(error) else { throw error }
        }

        let panel = NSOpenPanel()
        NSApp.activate(ignoringOtherApps: true)
        panel.title = String(localized: "Allow File Creation")
        panel.message = String(format: String(localized: "Select “%@” or one of its parent folders. FinderCreate will remember your choice."), directory.lastPathComponent)
        panel.prompt = String(localized: "Allow")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.directoryURL = directory
        panel.level = .modalPanel
        guard panel.runModal() == .OK, let chosen = panel.url else { return nil }
        guard contains(chosen, directory) else {
            throw NSError(domain: "FinderCreate", code: 1, userInfo: [
                NSLocalizedDescriptionKey: String(format: String(localized: "The selected folder must contain “%@”."), directory.lastPathComponent)
            ])
        }
        let accessing = chosen.startAccessingSecurityScopedResource()
        defer { if accessing { chosen.stopAccessingSecurityScopedResource() } }
        let file = try template.create(in: directory)
        try? remember(chosen)
        return file
    }

    private static func remember(_ url: URL, previousPath: String? = nil) throws {
        let data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        var saved = UserDefaults.standard.dictionary(forKey: key) as? [String: Data] ?? [:]
        if let previousPath { saved.removeValue(forKey: previousPath) }
        saved[url.path] = data
        UserDefaults.standard.set(saved, forKey: key)
    }

    private static func isPermissionError(_ error: NSError) -> Bool {
        if error.domain == NSCocoaErrorDomain && [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(error.code) { return true }
        if error.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM)].contains(error.code) { return true }
        return (error.userInfo[NSUnderlyingErrorKey] as? NSError).map(isPermissionError) ?? false
    }
}
