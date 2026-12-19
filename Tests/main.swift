import Foundation

let args = CommandLine.arguments
let directory = URL(fileURLWithPath: args[3], isDirectory: true)
let language = args[4]
let russian = language == "ru"
let resources = Bundle.main.resourceURL!
func translations(_ language: String) throws -> [String: String] {
    let data = try Data(contentsOf: resources.appendingPathComponent("\(language).lproj/Localizable.strings"))
    return try PropertyListDecoder().decode([String: String].self, from: data)
}

let english = try translations("en")
let russianTable = try translations("ru")
precondition(english.keys == russianTable.keys)
for (key, text) in english {
    let translation = russianTable[key]!
    precondition(!translation.isEmpty && !text.isEmpty)
    precondition(text.components(separatedBy: "%@").count == translation.components(separatedBy: "%@").count)
    precondition(Bundle.main.localizedString(forKey: key, value: nil, table: nil) == (russian ? translation : text))
}
for (title, name, _) in FileTemplate.builtIns {
    precondition(english[title] != nil && english[name] != nil)
}
let catalog = FormatCatalog(resources: resources, directory: directory)
let fm = FileManager.default
let menu = directory.appendingPathComponent("Menu.json")
let output = directory.appendingPathComponent(UUID().uuidString)
try fm.createDirectory(at: output, withIntermediateDirectories: true)
precondition(MenuGroup.hidden.title == (russian ? "Скрыты" : "Hidden"), "Language mismatch: \(MenuGroup.hidden.title)")
precondition(Bundle.main.object(forInfoDictionaryKey: "NSAppleEventsUsageDescription") as? String ==
             (russian ? "FinderCreate использует Finder для перехода по пути, выбора и переименования нового файла." :
                        "FinderCreate uses Finder to open folders, select files, and rename new files."))
if !fm.fileExists(atPath: menu.path) {
    let old = """
    [{"id":"builtin/excel.xlsx","group":"hidden","title":"Мой отчёт","name":"Новая книга"},
     {"id":"builtin/text.txt","group":"option","title":"Создать текстовый документ","name":"Notes"}]
    """
    try Data(old.utf8).write(to: menu)
}
let before = try Data(contentsOf: menu)
let rows = catalog.rows()
let after = try Data(contentsOf: menu)
precondition(before == after)
precondition(rows[0].group == .hidden && rows[0].file.title == "Мой отчёт")
precondition(rows[0].file.name == (russian ? "Новая книга" : "Untitled Workbook"))
precondition(rows[1].file.name == "Notes" && rows[1].group == .option)
precondition(rows[1].file.title == (russian ? "Создать текстовый документ" : "New Text File"))
precondition(rows.filter { !$0.custom }.count == 10)
for row in rows {
    let file = row.file
    let first = try file.create(in: output)
    precondition(fm.contentsEqual(atPath: first.path, andPath: file.source.path))
    let marker = Data("keep".utf8)
    try marker.write(to: first)
    let second = try file.create(in: output)
    precondition(second.deletingPathExtension().lastPathComponent == file.name + " (2)")
    let unchanged = try Data(contentsOf: first)
    precondition(unchanged == marker && fm.contentsEqual(atPath: second.path, andPath: file.source.path))
}
if rows.count == 10 {
    let input = output.appendingPathComponent("Новая книга.md")
    try Data("custom".utf8).write(to: input)
    _ = try catalog.add(input, group: .always)
} else {
    try catalog.save(rows)
}
let custom = catalog.rows().filter(\.custom)
precondition(custom.count == 1 && custom[0].file.title == "Новая книга" && custom[0].file.name == "Новая книга")
print("\(language): catalog, templates, collisions and custom names passed")
