import AppKit
import FinderSync
import SwiftUI

final class DeskApp: NSObject, NSApplicationDelegate {
    let archiveQueue = DispatchQueue(label: "DesktopTools.Archive", qos: .userInitiated)
    let utilityQueue = DispatchQueue(label: "DesktopTools.Utilities", qos: .userInitiated)
    var window: NSWindow?
    private var movePanel: NSPanel?
    private var moveNotice: UUID?
    let model = SettingsModel()
    var favorites: [String] {
        get { UserDefaults.standard.stringArray(forKey: "places") ?? [fm.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").path, fm.homeDirectoryForCurrentUser.appendingPathComponent("Documents").path, fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").path] }
        set { UserDefaults.standard.set(newValue, forKey: "places"); refresh() }
    }
    func refresh() {
        model.reload()
        let stored = placesFile(host: true)
        do {
            let content = try JSONEncoder().encode(favorites)
            if (try? Data(contentsOf: stored)) != content {
                try fm.createDirectory(at: stored.deletingLastPathComponent(), withIntermediateDirectories: true)
                try content.write(to: stored, options: .atomic)
            }
        } catch { NSLog("常用目录同步失败 %@", error.localizedDescription) }
        model.paths = favorites
        model.enabled = FIFinderSyncController.isExtensionEnabled
    }
    @objc func enable() { FIFinderSyncController.showExtensionManagementInterface() }
    func browse() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.title = "选择文件夹"
        panel.prompt = "选择"
        return panel.runModal() == .OK ? panel.url : nil
    }
    @objc func addPlace() { if let url = browse(), !favorites.contains(url.path) { favorites.append(url.path) } }
    func settings() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1130, height: 620),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = "右键拓展设置"
            w.isReleasedWhenClosed = false
            w.contentMinSize = NSSize(width: 1000, height: 530)
            w.contentView = NSHostingView(rootView: FolderSettings(
                model: model, add: addPlace, remove: { [weak self] path in
                    self?.favorites.removeAll { $0 == path }
                }, reorder: { [weak self] source, target in
                    guard let self else { return }
                    var paths = self.favorites
                    guard let from = paths.firstIndex(of: source), let to = paths.firstIndex(of: target), from != to else { return }
                    paths.remove(at: from)
                    paths.insert(source, at: to)
                    self.favorites = paths
                }, manage: enable))
            w.center()
            window = w
        }
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    var received = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now()+0.4) { if !self.received { self.settings() } }
    }
    func applicationDidBecomeActive(_ notification: Notification) { refresh() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { settings(); return true }
    func application(_ application: NSApplication, open urls: [URL]) {
        received = true
        for url in urls {
            guard url.scheme == "desktools-local", url.host == "run", let token = UUID(uuidString: url.lastPathComponent) else { continue }
            let inbox = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Containers/" + extensionID + "/Data/Library/Caches/MenuRequests")
            let file = inbox.appendingPathComponent(token.uuidString)
            do {
                let request = try JSONDecoder().decode(Request.self, from: Data(contentsOf: file))
                try fm.removeItem(at: file)
                try perform(request)
            } catch { showOperationError(error) }
        }
    }
    func destination(_ title: String) -> URL? {
        let panel = NSAlert()
        panel.messageText = title
        let picker = NSPopUpButton(frame: NSRect(x: 0,y: 0,width: 340,height: 28))
        for place in favorites { picker.addItem(withTitle: (place as NSString).abbreviatingWithTildeInPath) }
        picker.addItem(withTitle: "其他文件夹…")
        panel.accessoryView = dialogFields([("目标文件夹", picker)])
        panel.addButton(withTitle: "选择")
        panel.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .alertFirstButtonReturn else { return nil }
        let i = picker.indexOfSelectedItem
        return favorites.indices.contains(i) ? URL(fileURLWithPath: favorites[i], isDirectory: true) : browse()
    }
    func open(_ files: [URL], using id: String) throws {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { throw failure("找不到对应的应用。") }
        NSWorkspace.shared.open(files, withApplicationAt: app, configuration: .init()) { _, error in
            if let error { DispatchQueue.main.async { showOperationError(error) } }
        }
    }
    func handleNewFile(_ url: URL) {
        let shouldOpen = UserDefaults.standard.object(forKey: openNewDocumentsKey) as? Bool ?? true
        if shouldOpen && url.pathExtension == "txt" { return }
        if shouldOpen && NSWorkspace.shared.urlForApplication(toOpen: url) != nil {
            if NSWorkspace.shared.open(url) { return }
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    private func dialogFields(_ fields: [(String, NSView)]) -> NSView {
        let grid = NSGridView(views: fields.map { title, field in
            let label = NSTextField(labelWithString: title + "：")
            field.setAccessibilityLabel(title)
            field.widthAnchor.constraint(equalToConstant: 248).isActive = true
            return [label, field]
        })
        grid.columnSpacing = 10
        grid.rowSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .fill
        grid.frame = NSRect(origin: .zero, size: grid.fittingSize)
        return grid
    }
    func namedFile(in dir: URL) throws {
        let disabled = disabledCommands(host: true)
        let formats = Command.formats.filter { !disabled.contains($0.rawValue) }
        guard !formats.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "命名后新建"
        let picker = NSPopUpButton(frame: .zero)
        picker.addItems(withTitles: formats.map { $0.label.0 + " (." + $0.rawValue + ")" })
        if let index = formats.firstIndex(of: .xlsx) { picker.selectItem(at: index) }
        let name = NSTextField(frame: .zero)
        name.placeholderString = "输入文件名"
        alert.accessoryView = dialogFields([("文件格式", picker), ("文件名", name)])
        alert.addButton(withTitle: "创建")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = name
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let ext = formats[picker.indexOfSelectedItem].rawValue
        let url = try newFile(ext, in: dir, named: name.stringValue)
        handleNewFile(url)
    }
    private func dismissMoveNotice() {
        movePanel?.orderOut(nil)
        movePanel = nil
        moveNotice = nil
    }

    private func showMoveNotice(count: Int, in target: URL?) {
        dismissMoveNotice()
        let id = UUID()
        moveNotice = id
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 284, height: 40),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "移动完成"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        let message = target.map { "已移动 \(count) 个项目到「" + fm.displayName(atPath: $0.path) + "」" }
            ?? "已将 \(count) 个项目移入新文件夹"
        panel.contentView = NSHostingView(rootView:
            HStack(spacing: 8) {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary).accessibilityHidden(true)
                Text(message)
                    .font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }.padding(.horizontal, 12)
                .frame(width: 284, height: 40)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
        )
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameTopLeftPoint(NSPoint(x: frame.maxX - panel.frame.width - 18, y: frame.maxY - 16))
        }
        movePanel = panel
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            if self?.moveNotice == id { self?.dismissMoveNotice() }
        }
    }

    private func renameFiles(_ files: [URL]) throws {
        guard files.count > 1 else { return }
        let sorted = files.sorted { left, right in
            let order = left.lastPathComponent.localizedStandardCompare(right.lastPathComponent)
            return order == .orderedSame ? left.path < right.path : order == .orderedAscending
        }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 440),
                            styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "批量改名"
        panel.isReleasedWhenClosed = false
        var confirmed: [RenameItem]?
        panel.contentView = NSHostingView(rootView: RenameSettings(files: sorted, close: {
            NSApp.stopModal()
        }, confirm: { plan in
            confirmed = plan
            NSApp.stopModal()
        }))
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        NSApp.runModal(for: panel)
        panel.orderOut(nil)
        guard let confirmed else { return }
        try applyRename(confirmed, journal: renameUndoFile(host: true))
        NSWorkspace.shared.activateFileViewerSelecting(confirmed.map(\.destination))
    }

    private func processImages(_ files: [URL], in directory: URL, asPDF: Bool) {
        guard !files.isEmpty, files.allSatisfy(isSupportedImage) else { return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: asPDF ? 390 : 233),
                            styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = asPDF ? "图片转 PDF" : "缩放与压小图片"
        panel.isReleasedWhenClosed = false
        var request: ([URL], Int, Double)?
        panel.contentView = NSHostingView(rootView: ImageBatchSettings(mode: asPDF ? .pdf : .resize, cancel: {
            NSApp.stopModal()
        }, confirm: { ordered, edge, quality in
            request = (ordered, edge, quality)
            NSApp.stopModal()
        }, files: files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }))
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        NSApp.runModal(for: panel)
        panel.orderOut(nil)
        guard let (ordered, edge, quality) = request else { return }
        utilityQueue.async {
            do {
                let outputs = try asPDF ? [makeImagePDF(ordered, in: directory)] :
                    ordered.map { try convertToJPEG($0, longestEdge: edge, quality: quality) }
                DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting(outputs) }
            } catch { DispatchQueue.main.async { showOperationError(error) } }
        }
    }

    private func askForTag() -> String? {
        let alert = NSAlert()
        alert.messageText = "添加访达标签"
        let name = NSTextField()
        name.placeholderString = "输入标签名称"
        alert.accessoryView = dialogFields([("标签", name)])
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = name
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let tag = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return tag.isEmpty ? nil : tag
    }

    func perform(_ r: Request) throws {
        let files = r.files
        let dir = r.directory
        let pb = NSPasteboard.general
        if titleForType[r.action] != nil {
            let file = try newFile(r.action, in: dir)
            handleNewFile(file)
            return
        }
        var batch: [MoveRecord] = []
        func send(_ source: URL, to target: URL, move: Bool, createdFolder: URL? = nil) throws {
            let journal = undoFile(host: true)
            if move { try fm.createDirectory(at: journal.deletingLastPathComponent(), withIntermediateDirectories: true) }
            if let dest = try transfer(source, to: target, move: move), move {
                do {
                    let record = try MoveRecord(source: source, current: dest, createdFolder: createdFolder)
                    try saveMoves(batch + [record], at: journal)
                    batch.append(record)
                } catch {
                    do { try fm.moveItem(at: dest, to: source) }
                    catch { throw failure("文件已移动，但无法保存撤销记录或移回原处：" + dest.path) }
                    throw error
                }
                if batch.count == 1 { dismissMoveNotice() }
            }
        }
        func showCompletedMove() {
            if let first = batch.first {
                showMoveNotice(count: batch.count, in: first.current.deletingLastPathComponent())
            }
        }
        switch r.action {
        case "undoRename": try undoMoves(at: renameUndoFile(host: true))
        case "undoMove":
            dismissMoveNotice()
            try undoMoves(at: undoFile(host: true))
        case "bookmark":
            var updated = favorites
            for file in files {
                let info = try file.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                guard info.isDirectory == true, info.isPackage != true else { throw failure("请选择文件夹。") }
                let path = file.standardizedFileURL.path
                if !updated.contains(path) { updated.append(path) }
            }
            if updated != favorites { favorites = updated }
        case "named": try namedFile(in: dir)
        case "name", "nameWithoutExtension", "path":
            let items = files.isEmpty ? [dir] : files
            pb.clearContents()
            let lines = items.map { url in
                if r.action == "path" { return url.path }
                if r.action == "nameWithoutExtension", !url.hasDirectoryPath {
                    return url.deletingPathExtension().lastPathComponent
                }
                return url.lastPathComponent
            }
            pb.setString(lines.joined(separator: "\n"), forType: .string)
        case "zip", "unzip":
            let unpack = r.action == "unzip"
            let key = unpack ? revealZIPContentsKey : revealZIPOutputKey
            let reveal = UserDefaults.standard.object(forKey: key) as? Bool ?? true
            if (!unpack || !reveal) && handOffArchive(files, unpack: unpack) { return }
            archiveQueue.async {
                do {
                    let outputs = try archive(files, in: dir, unpack: unpack)
                    if reveal && !outputs.isEmpty {
                        DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting(outputs) }
                    }
                }
                catch {
                    DispatchQueue.main.async {
                        showOperationError(error)
                    }
                }
            }
        case "openArchive":
            for file in files where !NSWorkspace.shared.open(file) {
                throw failure("找不到可以打开这个压缩包的应用：" + file.lastPathComponent)
            }
        case "rename": try renameFiles(files)
        case "folders": try makeFolders(files)
        case "folderAndMove":
            var created: [URL] = []
            for file in files where !file.hasDirectoryPath {
                let target = freeURL(file.deletingLastPathComponent().appendingPathComponent(file.deletingPathExtension().lastPathComponent), directory: true)
                try fm.createDirectory(at: target, withIntermediateDirectories: false)
                do {
                    try send(file, to: target, move: true, createdFolder: target)
                    created.append(target)
                } catch {
                    _ = rmdir(target.path)
                    throw error
                }
            }
            if !created.isEmpty {
                NSWorkspace.shared.activateFileViewerSelecting(created)
                showMoveNotice(count: batch.count, in: created.count == 1 ? created.first : nil)
            }
            return
        case "resizeImages", "imagesPDF":
            processImages(files, in: dir, asPDF: r.action == "imagesPDF")
        case "tagItems":
            if let tag = r.place ?? askForTag() { try appendFinderTag(tag, to: files) }
        case "imageJPEG", "totalSize", "copyList":
            let clipboardCount = pb.changeCount
            utilityQueue.async {
                do {
                    switch r.action {
                    case "imageJPEG":
                        let outputs = try files.map { try convertToJPEG($0) }
                        DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting(outputs) }
                    case "totalSize":
                        let bytes = try totalFileSize(files)
                        DispatchQueue.main.async {
                            let alert = NSAlert()
                            alert.messageText = "所选项目的总大小"
                            alert.informativeText = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                                + "（" + bytes.formatted() + " 字节）"
                            let selection = NSTextField(labelWithString: "已选 \(files.count) 项")
                            selection.textColor = .secondaryLabelColor
                            alert.accessoryView = selection
                            alert.addButton(withTitle: "好")
                            NSApp.activate(ignoringOtherApps: true)
                            alert.runModal()
                        }
                    default:
                        let table = try fileListTSV(files)
                        DispatchQueue.main.async {
                            guard pb.changeCount == clipboardCount else { return }
                            pb.clearContents()
                            pb.setString(table, forType: .string)
                        }
                    }
                } catch {
                    DispatchQueue.main.async { showOperationError(error) }
                }
            }
        case "cut":
            pb.clearContents()
            pb.setData(try JSONEncoder().encode(files), forType: cutType)
        case "paste":
            guard let data = pb.data(forType: cutType) else { throw failure("请先用右键拓展剪切文件。") }
            var rest = try JSONDecoder().decode([URL].self, from: data)
            let target = files.count == 1 && files[0].hasDirectoryPath ? files[0] : dir
            let count = pb.changeCount
            defer {
                if pb.changeCount == count {
                    pb.clearContents()
                    if !rest.isEmpty { pb.setData(try? JSONEncoder().encode(rest), forType: cutType) }
                }
            }
            while let first = rest.first { try send(first, to: target, move: true); rest.removeFirst() }
        case "favorite" where r.place != nil:
            guard let path = r.place, favorites.contains(path), NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true)) else {
                throw failure("无法打开这个常用目录，请检查收藏的位置。")
            }
        case "favoriteOther":
            if let url = browse(), !NSWorkspace.shared.open(url) { throw failure("无法打开文件夹。") }
        case "copyOther", "moveOther":
            guard let target = browse() else { return }
            for file in files { try send(file, to: target, move: r.action == "moveOther") }
        case "favorite", "copy", "move":
            if let path = r.place {
                guard favorites.contains(path) else { throw failure("这个常用目录已移除，请重新选择。") }
                let target = URL(fileURLWithPath: path, isDirectory: true)
                for file in files { try send(file, to: target, move: r.action == "move") }
                showCompletedMove()
                return
            }
            let title = ["favorite":"打开文件夹","copy":"复制到文件夹","move":"移动到文件夹"][r.action]!
            guard let target = destination(title) else { return }
            if r.action == "favorite" { if !NSWorkspace.shared.open(target) { throw failure("无法打开文件夹。") } }
            else { for f in files { try send(f, to: target, move: r.action == "move") } }
        case "terminal":
            try open([files.count == 1 && files[0].hasDirectoryPath ? files[0] : dir], using: "com.apple.Terminal")
        default: throw failure("未知的菜单操作。")
        }
        showCompletedMove()
    }
}
let app = NSApplication.shared
let delegate = DeskApp()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
