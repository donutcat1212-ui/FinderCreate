import AppKit
import CoreServices
import CryptoKit
import UniformTypeIdentifiers

// Only files made by FinderCreate on the Desktop are enrolled. One event
// stream serves them all. Bookmarks follow Finder renames and survive app restarts.
final class DesktopDocumentIcons {
    static let shared = DesktopDocumentIcons(
        desktop: FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0],
        resources: Bundle.main.resourceURL!, defaults: .standard)

    private struct Tracked: Codable {
        var name: String
        var bookmark: Data
        var documentID: Int?
        var iconDigest: Data?
    }

    private struct ContentVersion: Equatable {
        let inode: ino_t
        let size: off_t
        let seconds: Int
        let nanoseconds: Int
        let ext: String

        init(_ info: stat, url: URL) {
            inode = info.st_ino; size = info.st_size
            seconds = info.st_mtimespec.tv_sec; nanoseconds = info.st_mtimespec.tv_nsec
            ext = url.pathExtension.lowercased()
        }
    }

    private let desktop: URL
    private let resources: URL
    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "local.george.FinderCreate.emptyIcons")
    private let settingsKey = "ManagedDesktopDocumentIcons"
    private let marker = "local.george.FinderCreate.emptyIcon"
    private var tracked: [String: Tracked] = [:]
    private var contentCache: [String: (ContentVersion, Bool)] = [:]
    private var byName: [String: [String]] = [:]
    private var stream: FSEventStreamRef?

    init(desktop: URL, resources: URL, defaults: UserDefaults) {
        self.desktop = desktop.resolvingSymlinksInPath().standardizedFileURL
        self.resources = resources
        self.defaults = defaults
    }

    func start() {
        queue.sync {
            guard let data = defaults.data(forKey: settingsKey),
                  let entries = try? JSONDecoder().decode([String: Tracked].self, from: data) else { return }
            tracked = entries
            if !entries.isEmpty && startStream() { refresh(names: nil); indexNames() }
        }
    }

    func created(_ file: URL) {
        guard file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == desktop.path else { return }
        let url = desktop.appendingPathComponent(file.lastPathComponent)
        queue.sync {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_flags & UInt32(SF_DATALESS) == 0,
                  UTType(filenameExtension: url.pathExtension) != nil,
                  !hasCustomIcon(url),
                  getxattr(url.path, "com.apple.ResourceFork", nil, 0, 0, XATTR_NOFOLLOW) < 0, errno == ENOATTR,
                  let bookmark = try? url.bookmarkData(options: .minimalBookmark),
                  startStream() else { return }
            let token = UUID().uuidString
            guard token.withCString({ setxattr(url.path, marker, $0, strlen($0), 0, XATTR_NOFOLLOW | XATTR_CREATE) }) == 0 else {
                stopStreamIfIdle(); return
            }
            tracked[token] = Tracked(name: url.lastPathComponent, bookmark: bookmark, documentID: documentID(url))
            save()
            refresh(names: [url.lastPathComponent])
        }
    }

    private static func blank(_ url: URL, size: off_t, resources: URL) -> Bool {
        if size == 0 { return true }
        let ext = url.pathExtension.lowercased()
        let templates = ["docx": "word.docx", "xlsx": "excel.xlsx", "pptx": "powerpoint.pptx", "rtf": "rich-text.rtf"]
        guard let template = templates[ext] else { return false }
        let source = resources.appendingPathComponent(template)
        if (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(size),
           FileManager.default.contentsEqual(atPath: url.path, andPath: source.path) { return true }
        return ext == "docx" && BlankWordDocument.isBlank(url)
    }

    private func startStream() -> Bool {
        if stream != nil { return true }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let options = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
        guard let s = FSEventStreamCreate(nil, { _, context, count, paths, flags, _ in
            guard let context else { return }
            let owner = Unmanaged<DesktopDocumentIcons>.fromOpaque(context).takeUnretainedValue()
            let all = (0..<count).contains { flags[$0] & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 }
            let changed = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            owner.refresh(names: all ? nil : Set(changed.map { ($0 as NSString).lastPathComponent }))
        }, &context, [desktop.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.20, FSEventStreamCreateFlags(options)) else { return false }
        FSEventStreamSetDispatchQueue(s, queue)
        guard FSEventStreamStart(s) else { FSEventStreamInvalidate(s); FSEventStreamRelease(s); return false }
        stream = s
        return true
    }

    private func stopStreamIfIdle() {
        if tracked.isEmpty, let s = stream {
            FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s); stream = nil
        }
    }

    private func indexNames() {
        byName = Dictionary(grouping: tracked.keys, by: { tracked[$0]!.name })
    }

    private func save() {
        contentCache = contentCache.filter { tracked[$0.key] != nil }
        indexNames()
        if tracked.isEmpty { defaults.removeObject(forKey: settingsKey) }
        else if let data = try? JSONEncoder().encode(tracked) { defaults.set(data, forKey: settingsKey) }
    }

    private func attr(_ name: String, _ url: URL) -> Data? {
        let n = getxattr(url.path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard n > 0 && n <= 2 * 1024 * 1024 else { return nil }
        var bytes = Data(count: n)
        let read = bytes.withUnsafeMutableBytes { getxattr(url.path, name, $0.baseAddress, n, 0, XATTR_NOFOLLOW) }
        return read == n ? bytes : nil
    }

    private func iconDigest(_ url: URL) -> Data? {
        attr("com.apple.ResourceFork", url).map { Data(SHA256.hash(data: $0)) }
    }

    private func hasCustomIcon(_ url: URL) -> Bool {
        guard let info = attr("com.apple.FinderInfo", url), info.count >= 10 else { return false }
        return info[8] & 0x04 != 0
    }

    private func documentID(_ url: URL) -> Int? {
        guard let id = try? url.resourceValues(forKeys: [.documentIdentifierKey]).documentIdentifier, id > 0 else { return nil }
        return id
    }

    private func isDataless(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }

    private func isBlank(_ url: URL, info: stat, key: String) -> Bool {
        let version = ContentVersion(info, url: url)
        if let cached = contentCache[key], cached.0 == version { return cached.1 }
        let empty = Self.blank(url, size: info.st_size, resources: resources)
        contentCache[key] = (version, empty)
        return empty
    }

    private func refresh(names: Set<String>?) {
        let keys = names.map { Set($0.flatMap { byName[$0] ?? [] }) } ?? Set(tracked.keys)
        var dirty = false
        for key in keys {
            guard var entry = tracked[key] else { continue }
            let previous = desktop.appendingPathComponent(entry.name)
            if isDataless(previous) { continue }
            let token = Data(key.utf8)
            var url = previous
            var moved = false
            if attr(marker, previous) != token {
                var stale = false
                let resolved = try? URL(resolvingBookmarkData: entry.bookmark, options: [.withoutMounting, .withoutUI],
                                        relativeTo: nil, bookmarkDataIsStale: &stale)
                if let resolved, isDataless(resolved) { continue }
                if let resolved, attr(marker, resolved) == token {
                    url = resolved; moved = true
                } else if let id = entry.documentID, documentID(previous) == id {
                    // A safe save may carry the OS document ID but omit application xattrs.
                    guard token.withUnsafeBytes({ setxattr(previous.path, marker, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW | XATTR_CREATE) }) == 0 else { continue }
                    moved = true
                } else {
                    tracked.removeValue(forKey: key); dirty = true; continue
                }
            }
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
            if info.st_flags & UInt32(SF_DATALESS) != 0 { continue }
            let onDesktop = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == desktop.path
            let custom = hasCustomIcon(url)
            if custom && (entry.iconDigest == nil || iconDigest(url) != entry.iconDigest) {
                // The user assigned their own icon. Give up ownership permanently.
                removexattr(url.path, marker, XATTR_NOFOLLOW)
                tracked.removeValue(forKey: key); dirty = true; continue
            }
            let useIcon = onDesktop && isBlank(url, info: info, key: key)
            let workspace = NSWorkspace.shared
            if useIcon && !custom, let type = UTType(filenameExtension: url.pathExtension) {
                let icon = workspace.icon(for: type)
                guard workspace.setIcon(icon, forFile: url.path, options: [.exclude10_4ElementsIconCreationOption]),
                      hasCustomIcon(url), let digest = iconDigest(url) else {
                    if hasCustomIcon(url) { _ = workspace.setIcon(nil, forFile: url.path, options: []) }
                    removexattr(url.path, marker, XATTR_NOFOLLOW)
                    tracked.removeValue(forKey: key); dirty = true; continue
                }
                entry.iconDigest = digest
                dirty = true
            } else if !useIcon && custom {
                guard workspace.setIcon(nil, forFile: url.path, options: []) else { continue }
                entry.iconDigest = nil; dirty = true
            } else if !custom && entry.iconDigest != nil {
                entry.iconDigest = nil; dirty = true
            }
            if !onDesktop {
                removexattr(url.path, marker, XATTR_NOFOLLOW)
                tracked.removeValue(forKey: key); dirty = true; continue
            }
            if moved {
                entry.name = url.lastPathComponent
                if let b = try? url.bookmarkData(options: .minimalBookmark) { entry.bookmark = b }
                entry.documentID = documentID(url)
                dirty = true
            }
            tracked[key] = entry
        }
        if dirty { save() }
        stopStreamIfIdle()
    }
}
