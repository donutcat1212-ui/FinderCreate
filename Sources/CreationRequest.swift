import Foundation

// A private document package lets Launch Services deliver one typed document.
// The recipient can read the template, even when it came from the extension's container.
enum CreationRequest {
    static let queueName = "FinderCreateRequests"
    static let suffix = "findercreate"

    static func write(folder: URL, template: FileTemplate) throws -> URL {
        let fm = FileManager.default
        let queue = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(queueName, isDirectory: true)
        try fm.createDirectory(at: queue, withIntermediateDirectories: true)
        let request = queue.appendingPathComponent(UUID().uuidString + "." + suffix, isDirectory: true)
        let payload = request.appendingPathComponent("Template", isDirectory: true)
        do {
            try fm.createDirectory(at: payload, withIntermediateDirectories: true)
            try Data(folder.path.utf8).write(to: request.appendingPathComponent("Folder"))
            let ext = template.source.pathExtension
            let name = ext.isEmpty ? template.name : template.name + "." + ext
            try fm.copyItem(at: template.source, to: payload.appendingPathComponent(name))
            if template.isBuiltIn {
                try Data(template.source.lastPathComponent.utf8).write(to: request.appendingPathComponent("BuiltIn"))
            }
            return request
        } catch {
            try? fm.removeItem(at: request)
            throw error
        }
    }

    static func read(_ request: URL, resources: URL) throws -> (URL, FileTemplate) {
        let folder = try String(contentsOf: request.appendingPathComponent("Folder"), encoding: .utf8)
        let files = try FileManager.default.contentsOfDirectory(at: request.appendingPathComponent("Template"),
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [])
        guard folder.hasPrefix("/"), files.count == 1, let file = files.first else { throw CocoaError(.fileReadCorruptFile) }
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else { throw CocoaError(.fileReadCorruptFile) }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        let name = file.deletingPathExtension().lastPathComponent
        if let key = try? String(contentsOf: request.appendingPathComponent("BuiltIn"), encoding: .utf8),
           FileTemplate.builtIns.contains(where: { $0.2 == key }),
           URL(fileURLWithPath: key).pathExtension == file.pathExtension {
            return (directory, FileTemplate(title: file.lastPathComponent, name: name,
                source: resources.appendingPathComponent(key), isBuiltIn: true))
        }
        return (directory, FileTemplate(title: file.lastPathComponent, name: name, source: file))
    }
}
