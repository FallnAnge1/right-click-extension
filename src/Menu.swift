import FinderSync
@objc(DesktopMenu) final class DesktopMenu: FIFinderSync {
    private var requests: [Int: Request] = [:]
    private var nextID = 0
    private var snapshot: Snapshot?
    private struct Snapshot {
        let signature: [Date?]
        let disabled = disabledCommands(host: false)
        let templates = templateNames(host: false)
        let recent = MenuLists.recent.read(host: false)
        let familyOrder = MenuLists.familyOrder.read(host: false)
        let order = MenuLists.order.read(host: false)
        let count = shelfCount(host: false)
        let places: [String]
        init(signature: [Date?]) {
            self.signature = signature
            places = preferenceStrings(placesFile(host:false),host:false)
        }
    }

    private func configuration() -> Snapshot {
        // All settings are saved by atomic replacement, changing the parent directory.
        let signature = [switchesFile(host: false).deletingLastPathComponent(), templateDirectory(host: false)].map {
            try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }
        if let snapshot, snapshot.signature == signature, signature[0] != nil { return snapshot }
        let fresh = Snapshot(signature: signature)
        snapshot = fresh
        return fresh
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
        let config = configuration()
        let disabled = Command.menuSettings(config.disabled, option: NSEvent.modifierFlags.contains(.option))
        let places = config.places
        let templates = config.templates
        let count = config.count
        let singleFolder = selected.count == 1 && selected[0].hasDirectoryPath && !NSWorkspace.shared.isFilePackage(atPath: selected[0].path)
        let format = clipboardFormat(.general)
        let groups = Command.groups(disabled: disabled, selected: !selected.isEmpty,
                                    zipArchive: selected.allSatisfy { !$0.hasDirectoryPath && $0.pathExtension.lowercased() == "zip" },
                                    archiveOnly: selected.allSatisfy { !$0.hasDirectoryPath && ["zip","rar","7z","tar","gz","tgz","bz2","xz","zst","lz4","tbz","tbz2","txz","cab","dmg","iso","zipx"].contains($0.pathExtension.lowercased()) },
                                    hasFile: selected.contains { !$0.hasDirectoryPath },
                                    canPaste: NSPasteboard.general.availableType(from: [cutType]) != nil,
                                    folderTarget: singleFolder, canUndo: usableJournal(undoFile(host: false)), canUndoRename: usableJournal(renameUndoFile(host: false)),
                                    canBookmark: !selected.isEmpty && selected.allSatisfy { $0.hasDirectoryPath && !NSWorkspace.shared.isFilePackage(atPath: $0.path) } && selected.contains { !places.contains($0.standardizedFileURL.path) },
                                    canRename: selected.count > 1,
                                    hasExtension: selected.allSatisfy { !$0.hasDirectoryPath && !$0.pathExtension.isEmpty },
                                    canFileFolder: !selected.isEmpty && selected.allSatisfy { !$0.hasDirectoryPath },
                                    hasImages: !selected.isEmpty && selected.allSatisfy(isSupportedImage),
                                    multiple: selected.count > 1, clipboard: format != nil, templates: !templates.isEmpty, shelfCount: count)
        let recent = config.recent.filter { path in
            var info = stat()
            if stat(path, &info) == 0 { return info.st_mode & S_IFMT == S_IFDIR }
            // Finder Sync may not have access to a directory the host can read.
            return errno == EPERM
        }
        let layout = MenuLayout(groups: groups, settings: disabled, order: config.order,
                                selected: !selected.isEmpty, templates: templates, places: places,
                                recent: recent, count: count, format: format, familyOrder: config.familyOrder, sources: selected)
        func add(_ entry: MenuEntry, to target: NSMenu, submenu: Bool = false) -> NSMenuItem {
            let item = target.addItem(withTitle: entry.title, action: submenu ? nil : #selector(run(_:)), keyEquivalent: "")
            item.image = menuIcon(entry.symbol)
            if !submenu {
                item.target = self
                nextID += 1
                item.tag = nextID
                let action = entry.command.rawValue + (entry.other ? "Other" : "")
                requests[nextID] = Request(action: action, directory: dir, files: selected, place: entry.place)
            }
            return item
        }
        for group in layout.primary {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            for command in group {
                let children = layout.children[command]
                let item = add(layout.entry(command), to: menu, submenu: children != nil)
                if let children {
                    let sub = NSMenu(title: command.menuTitle)
                    for section in children {
                        if sub.numberOfItems > 0 { sub.addItem(.separator()) }
                        for entry in section { _ = add(entry, to: sub) }
                    }
                    menu.setSubmenu(sub, for: item)
                }
            }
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
