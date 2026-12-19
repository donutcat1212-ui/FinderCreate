import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers

final class PreferencesModel: ObservableObject {
    let catalog: FormatCatalog
    @Published private(set) var rows: [CatalogRow]
    @Published var selected: String?
    @Published var errorText: String?
    @Published var login = SMAppService.mainApp.status
    @Published var trusted = AXIsProcessTrusted()
    var changedStatusIcon: (() -> Void)?

    init(catalog: FormatCatalog) { self.catalog = catalog; rows = catalog.rows() }

    func refresh() {
        rows = catalog.rows()
        trusted = AXIsProcessTrusted()
        login = SMAppService.mainApp.status
    }

    func setLogin(_ value: Bool) {
        do {
            if value { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            UserDefaults.standard.set(true, forKey: "configuredLogin")
        } catch { errorText = error.localizedDescription }
        login = SMAppService.mainApp.status
    }

    func move(_ id: String, to group: MenuGroup, before: String? = nil) {
        guard id != before, var row = rows.first(where: { $0.id == id }) else { return }
        var list = rows.filter { $0.id != id }
        row.group = group
        list.insert(row, at: list.firstIndex(where: { $0.id == before }) ?? list.endIndex)
        persist(list)
    }

    func edit(_ id: String, title: String, name: String) {
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return }
        guard FormatCatalog.validName(name), !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorText = String(localized: "Enter a menu label and file name. File names can’t contain a slash or colon."); return
        }
        var list = rows
        list[i].file.title = title
        list[i].file.name = name
        persist(list)
    }

    private func persist(_ list: [CatalogRow]) {
        do { try catalog.save(list); rows = list } catch { errorText = error.localizedDescription }
    }

    func add(_ urls: [URL], to group: MenuGroup, before: String? = nil) {
        var failures: [String] = []
        for url in urls {
            do {
                let id = try catalog.add(url, group: group)
                rows = catalog.rows()
                if let before { move(id, to: group, before: before) }
                selected = id
            } catch { failures.append(url.lastPathComponent + " — " + error.localizedDescription) }
        }
        if !failures.isEmpty { errorText = failures.joined(separator: "\n") }
    }

    func pick(_ group: MenuGroup, replace: CatalogRow? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = replace == nil
        panel.prompt = replace == nil ? String(localized: "Add") : String(localized: "Replace")
        guard panel.runModal() == .OK else { return }
        if let replace, let file = panel.url {
            do { try catalog.replace(replace, with: file); refresh() } catch { errorText = error.localizedDescription }
        } else { add(panel.urls, to: group) }
    }
}

private let rowType = "local.george.findercreate.menu-row"

private struct FormatDrop: DropDelegate {
    let model: PreferencesModel
    let group: MenuGroup
    let before: String?
    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: info.hasItemsConforming(to: [rowType]) ? .move : .copy)
    }
    func performDrop(info: DropInfo) -> Bool {
        if let item = info.itemProviders(for: [rowType]).first {
            item.loadDataRepresentation(forTypeIdentifier: rowType) { data, _ in
                if let data, let id = String(data: data, encoding: .utf8) {
                    DispatchQueue.main.async { model.move(id, to: group, before: before) }
                }
            }
            return true
        }
        let items = info.itemProviders(for: [UTType.fileURL.identifier])
        for item in items {
            item.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                if let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL {
                    DispatchQueue.main.async { model.add([url], to: group, before: before) }
                }
            }
        }
        return !items.isEmpty
    }
}

struct PreferencesView: View {
    @ObservedObject var model: PreferencesModel
    @AppStorage("showStatusItem") private var showStatus = true
    @AppStorage("renameNewFile") private var rename = true
    private let sections = [String(localized: "General"), String(localized: "New File Menu"), String(localized: "Finder Path")]
    @State private var section = 0
    @State private var title = ""
    @State private var stem = ""
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(sections.enumerated()), id: \.offset) { i, name in
                    Button {
                        section = i
                    } label: {
                        Label(name, systemImage: ["gearshape", "doc.badge.plus", "point.forward.to.point.capsulepath"][i])
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 9).frame(height: 32)
                            .background(section == i ? Color.accentColor.opacity(0.17) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain)
                }
                Spacer()
            }.padding(12).frame(width: 172).background(.bar)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                Text(sections[section]).font(.title2.bold())
                if section == 0 {
                    Form {
                        Toggle(String(localized: "Open at login"), isOn: Binding(get: { model.login == .enabled || model.login == .requiresApproval }, set: model.setLogin))
                        if model.login == .requiresApproval {
                            Button(String(localized: "Open Login Items…")) { SMAppService.openSystemSettingsLoginItems() }
                        }
                        Toggle(String(localized: "Show menu bar icon"), isOn: $showStatus).onChange(of: showStatus) { _, _ in model.changedStatusIcon?() }
                        Toggle(String(localized: "Rename new files immediately"), isOn: $rename)
                        Section(String(localized: "macOS Permissions")) {
                            LabeledContent(String(localized: "Accessibility"), value: model.trusted ? String(localized: "Allowed") : String(localized: "Required for Finder"))
                            if !model.trusted {
                                Button(String(localized: "Open Accessibility Settings…")) {
                                    _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
                                }
                            }
                        }
                    }.formStyle(.grouped)
                } else if section == 1 {
                    HStack {
                        Text(String(localized: "Drag formats between groups or add your own file.")).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button { model.pick(model.rows.first { $0.id == model.selected }?.group ?? .always) } label: {
                            Image(systemName: "plus")
                        }.help(String(localized: "Add Template")).accessibilityLabel(String(localized: "Add Template"))
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(MenuGroup.allCases) { group in
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(group.title).font(.headline).padding(.horizontal, 8).padding(.vertical, 5)
                                    ForEach(model.rows.filter { $0.group == group }) { row in
                                        HStack {
                                            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                                            Text(row.file.title).lineLimit(1)
                                            Spacer()
                                            Text(row.file.source.pathExtension).foregroundStyle(.secondary)
                                        }.padding(.horizontal, 8).frame(height: 27)
                                            .background(model.selected == row.id ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 5))
                                            .contentShape(Rectangle())
                                            .onTapGesture { model.selected = row.id }
                                            .onDrag {
                                                model.selected = row.id
                                                let provider = NSItemProvider()
                                                provider.registerDataRepresentation(forTypeIdentifier: rowType, visibility: .ownProcess) { finish in
                                                    finish(Data(row.id.utf8), nil); return nil
                                                }
                                                return provider
                                            }
                                            .onDrop(of: [rowType, UTType.fileURL.identifier], delegate: FormatDrop(model: model, group: group, before: row.id))
                                    }
                                    Color.clear.frame(height: 10)
                                }.padding(4).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                                    .onDrop(of: [rowType, UTType.fileURL.identifier], delegate: FormatDrop(model: model, group: group, before: nil))
                            }
                        }
                    }
                    if let row = model.rows.first(where: { $0.id == model.selected }) {
                        Divider()
                        Grid(alignment: .leading) {
                            GridRow { Text(String(localized: "Menu label")); TextField(String(localized: "Label"), text: $title) }
                            GridRow { Text(String(localized: "File name")); HStack { TextField(String(localized: "Name"), text: $stem); Text(row.file.source.pathExtension.isEmpty ? "" : "." + row.file.source.pathExtension).foregroundStyle(.secondary) } }
                        }
                        HStack {
                            Menu(String(localized: "Move to")) { ForEach(MenuGroup.allCases) { g in Button(g.title) { model.move(row.id, to: g) } } }
                                .fixedSize()
                            if row.custom { Button(String(localized: "Replace Template…")) { model.pick(row.group, replace: row) } }
                            Spacer()
                            Button(String(localized: "Save")) { model.edit(row.id, title: title, name: stem) }
                                .disabled(title == row.file.title && stem == row.file.name)
                        }
                        .onAppear { title = row.file.title; stem = row.file.name }
                        .onChange(of: row.id) { _, _ in title = row.file.title; stem = row.file.name }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        Label(String(localized: "Click an empty area of the Finder path bar."), systemImage: "cursorarrow.click")
                        Text(String(localized: "The full path is selected. If the bar is full, hold Option and click the last segment."))
                        Divider()
                        LabeledContent(String(localized: "Copy the selected path"), value: "⌘C")
                        LabeledContent(String(localized: "Open the folder or select the file"), value: "Return")
                        LabeledContent(String(localized: "Restore the path bar"), value: "Esc")
                        Text(String(localized: "Select one item to see its path. With multiple items or no selection, the bar shows the current folder.")).foregroundStyle(.secondary)
                    }.padding(14).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
                }
                if let error = model.errorText {
                    HStack { Text(error).foregroundStyle(.red).font(.callout); Spacer(); Button(String(localized: "Close")) { model.errorText = nil } }
                }
                if section != 1 { Spacer() }
            }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.frame(minWidth: 710, minHeight: 470)
    }
}
