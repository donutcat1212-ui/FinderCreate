import Foundation

enum MenuGroup: String, Codable, CaseIterable, Identifiable {
    case always, option, hidden
    var id: Self { self }
    var title: String {
        switch self {
        case .always: return String(localized: "Always Visible")
        case .option: return String(localized: "Hold ⌥ to Show")
        case .hidden: return String(localized: "Hidden")
        }
    }
}

struct CatalogRow: Identifiable, Equatable {
    let id: String
    var group: MenuGroup
    var file: FileTemplate
    let custom: Bool
}

struct FormatCatalog {
    private struct Entry: Codable {
        let id: String
        let group: MenuGroup
        let title: String
        let name: String
        let usesDefaultTitle: Bool?
        let usesDefaultName: Bool?
    }

    // Older catalogs saved the displayed Russian strings even for unedited rows.
    private static let legacy = Bundle.main.url(forResource: "ru", withExtension: "lproj").flatMap(Bundle.init(url:))
        .map(FileTemplate.labels(in:)) ?? [:]

    let resources: URL
    let directory: URL
    var copies: URL { directory.appendingPathComponent("Шаблоны", isDirectory: true) }
    var companionPIDFile: URL { directory.appendingPathComponent("Panel.pid") }
    private var index: URL { directory.appendingPathComponent("Menu.json") }

    static func live(resources: URL, inExtension: Bool = false) -> Self {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let support = inExtension ? base : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Containers/local.george.FinderCreate.Extension/Data/Library/Application Support", isDirectory: true)
        return Self(resources: resources, directory: support.appendingPathComponent("FinderCreate", isDirectory: true))
    }

    func rows() -> [CatalogRow] {
        let files = FileTemplate.all(resources: resources, custom: copies)
        let basic = ["text.txt", "word.docx", "excel.xlsx", "powerpoint.pptx"]
        let defaults = files.map { file -> CatalogRow in
            let custom = !file.isBuiltIn
            let key = (custom ? "user/" : "builtin/") + file.source.lastPathComponent
            return CatalogRow(id: key, group: custom || basic.contains(file.source.lastPathComponent) ? .always : .option, file: file, custom: custom)
        }
        guard let data = try? Data(contentsOf: index), let saved = try? JSONDecoder().decode([Entry].self, from: data) else { return defaults }
        var available = Dictionary(uniqueKeysWithValues: defaults.map { ($0.id, $0) })
        let known = saved.compactMap { entry -> CatalogRow? in
            guard var row = available.removeValue(forKey: entry.id) else { return nil }
            row.group = entry.group
            if Self.validName(entry.name), !entry.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let old = Self.legacy[row.file.source.lastPathComponent]
                if row.custom || !(entry.usesDefaultTitle ?? (entry.title == old?.title)) {
                    row.file.title = entry.title
                }
                if row.custom || !(entry.usesDefaultName ?? (entry.name == old?.name)) {
                    row.file.name = entry.name
                }
            }
            return row
        }
        return known + defaults.filter { available[$0.id] != nil }
    }

    static func validName(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name != "." && name != ".."
            && name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\0")) == nil
    }

    func save(_ rows: [CatalogRow]) throws {
        let entries = rows.map { row in
            let labels = row.custom ? nil : FileTemplate.currentLabels[row.file.source.lastPathComponent]
            return Entry(id: row.id, group: row.group, title: row.file.title, name: row.file.name,
                         usesDefaultTitle: labels?.title == row.file.title, usesDefaultName: labels?.name == row.file.name)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(entries).write(to: index, options: .atomic)
    }

    func add(_ input: URL, group: MenuGroup) throws -> String {
        let fm = FileManager.default
        let info = try input.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else { throw CocoaError(.fileReadUnsupportedScheme) }
        var existing = rows()
        try fm.createDirectory(at: copies, withIntermediateDirectories: true)
        let ext = input.pathExtension
        let suffix = ext.isEmpty ? "" : "." + ext
        let stem = input.deletingPathExtension().lastPathComponent
        let destination = copies.appendingPathComponent(UUID().uuidString + suffix)
        let label = FileTemplate(title: stem, name: stem, source: destination)
        let entry = CatalogRow(id: "user/" + destination.lastPathComponent, group: group, file: label, custom: true)
        try fm.copyItem(at: input, to: destination)
        existing.append(entry)
        do { try save(existing) } catch { try? fm.removeItem(at: destination); throw error }
        return entry.id
    }

    func replace(_ row: CatalogRow, with input: URL) throws {
        guard row.custom, input.pathExtension.lowercased() == row.file.source.pathExtension.lowercased(),
              try input.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]).isRegularFile == true,
              try input.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw NSError(domain: "FinderCreate", code: 3, userInfo: [NSLocalizedDescriptionKey: String(localized: "Choose a regular file with the same extension.")])
        }
        let tmp = copies.appendingPathComponent("." + UUID().uuidString)
        let fm = FileManager.default
        try fm.copyItem(at: input, to: tmp)
        defer { try? fm.removeItem(at: tmp) }
        _ = try fm.replaceItemAt(row.file.source, withItemAt: tmp)
    }
}
