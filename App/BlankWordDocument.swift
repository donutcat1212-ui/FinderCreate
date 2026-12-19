import Foundation

// Word can rewrite the entire ZIP when saving a blank page. Inspect the main XML
// only for non-canonical DOCX files. Unknown or oversized content uses Quick Look.
final class BlankWordDocument: NSObject, XMLParserDelegate {
    private var inBody = false
    private var sawBody = false
    private var hasContent = false
    private var formattingDepth = 0

    static func isBlank(_ url: URL) -> Bool {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", url.path, "word/document.xml"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let limit = 256 * 1024
        var xml = Data()
        do {
            try process.run()
            while xml.count <= limit,
                  let part = try pipe.fileHandleForReading.read(upToCount: min(32_768, limit + 1 - xml.count)),
                  !part.isEmpty { xml.append(part) }
        } catch {
            try? pipe.fileHandleForReading.close()
            if process.isRunning { process.terminate(); process.waitUntilExit() }
            return false
        }
        try? pipe.fileHandleForReading.close()
        if xml.count > limit && process.isRunning { process.terminate() }
        process.waitUntilExit()
        guard process.terminationStatus == 0, xml.count <= limit else { return false }
        let check = BlankWordDocument()
        let parser = XMLParser(data: xml)
        parser.shouldProcessNamespaces = true
        parser.delegate = check
        return parser.parse() && check.sawBody && !check.hasContent
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        if name == "body" { inBody = true; sawBody = true; return }
        guard inBody else { return }
        if name == "headerReference" || name == "footerReference" { hasContent = true; parser.abortParsing(); return }
        if formattingDepth > 0 || ["pPr", "rPr", "sectPr"].contains(name) { formattingDepth += 1; return }
        if !["p", "r", "t", "bookmarkStart", "bookmarkEnd", "proofErr"].contains(name) {
            hasContent = true; parser.abortParsing()
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if inBody && formattingDepth > 0 { formattingDepth -= 1 }
        if name == "body" { inBody = false }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inBody && formattingDepth == 0 && !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            hasContent = true; parser.abortParsing()
        }
    }
}
