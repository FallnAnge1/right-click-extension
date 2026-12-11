import FinderSync
@objc(DesktopMenu) final class DesktopMenu: FIFinderSync {
    private var requests: [Int: Request] = [:]
    private var nextID = 0
    private func icon(_ name: String) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        image?.isTemplate = true
        return image
    }
    override init() {
        super.init()
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }
    override func menu(for kind: FIMenuKind) -> NSMenu? {
        let controller = FIFinderSyncController.default()
        let selected = kind == .contextualMenuForContainer ? [] : controller.selectedItemURLs() ?? []
        guard let dir = (kind == .contextualMenuForContainer ? controller.targetedURL() : selected.first?.deletingLastPathComponent() ?? controller.targetedURL()) else { return nil }
        if requests.count > 1024 { requests.removeAll() }
        let menu = NSMenu(title: "右键拓展")
        let disabled = disabledCommands(host: false)
        func add(_ command: Command, to target: NSMenu, title: String? = nil, place: String? = nil, other: Bool = false) {
            let item = target.addItem(withTitle: title ?? command.menuTitle, action: #selector(run(_:)), keyEquivalent: "")
            item.image = icon(command == .tagItems ? "tag" : (other ? "folder.badge.plus" : place.map(placeSymbol) ?? command.label.1))
            item.target = self
            nextID += 1
            item.tag = nextID
            requests[nextID] = Request(action: other ? command.rawValue + "Other" : command.rawValue, directory: dir, files: selected, place: place)
        }
        let archives = Set("zip 7z rar gz tgz tar bz2 xz cab iso pkg lha lzh z txz tbz2 001".split(separator: " ").map(String.init))
        let data = try? Data(contentsOf: placesFile(host: false))
        let places = data.flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        let groups = Command.groups(disabled: disabled, selected: !selected.isEmpty,
                                    archive: selected.allSatisfy { !$0.hasDirectoryPath && archives.contains($0.pathExtension.lowercased()) },
                                    zipArchive: selected.allSatisfy { !$0.hasDirectoryPath && $0.pathExtension.lowercased() == "zip" },
                                    hasFile: selected.contains { !$0.hasDirectoryPath },
                                    canPaste: NSPasteboard.general.availableType(from: [cutType]) != nil,
                                    canUndo: fm.fileExists(atPath: undoFile(host: false).path), canUndoRename: fm.fileExists(atPath: renameUndoFile(host: false).path),
                                    canBookmark: !selected.isEmpty && selected.allSatisfy { $0.hasDirectoryPath && !NSWorkspace.shared.isFilePackage(atPath: $0.path) } && selected.contains { !places.contains($0.standardizedFileURL.path) },
                                    canRename: selected.count > 1,
                                    canConvert: !selected.isEmpty && selected.allSatisfy(canConvertToJPEG),
                                    canFileFolder: !selected.isEmpty && selected.allSatisfy { !$0.hasDirectoryPath },
                                    hasImages: !selected.isEmpty && selected.allSatisfy(isSupportedImage))
        func render(_ command: Command, to target: NSMenu) {
            if command == .new || command.usesPlaces || command == .tagItems {
                let item = target.addItem(withTitle: command.menuTitle, action: nil, keyEquivalent: "")
                item.image = icon(command.label.1)
                let sub = NSMenu(title: command.menuTitle)
                if command == .new {
                    add(.named, to: sub)
                    sub.addItem(.separator())
                    for format in Command.formats where !disabled.contains(format.rawValue) { add(format, to: sub) }
                } else if command == .tagItems {
                    let tags = MenuLists.tags.read(host: false)
                    for name in tags { add(command, to: sub, title: name, place: name) }
                    if !tags.isEmpty { sub.addItem(.separator()) }
                    add(command, to: sub, title: "其他标签…")
                } else {
                    for path in places {
                        add(command, to: sub, title: fm.displayName(atPath: path), place: path)
                    }
                    if !places.isEmpty { sub.addItem(.separator()) }
                    add(command, to: sub, title: "其他文件夹…", other: true)
                }
                target.setSubmenu(sub, for: item)
            } else { add(command, to: target) }
        }
        let compact = disabled.contains(Command.compactKey)
        let primary = Command.primaryGroups(groups, settings: disabled, order: MenuLists.order.read(host: false))
        for group in primary {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            for command in group { render(command, to: menu) }
        }
        let extra = Command.flattenedExtras(groups, settings: disabled)
        if compact && !extra.isEmpty {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            let item = menu.addItem(withTitle: Command.more.menuTitle, action: nil, keyEquivalent: "")
            item.image = icon(Command.more.label.1)
            let sub = NSMenu(title: Command.more.menuTitle)
            for command in extra { add(command, to: sub, title: command.nestedMenuTitle) }
            menu.setSubmenu(sub, for: item)
        }
        return menu
    }
    @objc func run(_ sender: NSMenuItem) {
        guard let request = requests[sender.tag] else { return }
        do {
            let inbox = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("MenuRequests")
            try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
            let token = UUID().uuidString
            let path = inbox.appendingPathComponent(token)
            try JSONEncoder().encode(request).write(to: path, options: .atomic)
            guard NSWorkspace.shared.open(URL(string: "desktools-local://run/" + token)!) else { throw failure("无法打开右键拓展应用。") }
        } catch { showOperationError(error) }
    }
}
