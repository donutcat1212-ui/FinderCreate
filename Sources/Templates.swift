import Foundation

struct FileTemplate: Equatable {
    var title: String
    var name: String
    let source: URL
    var isBuiltIn = false

    static let builtIns = [
        ("New Text File", "Untitled Text File", "text.txt"),
        ("New Word Document", "Untitled Document", "word.docx"),
        ("New Excel Workbook", "Untitled Workbook", "excel.xlsx"),
        ("New PowerPoint Presentation", "Untitled Presentation", "powerpoint.pptx"),
        ("New Markdown Document", "Untitled Document", "markdown.md"),
        ("New CSV File", "Untitled Table", "table.csv"),
        ("New RTF Document", "Untitled Document", "rich-text.rtf"),
        ("New JSON File", "Untitled File", "data.json"),
        ("New Python Script", "Untitled Script", "python.py"),
        ("New Environment File", "Untitled File", "environment.env")
    ]

    typealias Labels = (title: String, name: String)

    static func labels(in bundle: Bundle) -> [String: Labels] {
        Dictionary(uniqueKeysWithValues: builtIns.map { title, name, key in
            (key, (bundle.localizedString(forKey: title, value: nil, table: nil),
                   bundle.localizedString(forKey: name, value: nil, table: nil)))
        })
    }

    static let currentLabels = labels(in: .main)

    static func all(resources: URL, custom: URL) -> [FileTemplate] {
        let defaults = builtIns.map { _, _, key in
            let labels = currentLabels[key]!
            return FileTemplate(title: labels.title, name: labels.name,
                                source: resources.appendingPathComponent(key), isBuiltIn: true)
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: custom,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: .skipsHiddenFiles)) ?? []
        let personal = files.filter { url in
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
            return info.isRegularFile == true && info.isSymbolicLink != true
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return defaults + personal.map { FileTemplate(title: $0.lastPathComponent, name: $0.deletingPathExtension().lastPathComponent, source: $0) }
    }

    func create(in directory: URL) throws -> URL {
        // A bundled template supplies the document bytes. The new file gets its own metadata.
        let contents = isBuiltIn ? try Data(contentsOf: source) : nil
        let ext = source.pathExtension
        var count = 1
        while true {
            let stem = count == 1 ? name : "\(name) (\(count))"
            let filename = ext.isEmpty ? stem : "\(stem).\(ext)"
            let destination = directory.appendingPathComponent(filename, isDirectory: false)
            do {
                if let contents {
                    try contents.write(to: destination, options: .withoutOverwriting)
                } else {
                    try FileManager.default.copyItem(at: source, to: destination)
                    let now = Date()
                    try? FileManager.default.setAttributes([.creationDate: now, .modificationDate: now], ofItemAtPath: destination.path)
                }
                return destination
            } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError {
                count += 1
            }
        }
    }
}
