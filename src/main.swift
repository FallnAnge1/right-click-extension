import AppKit
import FinderSync
import SwiftUI

final class DeskApp: NSObject, NSApplicationDelegate, NSSharingServiceDelegate {
    private var airDropService: NSSharingService?

    func shareViaAirDrop(_ files: [URL]) throws {
        guard !files.isEmpty, files.allSatisfy({ $0.isFileURL && fm.isReadableFile(atPath: $0.path) }) else {
            throw failure("请重新选择可读取的文件或文件夹。")
        }
        guard let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: files) else {
            throw failure("隔空投送当前不可用，请检查 Wi-Fi、蓝牙和所选项目。")
        }
        airDropService = service
        service.delegate = self
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: files)
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        if sharingService === airDropService { airDropService = nil }
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        if sharingService === airDropService { airDropService = nil }
        let reason = error as NSError
        if reason.domain == NSCocoaErrorDomain && reason.code == NSUserCancelledError { return }
        if reason.domain == NSOSStatusErrorDomain && reason.code == -128 { return }
        showOperationError(error)
    }

    private var lastCleanup = Date.distantPast
    var archiving = false
    var transferring = false
    let transferQueue = DispatchQueue(label: "DesktopTools.Transfer", qos: .userInitiated)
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
        if Date().timeIntervalSince(lastCleanup) > 86400 {
            lastCleanup = Date()
            let folder = inbox
            utilityQueue.async { maintainRequests(in:folder) }
        }
        if !transferring {
            _ = usableJournal(undoFile(host:true),prune:true)
            _ = usableJournal(renameUndoFile(host:true),prune:true)
        }
        model.reload()
        if !transferring && model.recent != MenuLists.recent.read(host: true) {
            do { try MenuLists.recent.save(model.recent) }
            catch { NSLog("刷新最近目录失败 %@", error.localizedDescription) }
        }
        let stored = placesFile(host: true)
        do {
            let content = try JSONEncoder().encode(favorites)
            if (try? Data(contentsOf: stored)) != content {
                try fm.createDirectory(at: stored.deletingLastPathComponent(), withIntermediateDirectories: true)
                try content.write(to: stored, options: .atomic)
            }
        } catch { NSLog("常用目录同步失败 %@", error.localizedDescription) }
        _ = preferenceStrings(stored,host:true)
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
                }, manage: enable, exportConfig: exportPreferences, importConfig: importPreferences,
                   reloadPlugin: reloadExtension))
            w.center()
            window = w
        }
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        Task { await SoftwareUpdates.shared.check(automatic:true) }
    }
    var received = false
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if transferring || archiving || model.reloading {
            notice("请先完成或取消文件传输")
            return .terminateCancel
        }
        return .terminateNow
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now()+0.5) {
            guard !self.received else { return }
            let enabled = FIFinderSyncController.isExtensionEnabled
            if enabled { UserDefaults.standard.set(true,forKey:"introSeen") }
            self.model.onboarding = !enabled && !UserDefaults.standard.bool(forKey:"introSeen")
            self.settings()
        }
    }
    func applicationDidBecomeActive(_ notification: Notification) { refresh() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { settings(); return true }
    func application(_ application: NSApplication, open urls: [URL]) {
        received = true
        for url in urls {
            guard url.scheme == "desktools-local", url.host == "run", let token = UUID(uuidString: url.lastPathComponent) else { continue }
            let file = inbox.appendingPathComponent(token.uuidString)
            do {
                let request = try JSONDecoder().decode(Request.self, from: Data(contentsOf: file))
                try fm.removeItem(at: file)
                try perform(request)
            } catch { showOperationError(error) }
        }
    }
    func destination(_ title: String, sources: [URL]) -> URL? {
        let panel = toolDialog()
        panel.messageText = title
        let picker = NSPopUpButton(frame: NSRect(x: 0,y: 0,width: 340,height: 28))
        var choices = favorites
        if title != "打开文件夹" && !disabledCommands(host: true).contains("noRecent") {
            let recent = Array(availableRecent().prefix(5))
            choices = recent + favorites.filter { !recent.contains($0) }
        }
        if title != "打开文件夹" { choices = choices.filter { validDestination($0,for:sources,sandbox:false) } }
        let labels = directoryLabels(choices)
        for place in choices {
            let item = NSMenuItem(title: labels[place] ?? place, action: nil, keyEquivalent: "")
            item.toolTip = place
            picker.menu?.addItem(item)
        }
        picker.addItem(withTitle: "其他文件夹…")
        panel.accessoryView = dialogFields([("目标文件夹", picker)])
        panel.addButton(withTitle: "选择")
        panel.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .alertFirstButtonReturn else { return nil }
        let i = picker.indexOfSelectedItem
        return choices.indices.contains(i) ? URL(fileURLWithPath: choices[i], isDirectory: true) : browse()
    }
    func open(_ files: [URL], using id: String) throws {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { throw failure("找不到对应的应用。") }
        NSWorkspace.shared.open(files, withApplicationAt: app, configuration: .init()) { _, error in
            if let error { DispatchQueue.main.async { showOperationError(error) } }
        }
    }
    func finishCreation(_ original: URL) throws {
        var url = original
        if UserDefaults.standard.object(forKey: renameNewKey) as? Bool ?? true {
            let panel = toolDialog()
            panel.messageText = "新文件名称"
            panel.icon = NSWorkspace.shared.icon(forFile: original.path)
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 290, height: 24))
            let stem = original.deletingPathExtension().lastPathComponent
            field.stringValue = stem
            let ext = original.pathExtension
            let suffix = NSTextField(labelWithString: "." + ext)
            suffix.textColor = .secondaryLabelColor
            let row = NSStackView(views: [field, suffix])
            row.orientation = .horizontal
            row.alignment = .firstBaseline
            row.spacing = 6
            field.widthAnchor.constraint(equalToConstant: 220).isActive = true
            field.bezelStyle = .roundedBezel
            field.setAccessibilityLabel("文件名称")
            row.frame.size = row.fittingSize
            panel.accessoryView = row
            panel.addButton(withTitle: "确定")
            panel.addButton(withTitle: "保留原名").keyEquivalent = "\u{1b}"
            panel.window.initialFirstResponder = field
            NSApp.activate(ignoringOtherApps: true)
            field.selectText(nil)
            if panel.runModal() == .alertFirstButtonReturn {
                let name = try documentStem(field.stringValue, ext: ext)
                if name != stem {
                    let target = freeURL(original.deletingLastPathComponent().appendingPathComponent(name + "." + ext))
                    try fm.moveItem(at: original, to: target)
                    url = target
                }
            }
        }
        handleNewFile(url)
    }
    func handleNewFile(_ url: URL) {
        let shouldOpen = UserDefaults.standard.object(forKey: openNewDocumentsKey) as? Bool ?? true
        if url.pathExtension.lowercased() == "txt" { NSWorkspace.shared.activateFileViewerSelecting([url]); return }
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
        let alert = toolDialog()
        alert.messageText = "命名后新建"
        let picker = NSPopUpButton(frame: .zero)
        picker.addItems(withTitles: formats.map { $0.label.0 + " (." + $0.rawValue + ")" })
        if let index = formats.firstIndex(of: .xlsx) { picker.selectItem(at: index) }
        let name = NSTextField(frame: .zero)
        name.placeholderString = "输入文件名"
        alert.accessoryView = dialogFields([("文件格式", picker), ("文件名", name)])
        alert.addButton(withTitle: "创建")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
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

    func notice(_ message: String) {
        dismissMoveNotice()
        let id = UUID()
        moveNotice = id
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 284, height: 40),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = message
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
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

    private func processImages(_ files: [URL], in directory: URL, mode: ImageBatchSettings.Mode) {
        let asPDF = mode == .pdf
        guard !files.isEmpty, files.allSatisfy(isSupportedImage) else { return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: mode == .resize ? 233 : 390),
                            styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = asPDF ? "图片转 PDF" : mode == .stitch ? "拼接图片" : "缩放与压小图片"
        panel.isReleasedWhenClosed = false
        var request: ([URL], Int, Double, Bool)?
        panel.contentView = NSHostingView(rootView: ImageBatchSettings(mode: mode, cancel: {
            NSApp.stopModal()
        }, confirm: { ordered, edge, quality, horizontal in
            request = (ordered, edge, quality, horizontal)
            NSApp.stopModal()
        }, files: files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }))
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        NSApp.runModal(for: panel)
        panel.orderOut(nil)
        guard let (ordered, edge, quality, horizontal) = request else { return }
        utilityQueue.async {
            do {
                let outputs: [URL]
                switch mode {
                case .stitch: outputs = [try stitchImages(ordered, in: directory, horizontal: horizontal)]
                case .pdf: outputs = [try makeImagePDF(ordered, in: directory)]
                case .resize: outputs = try ordered.map { file in try autoreleasepool { try convertToJPEG(file, longestEdge: edge, quality: quality) } }
                }
                DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting(outputs) }
            } catch { DispatchQueue.main.async { showOperationError(error) } }
        }
    }

    func confirmClipboard() -> Bool {
        let alert = toolDialog()
        alert.messageText = "剪贴板已有新内容，要覆盖吗？"
        alert.addButton(withTitle: "保留新内容")
        alert.addButton(withTitle: "覆盖")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }

    func perform(_ r: Request) throws {
        let files = r.files
        let dir = r.directory
        let pb = NSPasteboard.general
        if titleForType[r.action] != nil {
            let file = try newFile(r.action, in: dir)
            try finishCreation(file)
            return
        }
        let preferences = disabledCommands(host: true)
        if transferring && ["shelf","copy","copyOther","move","moveOther","folderAndMove","paste","undoMove","rename","undoRename"].contains(r.action) {
            notice("文件传输进行中，请稍后再试")
            return
        }
        func capture() throws -> [MoveRecord] {
            try files.map { try MoveRecord(source: $0, current: $0) }
        }
        switch r.action {
        case "shelf":
            guard let action = ShelfAction(rawValue: r.place ?? "") else { return }
            var items = try loadShelf()
            defer { model.stagedCount = shelfCount(host: true) }
            switch action {
            case .add:
                for file in files {
                    items.removeAll { $0.current.path == file.path }
                    items.append(try MoveRecord(source: file, current: file))
                }
                try storeShelf(items)
                notice("暂存区共 \(items.count) 个项目")
            case .clear:
                try storeShelf([])
                notice("已清空暂存区")
            case .view:
                let alert = toolDialog()
                alert.messageText = "文件暂存区（\(items.count)）"
                alert.informativeText = "勾选要从暂存区移除的项目，原文件会保留。"
                let invalid = items.filter { (try? $0.validateIdentity()) == nil }
                let buttons = items.map { item -> NSButton in
                    let missing = (try? item.validateIdentity()) == nil
                    let button = NSButton(checkboxWithTitle: (missing ? "失效 · " : "") + item.current.path, target: nil, action: nil)
                    button.toolTip = item.current.path
                    button.lineBreakMode = .byTruncatingMiddle
                    button.widthAnchor.constraint(equalToConstant: 440).isActive = true
                    return button
                }
                let list = NSStackView(views: buttons)
                list.orientation = .vertical
                list.frame.size = list.fittingSize
                let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: min(290, list.frame.height + 8)))
                scroll.hasVerticalScroller = true
                scroll.documentView = list
                alert.accessoryView = scroll
                alert.addButton(withTitle: "完成")
                alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
                NSApp.activate(ignoringOtherApps: true)
                if !invalid.isEmpty { alert.addButton(withTitle: "清理失效项（\(invalid.count)）") }
                let response = alert.runModal()
                if response == .alertThirdButtonReturn {
                    let paths = Set(invalid.map(\.current))
                    try storeShelf(items.filter { !paths.contains($0.current) || (try? $0.validateIdentity()) != nil })
                } else if response == .alertFirstButtonReturn {
                    try storeShelf(zip(items, buttons).compactMap { $1.state == .on ? nil : $0 })
                }
            case .copy, .move, .zip, .airDrop:
                for item in items { try item.validateIdentity() }
                let sources = items.map(\.current)
                if action == .move {
                    let paths = Set(sources.map { $0.standardizedFileURL.path })
                    for source in sources {
                        var parent = source.deletingLastPathComponent().standardizedFileURL
                        while parent.path != "/" {
                            guard !paths.contains(parent.path) else { throw failure("暂存区同时包含文件夹和其中的项目，请先移除重复项。") }
                            let next = parent.deletingLastPathComponent()
                            if next == parent { break }
                            parent = next
                        }
                    }
                }
                if action == .airDrop { try shareViaAirDrop(sources); return }
                if action == .zip { startArchive(sources, in: dir); return }
                startTransfer(items, to: dir, move: action == .move, origin: .shelf)
            }
        case "zipAirDrop": startArchive(files, in: dir, airDrop: true)
        case "zipCopy": startArchive(files, in: dir, copy: true)
        case "ocr":
            let change = pb.changeCount
            utilityQueue.async {
                do {
                    let text = try recognizeText(files)
                    DispatchQueue.main.async {
                        if pb.changeCount != change && !self.confirmClipboard() { return }
                        pb.clearContents()
                        if pb.setString(text, forType: .string) { self.notice("已拷贝 \(text.count) 个字符") }
                        else { showOperationError(failure("无法写入剪贴板。")) }
                    }
                } catch { DispatchQueue.main.async { showOperationError(error) } }
            }
        case "limitJPEG":
            let panel = toolDialog()
            panel.messageText = "压缩为 JPG"
            panel.informativeText = "每张图片的大小上限为 10 至 100000 KB，必要时会缩小尺寸。"
            let input = NSTextField(string: "500")
            panel.accessoryView = dialogFields([("上限（KB）", input)])
            panel.addButton(withTitle: "压缩")
            panel.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
            panel.window.initialFirstResponder = input
            NSApp.activate(ignoringOtherApps: true)
            guard panel.runModal() == .alertFirstButtonReturn else { return }
            guard let limit = Int(input.stringValue) else { throw failure("请输入整数。") }
            utilityQueue.async {
                do {
                    let outputs = try files.map { file in try autoreleasepool { try limitedJPEG(file, kilobytes: limit) } }
                    DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting(outputs) }
                } catch { DispatchQueue.main.async { showOperationError(error) } }
            }
        case "undoRename":
            if usableJournal(renameUndoFile(host:true),prune:true) { try undoMoves(at: renameUndoFile(host: true)) }
            else { notice("改名记录已失效") }
        case "undoMove":
            dismissMoveNotice()
            if usableJournal(undoFile(host:true),prune:true) { try undoMoves(at: undoFile(host: true)) }
            else { notice("移动记录已失效") }
        case "bookmark":
            var updated = favorites
            for file in files {
                let info = try file.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                guard info.isDirectory == true, info.isPackage != true else { throw failure("请选择文件夹。") }
                let path = file.standardizedFileURL.path
                if !updated.contains(path) { updated.append(path) }
            }
            if updated != favorites { favorites = updated }
        case "template":
            guard let name = r.place, templateNames(host: true).contains(name) else { throw failure("找不到模板，请重新选择。") }
            let output = try copyDocument(templateDirectory(host: true).appendingPathComponent(name), into: dir)
            try finishCreation(output)
        case "pasteFile":
            let output = try saveClipboard(pb, expected: r.place, in: dir)
            NSWorkspace.shared.activateFileViewerSelecting([output])
        case "separateZIP":
            let reveal = UserDefaults.standard.object(forKey: revealZIPOutputKey) as? Bool ?? true
            startArchive(files, in: dir, separate:true, reveal:reveal)
        case "backup":
            utilityQueue.async {
                do {
                    let outputs = try backupCopies(files)
                    DispatchQueue.main.async {
                        NSWorkspace.shared.activateFileViewerSelecting(outputs)
                        self.notice("已备份 \(outputs.count) 个项目")
                    }
                } catch { DispatchQueue.main.async { showOperationError(error) } }
            }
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
            let clean = UserDefaults.standard.bool(forKey: cleanZIPKey)
            if (unpack ? !reveal : !clean) && handOffArchive(files, unpack: unpack) {
                notice(unpack ? "已交给 MacZip 解压" : "已交给 MacZip 压缩")
                return
            }
            startArchive(files, in: dir, unpack:unpack, reveal:reveal)
        case "rename": try renameFiles(files)
        case "folders": try makeFolders(files)
        case "folderAndMove":
            startTransfer(try capture(), to: dir, move: true, origin: .folders)
        case "convertImage": convertImages(files)
        case "resizeImages", "imagesPDF", "stitch":
            processImages(files, in: dir, mode: r.action == "imagesPDF" ? .pdf : r.action == "stitch" ? .stitch : .resize)
        case "totalSize", "copyList":
            let clipboardCount = pb.changeCount
            utilityQueue.async {
                do {
                    if r.action == "totalSize" {
                        let bytes = try totalFileSize(files)
                        DispatchQueue.main.async {
                            let alert = toolDialog()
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
                    } else {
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
        case "airDrop": try shareViaAirDrop(files)
        case "cut":
            let data = try JSONEncoder().encode(capture())
            pb.clearContents()
            guard pb.setData(data, forType: cutType) else { throw failure("剪切失败，请重试。") }
        case "paste":
            guard let data = pb.data(forType: cutType),
                  let entries = try? JSONDecoder().decode([MoveRecord].self, from: data) else {
                throw failure("无法确认原文件身份，请重新剪切。")
            }
            for entry in entries { try entry.validateIdentity() }
            let target = files.count == 1 && files[0].hasDirectoryPath ? files[0] : dir
            startTransfer(entries, to: target, move: true, origin: .cut(pb.changeCount))
        case "favorite" where r.place != nil:
            guard let path = r.place, favorites.contains(path), NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true)) else {
                throw failure("无法打开这个常用目录，请检查收藏的位置。")
            }
        case "favoriteOther":
            if let url = browse(), !NSWorkspace.shared.open(url) { throw failure("无法打开文件夹。") }
        case "copyOther", "moveOther":
            guard let target = browse() else { return }
            startTransfer(try capture(), to: target, move: r.action == "moveOther")
        case "favorite", "copy", "move":
            if let path = r.place {
                guard favorites.contains(path) || (!preferences.contains("noRecent") && availableRecent().contains(path)) else { throw failure("这个常用目录已移除，请重新选择。") }
                let target = URL(fileURLWithPath: path, isDirectory: true)
                startTransfer(try capture(), to: target, move: r.action == "move")
                return
            }
            let title = ["favorite":"打开文件夹","copy":"复制到文件夹","move":"移动到文件夹"][r.action]!
            guard let target = destination(title, sources:files) else { return }
            if r.action == "favorite" { if !NSWorkspace.shared.open(target) { throw failure("无法打开文件夹。") } }
            else { startTransfer(try capture(), to: target, move: r.action == "move") }
        case "terminal":
            try open([files.count == 1 && files[0].hasDirectoryPath ? files[0] : dir], using: "com.apple.Terminal")
        default: throw failure("未知的菜单操作。")
        }
    }
}
let app = NSApplication.shared
let delegate = DeskApp()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

extension DeskApp {
    func convertImages(_ files: [URL]) {
        guard !files.isEmpty, files.allSatisfy(isSupportedImage) else { return }
        let dialog = toolDialog()
        dialog.messageText = "转换 \(files.count) 张图片"
        dialog.informativeText = "在原目录另存静态图片，保留原件。JPG 使用白色背景。"
        let picker = NSPopUpButton(frame:NSRect(x:0,y:0,width:270,height:28))
        picker.addItems(withTitles:PictureFormat.allCases.map { $0 == .webp ? "WebP" : $0.rawValue.uppercased() })
        picker.selectItem(at:files.allSatisfy { ["jpg","jpeg"].contains($0.pathExtension.lowercased()) } ? 1 : 0)
        dialog.accessoryView = picker
        dialog.addButton(withTitle:"转换")
        dialog.addButton(withTitle:"取消")
        NSApp.activate(ignoringOtherApps:true)
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        let format = PictureFormat.allCases[picker.indexOfSelectedItem]
        utilityQueue.async {
            var results = [URL](), errors = [String]()
            for file in files {
                do { results.append(try autoreleasepool { try convertedPicture(file,to:format) }) }
                catch { errors.append(file.lastPathComponent + "：" + error.localizedDescription) }
            }
            DispatchQueue.main.async { [results,errors] in
                if !results.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(results) }
                if let first = errors.first { showOperationError(failure("已转换 \(results.count) 张，失败 \(errors.count) 张。\n" + first)) }
            }
        }
    }
}
