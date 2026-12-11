import SwiftUI

final class SettingsModel: ObservableObject {
    @Published var paths: [String] = []
    @Published var enabled = false
    @Published var disabled = Set<String>()
    @Published var order: [String] = []
    @Published var tags: [String] = []
    func reload() {
        disabled = disabledCommands(host: true)
        order = MenuLists.order.read(host: true)
        tags = MenuLists.tags.read(host: true)
    }
    func binding(_ cmd: Command) -> Binding<Bool> {
        menuSetting(cmd.rawValue, inverted: true)
    }
    func menuSetting(_ key: String, inverted: Bool = false) -> Binding<Bool> {
        Binding(get: { self.disabled.contains(key) != inverted }, set: { on in
            var next = self.disabled
            if on != inverted { next.insert(key) } else { next.remove(key) }
            do {
                let file = switchesFile(host: true)
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(next).write(to: file, options: .atomic)
                self.disabled = next
            } catch { showOperationError(error) }
        })
    }
}

private enum SectionID: String, CaseIterable {
    case create = "新建文件", zip = "压缩与解压", actions = "文件操作", folders = "常用文件夹", terminal = "终端"
    var icon: String {
        switch self {
        case .create: return "doc.badge.plus"
        case .zip: return "archivebox"
        case .actions: return "square.on.square"
        case .folders: return "folder"
        case .terminal: return "terminal"
        }
    }
}
private enum Scene: String, CaseIterable { case desktop = "桌面空白处", file = "选中文件", image = "选中图片", archive = "选中压缩包" }

private struct PreviewRowPositions: PreferenceKey {
    static var defaultValue: [Command: CGFloat] = [:]
    static func reduce(value: inout [Command: CGFloat], nextValue: () -> [Command: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, last in last })
    }
}

struct FolderSettings: View {
    @ObservedObject var model: SettingsModel
    let add: () -> Void
    let remove: (String) -> Void
    let reorder: (String, String) -> Void
    @State private var dragPrefix = UUID().uuidString + ":"
    @State private var dropTarget: String?
    let manage: () -> Void
    @AppStorage(openNewDocumentsKey) private var openNewDocuments = true
    @AppStorage(revealZIPOutputKey) private var revealZIPOutput = true
    @AppStorage(revealZIPContentsKey) private var revealZIPContents = true
    @State private var page = SectionID.create
    @State private var scene = Scene.desktop
    @State private var openPreview: Command? = .new
    @State private var previewRows: [Command: CGFloat] = [:]
    @State private var dragOrderScope = UUID()
    @State private var editingTags = false
    @State private var tagDraft = ""
    @AppStorage("previewPrimaryOnly") private var previewPrimaryOnly = false
    @AppStorage("showsMenuPreview") private var showsMenuPreview = true
    private var panel: Color { Color(nsColor: .controlBackgroundColor) }
    private var ink: Color { .accentColor }
    private func card<V: View>(_ v: V) -> some View {
        v.background(panel).clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.095)))
    }
    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 190)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    pageHeader
                    switch page {
                    case .create: createPage
                    case .zip:
                        Text("压缩优先使用已打开的 MacZip。未打开时，系统会直接创建 ZIP。").foregroundStyle(.secondary)
                        behaviorToggle("解压 ZIP 后在访达中选中",
                                       "开启时用系统解压并定位。关闭时优先使用已打开的 MacZip。",
                                       isOn: $revealZIPContents)
                        behaviorToggle("压缩后在访达中选中 ZIP",
                                       "适用于系统生成的 ZIP。", isOn: $revealZIPOutput)
                        rows([.zip,.unzip,.openArchive])
                    case .actions:
                        behaviorToggle("精简右键菜单", "将低频命令收进「更多操作」。",
                                       isOn: model.menuSetting(Command.compactKey))
                        if model.disabled.contains(Command.compactKey) {
                            card(DisclosureGroup("常驻项与排列顺序") {
                                Text("勾选后显示在一级菜单。拖动左侧手柄调整顺序。")
                                    .font(.caption).foregroundStyle(.secondary).padding(.bottom, 6)
                                ForEach(Command.ordered(model.order)) { cmd in
                                    Toggle(cmd.menuTitle, isOn: model.menuSetting(cmd.compactOverrideKey, inverted: cmd.compactDefault))
                                        .toggleStyle(.checkbox)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .modifier(DragOrder(id: cmd.rawValue, scope: dragOrderScope, move: reorderCommands))
                                }
                            }.padding(14))
                        }
                        rows([.path,.name,.nameWithoutExtension,.copy,.move,.cut,.rename,.folders,.folderAndMove,
                              .imageJPEG,.resizeImages,.imagesPDF,.totalSize,.copyList,.tagItems])
                        card(HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("常用访达标签").fontWeight(.medium)
                                Text(model.tags.isEmpty ? "未设置常用标签" : model.tags.joined(separator: "、"))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer()
                            Button("编辑…") {
                                tagDraft = model.tags.joined(separator: "\n")
                                editingTags = true
                            }
                        }.padding(14))
                    case .folders:
                        rows([.favorite])
                        HStack { Text("收藏位置").font(.headline); Spacer(); Button(action: add) { Label("添加…",systemImage:"plus") } }
                        card(VStack(spacing: 0) {
                            if model.paths.isEmpty { Label("还没有收藏的文件夹", systemImage: "folder").foregroundStyle(.secondary).padding(20) }
                            ForEach(model.paths,id: \.self) { path in
                                HStack {
                                    Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                                        .frame(width: 24, height: 30).contentShape(Rectangle())
                                        .help("上下拖动以调整顺序")
                                        .accessibilityLabel("拖动排序 " + fm.displayName(atPath: path))
                                        .draggable(dragPrefix + path)
                                    Image(nsImage: NSWorkspace.shared.icon(forFile:path)).resizable().frame(width:32,height:32)
                                    VStack(alignment:.leading) {
                                        Text(fm.displayName(atPath:path))
                                        Text((path as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                    }; Spacer()
                                    Button { remove(path) } label: { Image(systemName:"minus.circle") }.buttonStyle(.borderless).accessibilityLabel("移除" + fm.displayName(atPath:path))
                                }.padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 46).contentShape(Rectangle())
                                .background(dropTarget == path ? Color.accentColor.opacity(0.15) : .clear)
                                .dropDestination(for: String.self) { items, _ in
                                    guard let item = items.first, item.hasPrefix(dragPrefix) else { return false }
                                    let source = String(item.dropFirst(dragPrefix.count))
                                    guard model.paths.contains(source) else { return false }
                                    reorder(source, path)
                                    return true
                                } isTargeted: { active in
                                    if active { dropTarget = path }
                                    else if dropTarget == path { dropTarget = nil }
                                }
                                if path != model.paths.last { Divider() }
                            }
                        }.frame(maxWidth:.infinity))
                    case .terminal: rows([.terminal])
                    }
                }.padding(24).frame(maxWidth: .infinity, alignment:.leading)
            }.frame(maxWidth:.infinity, maxHeight:.infinity)
            if showsMenuPreview {
                Divider()
                preview.frame(width: previewPrimaryOnly ? 232 : 408)
            }
        }.frame(minWidth:1000,minHeight:530).background(Color(nsColor:.windowBackgroundColor))
            .sheet(isPresented: $editingTags) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("常用访达标签").font(.headline)
                    Text("每行输入一个标签。可使用访达里的标签名称。").font(.callout).foregroundStyle(.secondary)
                    TextEditor(text: $tagDraft).frame(height: 145).border(Color(nsColor: .separatorColor))
                        .accessibilityLabel("常用标签列表")
                    HStack {
                        Spacer()
                        Button("取消") { editingTags = false }.keyboardShortcut(.cancelAction)
                        Button("保存", action: saveTagList).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    }
                }.padding(20).frame(width: 390)
            }
            .onChange(of: page) { section in
                openPreview = section == .create ? .new : nil
                switch section {
                case .zip: scene = .archive
                case .actions: scene = .file
                default: scene = .desktop
                }
            }
    }
    private func reorderCommands(_ source: String, _ target: String) -> Bool {
        var order = Command.ordered(model.order).map(\.rawValue)
        guard placeBeforeTarget(source, target: target, in: &order) else { return false }
        do {
            try MenuLists.order.save(order)
            model.order = order
            return true
        } catch { showOperationError(error); return false }
    }

    private func saveTagList() {
        var seen = Set<String>()
        let tags = tagDraft.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        do {
            try MenuLists.tags.save(tags)
            model.tags = tags
            editingTags = false
        } catch { showOperationError(error) }
    }

    private var pageHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: page.icon)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 42, height: 42)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            Text(page.rawValue).font(.system(size: 25, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button {
                showsMenuPreview.toggle()
            } label: {
                Label(showsMenuPreview ? "隐藏菜单预览" : "显示菜单预览", systemImage: "sidebar.right")
                    .labelStyle(.iconOnly)
            }
            .help(showsMenuPreview ? "隐藏菜单预览" : "显示菜单预览")
        }
        .padding(.bottom, 5)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 37, height: 37).accessibilityHidden(true)
                Text("右键拓展").font(.system(size: 16, weight: .semibold))
            }
            .padding(.horizontal, 13).padding(.top, 13).padding(.bottom, 7)
            List(selection: $page) {
                ForEach(SectionID.allCases, id: \.self) { section in
                    Label(section.rawValue, systemImage: section.icon).tag(section)
                }
            }.listStyle(.sidebar)
            Divider()
            Button(action: manage) {
                HStack(spacing: 7) {
                    Image(systemName: model.enabled ? "checkmark.circle.fill" : "exclamationmark.circle")
                        .foregroundStyle(model.enabled ? Color.green : Color.orange)
                    Text(model.enabled ? "访达扩展已启用" : "启用访达扩展")
                    Spacer()
                    Image(systemName: "gearshape").foregroundStyle(.secondary)
                }.padding(.horizontal, 16).padding(.vertical, 12).contentShape(Rectangle())
            }.buttonStyle(.plain).font(.callout).help("管理访达扩展")
        }.background(.regularMaterial)
    }
    private func behaviorToggle(_ title: String, _ detail: String, isOn: Binding<Bool>) -> some View {
        card(Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch).padding(14))
    }
    private func toggle(_ cmd: Command) -> some View {
        Toggle(cmd.label.0,isOn:model.binding(cmd)).toggleStyle(.switch).labelsHidden().controlSize(.small).accessibilityLabel(cmd.label.0)
    }
    private var createPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            behaviorToggle("新建后自动打开办公文档",
                           "关闭时，在访达中选中新建的文件。",
                           isOn: $openNewDocuments)
            Text("右键菜单中的文件格式").font(.headline).accessibilityAddTraits(.isHeader)
            rows(Command.formats)
        }
    }
    private func rows(_ commands: [Command]) -> some View {
        card(VStack(spacing:0) {
            ForEach(commands) { cmd in
                HStack(spacing:12) {
                    Image(systemName: cmd.label.1).frame(width: 22).foregroundStyle(ink).accessibilityHidden(true)
                    Text(cmd == .cut ? "剪切与粘贴" : cmd.menuTitle)
                    if Command.formats.contains(cmd) {
                        Text("." + cmd.rawValue).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer(); toggle(cmd)
                }.padding(.horizontal,14).frame(minHeight: 46)
                if cmd != commands.last { Divider().padding(.leading,48) }
            }
        })
    }
    private func previewLine(_ title: String, icon: String, submenu: Bool = false, active: Bool = false) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon).frame(width: 15)
            Text(title).lineLimit(1).help(title)
            Spacer(minLength: 0)
            if submenu { Image(systemName: "chevron.right").font(.caption2) }
        }.font(.system(size: 12)).padding(.horizontal, 7).frame(height: 25)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(active ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
            .background(active ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
    }

    private func submenuPreview(_ command: Command, extras: [Command]) -> some View {
        ScrollView {
            card(VStack(spacing: 1) {
                if command == .new {
                    previewLine(Command.named.menuTitle, icon: Command.named.label.1)
                    Divider().padding(.vertical, 3)
                    ForEach(Command.formats.filter { !model.disabled.contains($0.rawValue) }) { cmd in
                        previewLine(cmd.menuTitle, icon: cmd.label.1)
                    }
                } else if command == .tagItems {
                    ForEach(model.tags, id: \.self) { tag in previewLine(tag, icon: "tag") }
                    if !model.tags.isEmpty { Divider().padding(.vertical, 3) }
                    previewLine("其他标签…", icon: "tag")
                } else if command.usesPlaces {
                    ForEach(model.paths, id: \.self) { path in
                        previewLine(fm.displayName(atPath: path), icon: placeSymbol(path))
                    }
                    if !model.paths.isEmpty { Divider().padding(.vertical, 3) }
                    previewLine("其他文件夹…", icon: "folder.badge.plus")
                } else {
                    ForEach(extras) { cmd in previewLine(cmd.nestedMenuTitle, icon: cmd.label.1) }
                }
            }.padding(5)).padding(1)
        }.frame(width: 176)
    }

    private func previewCommand(_ cmd: Command) -> some View {
        let opens = cmd == .new || cmd.usesPlaces || cmd == .more || cmd == .tagItems
        return Button {
            openPreview = opens ? cmd : nil
        } label: {
            previewLine(cmd.menuTitle, icon: cmd.label.1, submenu: opens, active: openPreview == cmd)
        }.buttonStyle(.plain)
            .onHover { inside in
                if inside && !previewPrimaryOnly { openPreview = opens ? cmd : nil }
            }
            .background(GeometryReader { row in
                Color.clear.preference(key: PreviewRowPositions.self,
                                       value: [cmd: row.frame(in: .named("previewMenus")).minY])
            })
    }

    private var preview: some View {
        let groups = Command.groups(disabled: model.disabled, selected: scene != .desktop,
                                    archive: scene == .archive, zipArchive: scene == .archive,
                                    hasFile: scene != .desktop, canPaste: NSPasteboard.general.availableType(from: [cutType]) != nil,
                                    canUndo: fm.fileExists(atPath: undoFile(host: true).path),
                                    canUndoRename: fm.fileExists(atPath: renameUndoFile(host: true).path),
                                    canRename: scene != .desktop, canConvert: scene == .image, canFileFolder: scene != .desktop, hasImages: scene == .image)
        let compact = model.disabled.contains(Command.compactKey)
        let primary = Command.primaryGroups(groups, settings: model.disabled, order: model.order)
        let extra = Command.flattenedExtras(groups, settings: model.disabled)
        let showsMore = compact && !extra.isEmpty
        return VStack(alignment: .leading, spacing: 12) {
            Label("菜单预览", systemImage: "cursorarrow")
                .font(.headline).accessibilityAddTraits(.isHeader)
            Picker("预览场景", selection: $scene) {
                ForEach(Scene.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden()
            Toggle("只预览一级菜单", isOn: $previewPrimaryOnly).toggleStyle(.checkbox).font(.caption)
            Divider().padding(.bottom, 2)
            GeometryReader { surface in
            HStack(alignment: .top, spacing: 5) {
                ScrollView {
                    card(VStack(spacing: 1) {
                        if groups.isEmpty { Text("此场景没有启用的命令").foregroundStyle(.secondary).padding(9) }
                        ForEach(primary.indices, id: \.self) { index in
                            if index > 0 { Divider().padding(.vertical, 3) }
                            ForEach(primary[index]) { cmd in previewCommand(cmd) }
                        }
                        if showsMore {
                            if !primary.isEmpty { Divider().padding(.vertical, 3) }
                            previewCommand(.more)
                        }
                    }.padding(5)).padding(1)
                }.frame(width: 195)
                if !previewPrimaryOnly, let command = openPreview,
                   (command == .more && showsMore) || primary.contains(where: { $0.contains(command) }) {
                    let rowY = min(max(previewRows[command] ?? 0, 0), max(surface.size.height - 112, 0))
                    submenuPreview(command, extras: extra).padding(.top, rowY)
                }
            }.coordinateSpace(name: "previewMenus")
                .onPreferenceChange(PreviewRowPositions.self) { previewRows = $0 }
            }
        }.padding(14).frame(maxHeight: .infinity, alignment: .topLeading).background(.thinMaterial)
    }
}
