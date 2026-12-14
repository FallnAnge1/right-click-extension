import SwiftUI
import FinderSync
import UniformTypeIdentifiers

final class SettingsModel: ObservableObject {
    @Published var reloading = false
    @Published var onboarding = false
    @Published var stagedCount = 0
    @Published var recent: [String] = []
    @Published var templates: [String] = []
    @Published var paths: [String] = []
    @Published var enabled = false
    @Published var disabled = Set<String>()
    @Published var familyOrder: [String] = []
    @Published var order: [String] = []
    func reload() {
        stagedCount = shelfCount(host: true)
        recent = availableRecent()
        templates = templateNames(host: true)
        disabled = disabledCommands(host: true)
        familyOrder = MenuLists.familyOrder.read(host: true)
        order = MenuLists.order.read(host: true)
    }
    func resetPreferences() throws {
        let files = [switchesFile(host: true), MenuLists.order.file(host: true), MenuLists.familyOrder.file(host: true)]
        try fm.createDirectory(at: files[0].deletingLastPathComponent(), withIntermediateDirectories: true)
        let originals = try files.map { fm.fileExists(atPath: $0.path) ? try Data(contentsOf: $0) : nil }
        do {
            for file in files { try Data("[]".utf8).write(to: file, options: .atomic) }
        } catch {
            for (file, original) in zip(files, originals) {
                if let original { try original.write(to: file, options: .atomic) }
            }
            throw error
        }
        for key in [renameNewKey, openNewDocumentsKey, revealZIPOutputKey, revealZIPContentsKey,
                    cleanZIPKey, "previewPrimaryOnly", "showsMenuPreview"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        reload()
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
                _ = preferenceStrings(file,host:true)
                self.disabled = next
            } catch { showOperationError(error) }
        })
    }
}

private enum SectionID: String, CaseIterable {
    case create = "新建文件", zip = "压缩与解压", actions = "文件操作", folders = "常用文件夹", terminal = "终端", general = "通用", about = "关于"
    var icon: String {
        switch self {
        case .create: return "doc.badge.plus"
        case .zip: return "archivebox"
        case .actions: return "square.on.square"
        case .folders: return "folder"
        case .terminal: return "terminal"
        case .general: return "gearshape"
        case .about: return "info.circle"
        }
    }
}
private enum Scene: String, CaseIterable { case desktop = "桌面空白处", folder = "选中文件夹", file = "选中文件", many = "多选文件", single = "单张图片", image = "多选图片", mixed = "图片与文档", otherArchive = "其他压缩包", archive = "ZIP 压缩包" }

private struct PreviewRowPositions: PreferenceKey {
    static var defaultValue: [Command: CGFloat] = [:]
    static func reduce(value: inout [Command: CGFloat], nextValue: () -> [Command: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, last in last })
    }
}

struct FolderSettings: View {
    @ObservedObject private var software = SoftwareUpdates.shared
    @ObservedObject var model: SettingsModel
    let add: () -> Void
    let remove: (String) -> Void
    let reorder: (String, String) -> Void
    @State private var dragPrefix = UUID().uuidString + ":"
    @State private var dropTarget: String?
    let manage: () -> Void
    let exportConfig: () -> Void
    let importConfig: () -> Void
    let reloadPlugin: () -> Void
    @State private var familyScope = UUID()
    @State private var resetting = false
    @AppStorage(cleanZIPKey) private var cleanZIP = false
    @AppStorage(renameNewKey) private var renameNew = true
    @AppStorage(openNewDocumentsKey) private var openNewDocuments = true
    @AppStorage(revealZIPOutputKey) private var revealZIPOutput = true
    @AppStorage(revealZIPContentsKey) private var revealZIPContents = true
    @State private var page = SectionID.create
    @State private var scene = Scene.desktop
    @State private var optionPreview = false
    @State private var editingOrder = false
    @State private var openPreview: Command? = .new
    @State private var previewRows: [Command: CGFloat] = [:]
    @State private var dragOrderScope = UUID()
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
                        behaviorToggle("兼容 Windows", "开启后统一使用系统 ZIP，过滤 .DS_Store、__MACOSX 和 ._ 资源文件。关闭时普通压缩优先使用已打开的 MacZip。", isOn: $cleanZIP)
                        behaviorToggle("解压 ZIP 后在访达中选中",
                                       "开启时用系统解压并定位。关闭时优先使用已打开的 MacZip。",
                                       isOn: $revealZIPContents)
                        behaviorToggle("压缩后在访达中选中 ZIP",
                                       "适用于系统生成的 ZIP。", isOn: $revealZIPOutput)
                        Text("多选时可分别压缩，系统会为每一项生成独立 ZIP。").font(.callout).foregroundStyle(.secondary)
                        rows([.zip,.zipCopy,.zipAirDrop,.separateZIP,.unzip])
                    case .actions:
                        behaviorToggle("智能右键菜单", "优先显示图片工具，混选文档时隐藏图片操作。选中压缩包时减少重复压缩选项。", isOn: model.menuSetting("allContexts", inverted: true))
                        behaviorToggle("按住 ⌥ 显示更多操作", "按住 Option 再右键，临时展开精简菜单并显示新建、文件清单等已启用的操作。", isOn: model.menuSetting("disableOption", inverted: true))
                        familyControls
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
                        behaviorToggle("重名时询问", "复制或移动时可保留两者、跳过或替换。关闭后自动保留两者。", isOn: model.menuSetting("keepBoth", inverted: true))
                        behaviorToggle("最近使用目录", "在复制到、移动到中显示最近 5 个目标目录。", isOn: model.menuSetting("noRecent", inverted: true))
                        Button("清空最近目录") {
                            do { try MenuLists.recent.save([]); model.reload() }
                            catch { showOperationError(error) }
                        }
                        rows([.airDrop,.shelf,.backup,.path,.name,.nameWithoutExtension,.copy,.move,.cut,.rename,.folders,.folderAndMove,
                              .ocr,.stitch,.limitJPEG,.convertImage,.resizeImages,.imagesPDF,.totalSize,.copyList])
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
                    case .general: generalPage
                    case .about: aboutPage
                    }
                }.padding(24).frame(maxWidth: .infinity, alignment:.leading)
            }.frame(maxWidth:.infinity, maxHeight:.infinity)
            if showsMenuPreview && page != .general && page != .about {
                Divider()
                preview.frame(width: previewPrimaryOnly ? 232 : 408)
            }
        }.frame(minWidth:1000,minHeight:530).background(Color(nsColor:.windowBackgroundColor))
            .sheet(isPresented: $model.onboarding) { welcome }
            .onChange(of: model.enabled) { enabled in
                if enabled && model.onboarding { finishIntro() }
            }
            .alert("恢复默认设置？", isPresented: $resetting) {
                Button("取消", role: .cancel) {}
                Button("恢复默认设置", role: .destructive) {
                    do { try model.resetPreferences() } catch { showOperationError(error) }
                }
            } message: {
                Text("重置菜单开关、排列顺序和操作偏好。保留常用目录、模板、暂存区和撤销记录。")
            }
            .onChange(of: page) { section in
                openPreview = section == .create ? .new : nil
                switch section {
                case .zip: scene = .many; openPreview = .archives
                case .actions: scene = .image
                default: scene = .desktop
                }
            }
    }
    private func finishIntro() {
        UserDefaults.standard.set(true,forKey:"introSeen")
        model.onboarding = false
    }

    private var welcome: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 68,height: 68)
            Text("在访达中启用右键拓展").font(.title2.bold())
            Text("打开系统设置，在访达扩展中勾选「右键拓展」。回到桌面，右键点按空白处即可新建文件。")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).fixedSize(horizontal:false, vertical:true)
            HStack {
                Button("稍后设置",action:finishIntro).keyboardShortcut(.cancelAction)
                Button("打开系统设置",action:manage).keyboardShortcut(.defaultAction)
            }
        }.padding(28).frame(width: 390)
    }

    private var generalPage: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("访达扩展").font(.headline)
            card(HStack {
                Label(model.enabled ? "已启用" : "未启用", systemImage:model.enabled ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .foregroundStyle(model.enabled ? Color.green : Color.orange)
                Spacer()
                Button("设置指引") { model.onboarding = true }
                Button(model.reloading ? "正在重新加载…" : "重新加载扩展",action:reloadPlugin)
                    .disabled(model.reloading)
            }.padding(16))
            Text("设置迁移").font(.headline)
            card(VStack(alignment:.leading,spacing:12) {
                Text("导出菜单开关、分组顺序、操作偏好和常用目录路径。换机后可重新选择失效的目录。")
                    .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                HStack {
                    Button("导入设置…",action:importConfig)
                    Button("导出设置…",action:exportConfig)
                    Spacer()
                    Button("恢复默认设置…") { resetting = true }
                }
            }.padding(16))
        }.frame(maxWidth:600,alignment:.leading)
    }

    private var aboutPage: some View {
        VStack(spacing:14) {
            Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:88,height:88)
            Text("右键拓展").font(.title.bold())
            Text("版本 " + (Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""))
                .foregroundStyle(.secondary)
            card(VStack(spacing:12) {
                UpdatePanel()
                Divider()
                LabeledContent("开发者",value:"FallnAnge1")
                Divider()
                LabeledContent("GitHub") {
                    Link("FallnAnge1/right-click-extension",destination:URL(string:"https://github.com/FallnAnge1/right-click-extension")!)
                }
            }.padding(16))
        }.frame(maxWidth:460).frame(maxWidth:.infinity).padding(.top,24)
    }

    private var familyControls: some View {
        card(VStack(alignment: .leading, spacing: 10) {
            Text("菜单分组").font(.headline)
            Text("拖动调整分组顺序。关闭分组后，组内命令会展开显示。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(Command.familyOrder(model.familyOrder)) { parent in
                Toggle(isOn: model.menuSetting(parent.ungroupKey, inverted: true)) {
                    HStack {
                        Image(nsImage: menuIcon(parent.label.1))
                        Text(parent.menuTitle)
                        Spacer()
                    }
                }.toggleStyle(.switch).controlSize(.small)
                    .modifier(DragOrder(id: parent.rawValue, scope: familyScope) { source, target in
                        var order = Command.familyOrder(model.familyOrder).map(\.rawValue)
                        guard placeBeforeTarget(source, target: target, in: &order) else { return false }
                        do {
                            order += model.familyOrder.filter { $0.hasPrefix("sort.") && !$0.hasPrefix("sort.root.") }
                            try MenuLists.familyOrder.save(order)
                            model.familyOrder = order
                            return true
                        } catch { showOperationError(error); return false }
                    })
            }
        }.padding(14))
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
            if page != .general && page != .about {
                Button { showsMenuPreview.toggle() } label: {
                    Image(systemName: "sidebar.right")
                }.help(showsMenuPreview ? "隐藏菜单预览" : "显示菜单预览")
            }
        }
        .padding(.bottom, 5)
    }

    @State private var refreshAngle = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 37, height: 37).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("右键拓展").font(.system(size: 16, weight: .semibold))
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        Text(software.available == nil ? "版本 \(version)" : "有新版本 · 查看关于").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 13).padding(.top, 13).padding(.bottom, 7)
            List(selection: $page) {
                Section("右键菜单") {
                    ForEach([SectionID.create,.zip,.actions,.folders,.terminal], id: \.self) { section in
                        Label(section.rawValue, systemImage: section.icon).tag(section)
                    }
                }
                Section("应用") {
                    ForEach([SectionID.general,.about], id: \.self) { section in
                        Label(section.rawValue, systemImage: section.icon).tag(section)
                    }
                }
            }.listStyle(.sidebar)
            Divider()
            if !model.enabled {
                Text("打开系统设置，在访达扩展中勾选「右键拓展」，再返回检查。")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14)
            }
            HStack(spacing: 3) {
                Button(action: manage) {
                    HStack(spacing: 6) {
                        Image(systemName: model.enabled ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(model.enabled ? Color.green : Color.orange)
                        Text(model.enabled ? "访达扩展已启用" : "启用访达扩展")
                            .font(.callout.weight(.medium)).lineLimit(1)
                    }
                }.buttonStyle(.plain).help("管理访达扩展")
                Spacer(minLength: 0)
                Button {
                    model.enabled = FIFinderSyncController.isExtensionEnabled
                    if !reduceMotion {
                        withAnimation(.easeInOut(duration: 0.45)) { refreshAngle += 360 }
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .rotationEffect(.degrees(refreshAngle))
                        .frame(width: 24, height: 26).contentShape(Rectangle())
                }.help("重新检测访达扩展").accessibilityLabel("重新检测访达扩展")
                Button(action: manage) {
                    Image(systemName: "gearshape")
                        .frame(width: 24, height: 26).contentShape(Rectangle())
                }.help("管理访达扩展").accessibilityLabel("管理访达扩展")
            }
            .buttonStyle(.borderless).tint(.secondary)
            .font(.system(size: 13, weight: .medium))
            .padding(.leading, 14).padding(.trailing, 9).padding(.vertical, 10)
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
            behaviorToggle("新建后重命名", "自动选中文件名，按回车确认，按 Esc 保留原名。", isOn: $renameNew)
            behaviorToggle("新建后自动打开办公文档",
                           "关闭时，在访达中选中新建的文件。",
                           isOn: $openNewDocuments)
            Text("右键菜单中的文件格式").font(.headline).accessibilityAddTraits(.isHeader)
            rows(Command.formats + [.pasteFile])
            card(VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("我的模板").font(.headline)
                    Spacer()
                    Button("添加模板…", action: importTemplates)
                }
                Text("导入 Word、Excel、PowerPoint 或 TXT 副本，保留原有内容和格式。")
                    .font(.callout).foregroundStyle(.secondary)
                ForEach(model.templates, id: \.self) { name in
                    Divider()
                    HStack {
                        Label(name, systemImage: "doc.on.doc").lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button {
                            do {
                                try fm.trashItem(at: templateDirectory(host: true).appendingPathComponent(name), resultingItemURL: nil)
                                model.reload()
                            } catch { showOperationError(error) }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).help("将模板副本移到废纸篓")
                    }
                }
            }.padding(14))
        }
    }
    private func importTemplates() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = Command.formats.compactMap { UTType(filenameExtension: $0.rawValue) }
        picker.allowsMultipleSelection = true
        picker.prompt = "添加模板"
        guard picker.runModal() == .OK else { return }
        defer { model.reload() }
        do {
            let folder = templateDirectory(host: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in picker.urls {
                guard Command.formats.contains(where: { $0.rawValue == file.pathExtension.lowercased() }),
                      !file.lastPathComponent.hasPrefix(".") else { throw failure("请选择 TXT、DOCX、XLSX 或 PPTX 文件。") }
                try copyDocument(file, into: folder)
            }
        } catch { showOperationError(error) }
    }
    private func rows(_ commands: [Command]) -> some View {
        card(VStack(spacing:0) {
            ForEach(commands) { cmd in
                HStack(spacing:12) {
                    Image(nsImage: menuIcon(cmd.label.1)).frame(width: 22).accessibilityHidden(true)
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
            Image(nsImage: menuIcon(icon)).frame(width: 16, height: 16)
            Text(title).lineLimit(1).help(title)
            Spacer(minLength: 0)
            if submenu { Image(systemName: "chevron.right").font(.caption2) }
        }.font(.system(size: 12)).padding(.horizontal, 7).frame(height: 25)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(active ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
            .background(active ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
    }

    private func ordering(_ scope: String, _ keys: [String], _ source: String, _ target: String) -> Bool {
        let prefix = "sort." + scope + "."
        var visible = keys
        guard placeBeforeTarget(source,target:target,in:&visible) else { return false }
        var order = model.familyOrder
        for id in keys where !order.contains(prefix + id) { order.append(prefix + id) }
        let ids = Set(keys.map { prefix + $0 })
        var next = visible.makeIterator()
        for i in order.indices where ids.contains(order[i]) {
            if let key = next.next() { order[i] = prefix + key }
        }
        do { try MenuLists.familyOrder.save(order); model.familyOrder = order; return true }
        catch { showOperationError(error); return false }
    }

    @ViewBuilder private func editable<V: View>(_ row: V, scope: String, key: String, keys: [String]) -> some View {
        if editingOrder && keys.count > 1 {
            row.modifier(DragOrder(id:scope + ":" + key, scope:dragOrderScope) { source,target in
                let prefix = scope + ":"
                guard source.hasPrefix(prefix) else { return false }
                return ordering(scope,keys,String(source.dropFirst(prefix.count)),String(target.dropFirst(prefix.count)))
            })
        } else { row }
    }

    private func submenuPreview(_ sections: [[MenuEntry]], parent: Command) -> some View {
        ScrollView {
            card(VStack(spacing: 1) {
                ForEach(sections.indices, id: \.self) { section in
                    if section > 0 { Divider().padding(.vertical, 3) }
                    ForEach(sections[section].indices, id: \.self) { index in
                        let entry = sections[section][index]
                        editable(previewLine(entry.title, icon: entry.symbol), scope:parent.rawValue, key:entry.sortID,
                                 keys:parent.usesPlaces ? [] : sections.flatMap { $0 }.map(\.sortID))
                    }
                }
            }.padding(5)).padding(1)
        }.frame(width: 176)
    }

    private func previewCommand(_ cmd: Command, layout: MenuLayout) -> some View {
        let opens = layout.children[cmd] != nil
        return Button {
            openPreview = opens ? cmd : nil
        } label: {
            previewLine(layout.entry(cmd).title, icon: cmd.label.1, submenu: opens, active: openPreview == cmd)
        }.buttonStyle(.plain)
            .onHover { inside in
                if inside && !editingOrder && !previewPrimaryOnly { openPreview = opens ? cmd : nil }
            }
            .background(GeometryReader { row in
                Color.clear.preference(key: PreviewRowPositions.self,
                                       value: [cmd: row.frame(in: .named("previewMenus")).minY])
            })
    }

    private var preview: some View {
        let multiple = scene == .many || scene == .image || scene == .mixed
        let file = scene != .desktop && scene != .folder
        let format = clipboardFormat(.general)
        let count = model.stagedCount
        let settings = Command.menuSettings(model.disabled,option:optionPreview)
        let groups = Command.groups(disabled: settings, selected: scene != .desktop,
                                    zipArchive: scene == .archive, archiveOnly: scene == .otherArchive,
                                    hasFile: file, canPaste: NSPasteboard.general.availableType(from: [cutType]) != nil,
                                    folderTarget: scene == .folder, canUndo: usableJournal(undoFile(host:true)),
                                    canUndoRename: usableJournal(renameUndoFile(host:true)),
                                    canBookmark: scene == .folder, canRename: multiple, hasExtension: file, canFileFolder: file, hasImages: scene == .image || scene == .single,
                                    multiple: multiple, clipboard: format != nil, templates: !model.templates.isEmpty, shelfCount: count)
        let layout = MenuLayout(groups: groups, settings: settings, order: model.order,
                                selected: scene != .desktop, templates: model.templates, places: model.paths,
                                recent: model.recent, count: count, format: format, familyOrder: model.familyOrder)
        let primary = layout.primary
        return VStack(alignment: .leading, spacing: 12) {
            Label("菜单预览", systemImage: "cursorarrow")
                .font(.headline).accessibilityAddTraits(.isHeader)
            Picker("预览场景", selection: $scene) {
                ForEach(Scene.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden()
            Toggle("只预览一级菜单", isOn: $previewPrimaryOnly).toggleStyle(.checkbox).font(.caption)
            HStack {
                Toggle("模拟 ⌥", isOn:$optionPreview).toggleStyle(.checkbox)
                Spacer()
                Button(editingOrder ? "完成" : "调整顺序") { editingOrder.toggle() }
            }.font(.caption)
            if editingOrder {
                Text("拖动手柄排序，点按展开子菜单。目录按最近使用和常用目录设置排列。").font(.caption).foregroundStyle(.secondary)
                Button("恢复预览排序默认值") {
                    let order = model.familyOrder.filter { !$0.hasPrefix("sort.") }
                    do { try MenuLists.familyOrder.save(order); model.familyOrder = order }
                    catch { showOperationError(error) }
                }.font(.caption)
            }
            Divider().padding(.bottom, 2)
            GeometryReader { surface in
            HStack(alignment: .top, spacing: 5) {
                ScrollView {
                    card(VStack(spacing: 1) {
                        if groups.isEmpty { Text("此场景没有启用的命令").foregroundStyle(.secondary).padding(9) }
                        ForEach(primary.indices, id: \.self) { index in
                            if index > 0 { Divider().padding(.vertical, 3) }
                            ForEach(primary[index]) { cmd in
                                editable(previewCommand(cmd, layout: layout),scope:"root",key:cmd.rawValue,
                                         keys:primary.flatMap { $0 }.map(\.rawValue))
                            }
                        }
                    }.padding(5)).padding(1)
                }.frame(width: 195)
                if !previewPrimaryOnly, let command = openPreview,
                   primary.contains(where: { $0.contains(command) }), let sections = layout.children[command] {
                    let rowY = min(max(previewRows[command] ?? 0, 0), max(surface.size.height - 112, 0))
                    submenuPreview(sections, parent:command).padding(.top, rowY)
                }
            }.coordinateSpace(name: "previewMenus")
                .onPreferenceChange(PreviewRowPositions.self) { previewRows = $0 }
            }
        }.padding(14).frame(maxHeight: .infinity, alignment: .topLeading).background(.thinMaterial)
    }
}
