import AppKit
import UniformTypeIdentifiers
struct Request: Codable {
    let action: String
    let directory: URL
    let files: [URL]
    var place: String? = nil
}
let extensionID = "local.fallenangel.DesktopTools.Menu"
let cutType = NSPasteboard.PasteboardType("local.fallenangel.DesktopTools.cut")
let fm = FileManager.default
func failure(_ message: String) -> NSError {
    NSError(domain: "右键拓展", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

func showOperationError(_ error: Error) {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "无法完成操作"
    alert.informativeText = error.localizedDescription
    alert.addButton(withTitle: "好")
    NSApp.activate(ignoringOtherApps: true)
    alert.runModal()
}

enum Command: String, CaseIterable, Identifiable {
    case convertImage, zipAirDrop, airDrop, archives, info, imageTools, folderTools, shelf, ocr, limitJPEG, stitch, zipCopy, pasteFile, separateZIP, backup, template, resizeImages, imagesPDF, totalSize, copyList, folderAndMove, more, rename, undoRename, undoMove, bookmark, named, new, docx, xlsx, pptx, txt, zip, unzip, path, name, nameWithoutExtension, copy, move, cut, folders, paste, favorite, terminal
    var id: String { rawValue }
    var label: (String, String) {
        switch self {
        case .archives: return ("压缩与解压","shippingbox.fill")
        case .info: return ("拷贝信息","list.clipboard")
        case .imageTools: return ("图片工具","photo")
        case .folderTools: return ("文件夹操作","folder.badge.gearshape")
        case .shelf: return ("文件暂存区","tray.full")
        case .ocr: return ("识别并拷贝文字","text.viewfinder")
        case .limitJPEG: return ("压缩到指定大小…","arrow.down.right.and.arrow.up.left.circle")
        case .stitch: return ("拼接图片…","rectangle.split.2x1")
        case .zipAirDrop: return ("压缩后隔空投送…","paperplane.fill")
        case .zipCopy: return ("压缩并拷贝 ZIP","doc.zipper")
        case .pasteFile: return ("粘贴为文件","doc.badge.arrow.up")
        case .separateZIP: return ("分别压缩为 ZIP","square.stack.3d.up")
        case .backup: return ("快速备份","clock.arrow.circlepath")
        case .template: return ("从模板新建","doc.text")
        case .convertImage: return ("转换图片格式…","photo.on.rectangle")
        case .resizeImages: return ("缩放与压小图片…","arrow.down.right.and.arrow.up.left")
        case .imagesPDF: return ("图片转 PDF…","doc.richtext.fill")
        case .totalSize: return ("显示总大小","internaldrive")
        case .copyList: return ("拷贝文件清单","list.bullet.rectangle")
        case .folderAndMove: return ("按文件名建文件夹并移入","folder.fill.badge.plus")
        case .more: return ("更多操作","ellipsis.circle")
        case .rename: return ("批量改名…","pencil.line")
        case .undoRename: return ("撤销上一次批量改名","pencil.circle")
        case .undoMove: return ("撤销上一次移动","arrow.uturn.backward")
        case .bookmark: return ("加入常用目录","bookmark")
        case .named: return ("命名后新建…","square.and.pencil")
        case .new: return ("新建文件","doc.badge.plus")
        case .docx: return ("Word 文档","doc.richtext")
        case .xlsx: return ("Excel 表格","tablecells")
        case .pptx: return ("PowerPoint 演示","play.rectangle")
        case .txt: return ("TXT 文本","doc.plaintext")
        case .zip: return ("压缩（自动选择）","archivebox")
        case .unzip: return ("解压 ZIP（自动选择）","shippingbox")
        case .path: return ("拷贝当前目录路径","link")
        case .nameWithoutExtension: return ("拷贝名称（不含扩展名）","character.cursor.ibeam")
        case .name: return ("拷贝名称","text.alignleft")
        case .airDrop: return ("隔空投送…","airplayaudio")
        case .copy: return ("复制到","doc.on.doc")
        case .move: return ("移动到","folder")
        case .cut: return ("剪切","scissors")
        case .folders: return ("按文件名新建文件夹","folder.badge.plus")
        case .paste: return ("粘贴到此处","clipboard")
        case .favorite: return ("常用目录","star")
        case .terminal: return ("进入终端","terminal")
        }
    }
    static let families: [(parent: Command, members: [Command])] = [
        (.archives,[.unzip,.zip,.separateZIP,.zipCopy,.zipAirDrop]),
        (.info,[.name,.nameWithoutExtension,.copyList]),
        (.folderTools,[.folders,.folderAndMove]),
        (.imageTools,[.ocr,.convertImage,.resizeImages,.limitJPEG,.imagesPDF,.stitch])
    ]
    static func familyOrder(_ order: [String]) -> [Command] {
        var seen = Set<Command>()
        let parents = families.map { $0.parent }
        return (order.compactMap(Command.init(rawValue:)) + parents).filter { parents.contains($0) && seen.insert($0).inserted }
    }
    var ungroupKey: String { "ungroup." + rawValue }
    static let compactKey = "compactMenu"
    static let compactChoices: [Self] = [
        .new,.pasteFile,.shelf,.ocr,.limitJPEG,.stitch,.zipCopy,.zipAirDrop,.zip,.separateZIP,.backup,.unzip,.path,.name,.nameWithoutExtension,.airDrop,.copy,.move,
        .cut,.paste,.rename,.folders,.folderAndMove,.convertImage,.resizeImages,.imagesPDF,.totalSize,.copyList,.bookmark,.favorite,.terminal,.undoMove,.undoRename
    ]
    var compactOverrideKey: String { "compactOverride." + rawValue }
    var compactDefault: Bool {
        [.new,.shelf,.airDrop,.zip,.unzip,.path,.move,.favorite,.paste,.undoMove,.undoRename].contains(self)
    }
    func staysInCompactMenu(_ settings: Set<String>) -> Bool {
        compactDefault != settings.contains(compactOverrideKey)
    }
    static let formats: [Self] = [.txt,.docx,.xlsx,.pptx]
    var usesPlaces: Bool { self == .copy || self == .move || self == .favorite }
    var menuTitle: String { label.0 }
    var nestedMenuTitle: String {
        if self == .favorite { return "打开常用目录…" }
        return usesPlaces ? menuTitle + "…" : menuTitle
    }
    static func menuSettings(_ settings: Set<String>, option: Bool) -> Set<String> {
        guard option, !settings.contains("disableOption") else { return settings }
        return settings.subtracting([compactKey]).union(["allContexts"])
    }
    static func groups(disabled: Set<String>, selected: Bool, zipArchive: Bool = false, archiveOnly: Bool = false, hasFile: Bool, canPaste: Bool, folderTarget: Bool = false, canUndo: Bool = false, canUndoRename: Bool = false, canBookmark: Bool = false, canRename: Bool = false, hasExtension: Bool = false, canFileFolder: Bool = false, hasImages: Bool = false, multiple: Bool = false, clipboard: Bool = false, templates: Bool = false, shelfCount: Int = 0) -> [[Self]] {
        let smart = !disabled.contains("allContexts")
        var create: [Self] = []
        if !selected || !smart {
            if templates || formats.contains(where: { !disabled.contains($0.rawValue) }) { create.append(.new) }
            if clipboard { create.append(.pasteFile) }
        }
        var organize: [Self] = selected ? [.airDrop,.copy,.move,.cut,.backup] : []
        if multiple { organize.append(.totalSize) }
        if selected && (multiple || !smart) { organize.append(.copyList) }
        if selected || shelfCount > 0 { organize.append(.shelf) }
        if canRename { organize.append(.rename) }
        if hasFile && (!smart || canFileFolder) { organize.append(.folders) }
        if canFileFolder { organize.append(.folderAndMove) }
        var imageActions: [Self] = hasImages ? [.ocr,.convertImage,.resizeImages,.limitJPEG,.imagesPDF] : []
        if hasImages && multiple { imageActions.append(.stitch) }
        if !smart { organize += imageActions; imageActions = [] }
        if canPaste && (!selected || folderTarget || !smart) { organize.append(.paste) }
        if canUndo { organize.append(.undoMove) }
        if canUndoRename { organize.append(.undoRename) }
        var compression: [Self] = multiple ? [.zip,.separateZIP,.zipCopy,.zipAirDrop] : [.zip,.zipCopy,.zipAirDrop]
        if smart && (zipArchive || archiveOnly) {
            compression = multiple ? [.zipCopy,.zipAirDrop] : []
        }
        let names: [Self] = hasExtension ? [.name,.nameWithoutExtension] : [.name]
        let locations: [Self] = canBookmark ? [.bookmark,.favorite,.terminal] : [.favorite,.terminal]
        let groups: [[Self]] = selected
            ? [imageActions, (zipArchive ? [.unzip] : []) + compression + create, names + organize, locations]
            : [create + [.favorite,.path,.terminal], organize]
        return groups.map { group in group.filter { !disabled.contains($0 == .paste ? "cut" : $0.rawValue) } }.filter { !$0.isEmpty }
    }
}
func switchesFile(host: Bool) -> URL {
    let library = host
        ? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Containers/" + extensionID + "/Data/Library")
        : fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]
    return library.appendingPathComponent("Application Support/DesktopTools/menu.json")
}
// Keep a last readable copy for the host and Finder Sync. Never back up a
// malformed write over a working copy.
func preferenceStrings(_ file: URL, host: Bool) -> [String] {
    let backup = file.appendingPathExtension("backup")
    func load(_ url: URL) -> [String]? {
        guard let data = try? Data(contentsOf:url) else { return nil }
        return try? JSONDecoder().decode([String].self,from:data)
    }
    if let values = load(file) {
        if host && load(backup) != values {
            try? JSONEncoder().encode(values).write(to:backup,options:.atomic)
        }
        return values
    }
    guard let saved = load(backup) else { return [] }
    if host { try? JSONEncoder().encode(saved).write(to:file,options:.atomic) }
    return saved
}

func disabledCommands(host: Bool) -> Set<String> {
    Set(preferenceStrings(switchesFile(host:host), host:host))
}

func placesFile(host: Bool) -> URL { switchesFile(host: host).deletingLastPathComponent().appendingPathComponent("places.json") }

func undoFile(host: Bool) -> URL { switchesFile(host: host).deletingLastPathComponent().appendingPathComponent("last-move.json") }

let openNewDocumentsKey = "openNewDocuments"
let revealZIPContentsKey = "revealZIPContents"

func renameUndoFile(host: Bool) -> URL { switchesFile(host: host).deletingLastPathComponent().appendingPathComponent("last-batch-rename.json") }


let cleanZIPKey = "windowsCompatibleZIP"
let revealZIPOutputKey = "revealZIPOutput"

func canConvertToJPEG(_ url: URL) -> Bool {
    guard !url.hasDirectoryPath, let type = UTType(filenameExtension: url.pathExtension) else { return false }
    return type.conforms(to: .image) && !type.conforms(to: .jpeg)
        && ["png","heic","heif","webp","tiff","tif","bmp"].contains(url.pathExtension.lowercased())
}

func placeSymbol(_ path: String) -> String {
    let url = URL(fileURLWithPath: path).standardizedFileURL
    let home = URL(fileURLWithPath: NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory(), isDirectory: true)
    for (name, symbol) in [("Desktop","desktopcomputer"), ("Documents","doc.text"),
                           ("Downloads","arrow.down.circle"), ("Pictures","photo"),
                           ("Music","music.note"), ("Movies","film"), ("Applications","square.grid.2x2")] {
        if url.path == home.appendingPathComponent(name).path || (name == "Applications" && url.path == "/Applications") {
            return symbol
        }
    }
    return url.path == home.path ? "house" : "folder"
}


func isSupportedImage(_ url: URL) -> Bool {
    canConvertToJPEG(url) || (!url.hasDirectoryPath && ["jpg","jpeg"].contains(url.pathExtension.lowercased()))
}

enum MenuLists: String {
    case recent, familyOrder, order = "compact-order"

    func file(host: Bool) -> URL {
        switchesFile(host: host).deletingLastPathComponent().appendingPathComponent(rawValue + ".json")
    }

    func read(host: Bool) -> [String] {
        preferenceStrings(file(host:host), host:host)
    }

    func save(_ values: [String]) throws {
        let url = file(host: true)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(values).write(to: url, options: .atomic)
        _ = preferenceStrings(url,host:true)
    }
}

extension Command {
    static func ordered(_ order: [String]) -> [Self] {
        var seen = Set<Self>()
        return (order.compactMap(Self.init(rawValue:)) + compactChoices)
            .filter { compactChoices.contains($0) && seen.insert($0).inserted }
    }

    static func primaryGroups(_ groups: [[Self]], settings: Set<String>, order: [String]) -> [[Self]] {
        guard settings.contains(compactKey) else { return groups }
        let visible = groups.flatMap { $0 }.filter { $0.staysInCompactMenu(settings) }
        if order.isEmpty { return groups.map { $0.filter { visible.contains($0) } }.filter { !$0.isEmpty } }
        let sorted = ordered(order).filter { visible.contains($0) }
        return sorted.isEmpty ? [] : [sorted]
    }
}

let renameNewKey = "renameNewDocument"
func templateDirectory(host: Bool) -> URL {
    switchesFile(host: host).deletingLastPathComponent().appendingPathComponent("Templates", isDirectory: true)
}
func templateNames(host: Bool) -> [String] {
    let files = (try? fm.contentsOfDirectory(at: templateDirectory(host: host), includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: .skipsHiddenFiles)) ?? []
    return files.filter { file in
        guard Command.formats.contains(where: { $0.rawValue == file.pathExtension.lowercased() }),
              let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return info.isRegularFile == true && info.isSymbolicLink == false
    }.map(\.lastPathComponent).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}
func clipboardFormat(_ board: NSPasteboard) -> String? {
    guard board.availableType(from: [.fileURL, cutType]) == nil else { return nil }
    if board.availableType(from: [.png,.tiff]) != nil { return "png" }
    return board.availableType(from: [.string]) == nil ? nil : "txt"
}

func shelfFile(host: Bool) -> URL {
    switchesFile(host: host).deletingLastPathComponent().appendingPathComponent("shelf.json")
}
func shelfCount(host: Bool) -> Int {
    guard let data = try? Data(contentsOf: shelfFile(host: host)) else { return 0 }
    return (try? JSONSerialization.jsonObject(with: data) as? [Any])?.count ?? 0
}
enum ShelfAction: String {
    case add, view, copy, move, zip, airDrop, clear
    static func items(selected: Bool, count: Int) -> [(Self,String,String)] {
        var rows: [(Self,String,String)] = []
        if selected { rows.append((.add,"加入暂存区","tray.and.arrow.down")) }
        if count > 0 {
            rows.append((.view,"查看暂存区（\(count)）","list.bullet"))
            if !selected {
                rows += [(.copy,"全部复制到此处","doc.on.doc"),(.move,"全部移动到此处","folder"),(.zip,"打包为 ZIP","archivebox")]
            }
            rows.append((.airDrop,"全部隔空投送…","airplayaudio"))
            rows.append((.clear,"清空暂存区","clear"))
        }
        return rows
    }
}


// Finder can flatten template images across the extension boundary.
// Render the symbol and background together before passing them to Finder.
private let menuIcons = NSCache<NSString, NSImage>()

private func menuTint(_ symbol: String) -> NSColor {
    switch symbol {
    case "shippingbox.fill", "archivebox", "doc.zipper", "shippingbox", "square.stack.3d.up":
        return .systemIndigo
    case "list.clipboard", "link", "text.alignleft", "character.cursor.ibeam", "list.bullet.rectangle":
        return .systemTeal
    case "doc.badge.plus", "tablecells", "square.and.pencil", "arrow.down.circle", "clock.arrow.circlepath":
        return .systemGreen
    case "bookmark", "star", "play.rectangle", "tray.full", "tray.and.arrow.down":
        return .systemOrange
    case "doc.richtext.fill", "photo", "text.viewfinder", "rectangle.split.2x1", "arrow.down.right.and.arrow.up.left",
         "arrow.down.right.and.arrow.up.left.circle", "film":
        return .systemPurple
    case "terminal", "internaldrive", "ellipsis.circle", "clock": return .systemGray
    case "scissors", "clear", "music.note": return .systemPink
    default: return .systemBlue
    }
}

func menuIcon(_ name: String) -> NSImage {
    if let cached = menuIcons.object(forKey: name as NSString) { return cached }
    let size = NSSize(width: 16, height: 16)
    let result = NSImage(size: size)
    let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        ?? NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
    let configuration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
    guard let glyph = symbol?.withSymbolConfiguration(configuration),
          let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
              colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return symbol ?? result }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let bounds = NSRect(x: 0, y: 0, width: 32, height: 32)
    let scale = 23 / max(1, max(glyph.size.width, glyph.size.height))
    let width = glyph.size.width * scale
    let height = glyph.size.height * scale
    let rect = NSRect(x: (32-width)/2, y: (32-height)/2, width: width, height: height)
    glyph.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
    NSColor.white.setFill()
    bounds.fill(using: .sourceIn)
    context.compositingOperation = .destinationOver
    menuTint(name).setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
    NSGraphicsContext.restoreGraphicsState()
    bitmap.size = size
    result.addRepresentation(bitmap)
    result.isTemplate = false
    menuIcons.setObject(result, forKey: name as NSString)
    return result
}

func availableRecent() -> [String] {
    MenuLists.recent.read(host: true).filter { path in
        var folder: ObjCBool = false
        return fm.fileExists(atPath: path, isDirectory: &folder) && folder.boolValue && fm.isReadableFile(atPath: path)
    }
}

func directoryLabels(_ paths: [String]) -> [String: String] {
    let unique = Set(paths)
    var labels = Dictionary(uniqueKeysWithValues: unique.map { ($0, fm.displayName(atPath: $0)) })
    let duplicates = Dictionary(grouping: unique, by: { labels[$0] ?? $0 })
    for (name, matches) in duplicates where matches.count > 1 {
        let components = matches.map { ($0 as NSString).pathComponents.dropLast() }
        var depth = 1
        while depth < (components.map(\.count).max() ?? 1) &&
              Set(components.map { $0.suffix(depth).joined(separator: "/") }).count < matches.count {
            depth += 1
        }
        for (path, parent) in zip(matches, components) {
            labels[path] = name + " · " + parent.suffix(depth).joined(separator: "/")
        }
    }
    return labels
}

struct MenuEntry {
    let command: Command
    let title: String
    let symbol: String
    let place: String?
    let other: Bool

    init(_ command: Command, title: String? = nil, symbol: String? = nil, place: String? = nil, other: Bool = false) {
        self.command = command
        self.title = title ?? command.menuTitle
        self.symbol = symbol ?? command.label.1
        self.place = place
        self.other = other
    }
}

extension MenuEntry {
    var sortID: String { command.rawValue + "/" + (place ?? "") }
}

// Reorder the slots that are present in this context, retaining hidden commands.
func arranged<T>(_ sections: [[T]], scope: String, order: [String], id: (T) -> String) -> [[T]] {
    let prefix = "sort." + scope + "."
    let keys = order.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    guard !keys.isEmpty else { return sections }
    let items = sections.flatMap { $0 }
    var ranked = items.filter { keys.contains(id($0)) }.sorted {
        keys.firstIndex(of:id($0))! < keys.firstIndex(of:id($1))!
    }.makeIterator()
    return sections.map { row in row.map { keys.contains(id($0)) ? (ranked.next() ?? $0) : $0 } }
}

struct MenuLayout {
    var primary: [[Command]] = []
    var children: [Command: [[MenuEntry]]] = [:]
    var format: String?

    func entry(_ command: Command) -> MenuEntry {
        if command == .pasteFile, let format {
            return MenuEntry(command, title: "粘贴为 " + format.uppercased() + " 文件", place: format)
        }
        return MenuEntry(command)
    }

    init(groups: [[Command]], settings: Set<String>, order: [String], selected: Bool,
         templates: [String], places: [String], recent: [String], count: Int, format: String?, familyOrder: [String] = [], sources: [URL] = []) {
        self.format = format
        let commands = groups.flatMap { $0 }
        if commands.contains(.new) {
            let formats = Command.formats.filter { !settings.contains($0.rawValue) }
            children[.new] = [formats.isEmpty ? [] : [MenuEntry(.named)], formats.map { MenuEntry($0) },
                templates.map { MenuEntry(.template, title: $0, place: $0) }].filter { !$0.isEmpty }
        }
        if commands.contains(.shelf) {
            let actions = ShelfAction.items(selected: selected, count: count).filter { $0.0 != .airDrop || !settings.contains("airDrop") }
            let sections: [[ShelfAction]] = [[.add,.view],[.copy,.move,.zip,.airDrop],[.clear]]
            children[.shelf] = sections.map { section in
                actions.filter { section.contains($0.0) }.map {
                    MenuEntry(.shelf, title: $0.1, symbol: $0.2, place: $0.0.rawValue)
                }
            }.filter { !$0.isEmpty }
        }
        let recentPaths = settings.contains("noRecent") ? [] : Array(recent.prefix(5))
        let labels = directoryLabels(places + recentPaths)
        let allowed = Set((places + recentPaths).filter { validDestination($0, for: sources) })
        let destinations = places.map { ($0, labels[$0] ?? $0, placeSymbol($0)) }
        for cmd in commands where cmd.usesPlaces {
            var sections: [[MenuEntry]] = []
            if cmd != .favorite && !settings.contains("noRecent") {
                sections.append(recentPaths.filter { allowed.contains($0) }.map {
                    MenuEntry(cmd, title: "最近 · " + (labels[$0] ?? $0), symbol: "clock", place: $0)
                })
            }
            sections.append(destinations.filter { cmd == .favorite || (allowed.contains($0.0) && !recentPaths.contains($0.0)) }.map { MenuEntry(cmd, title: $0.1, symbol: $0.2, place: $0.0) })
            sections.append([MenuEntry(cmd, title: "其他文件夹…", symbol: "folder.badge.plus", other: true)])
            children[cmd] = sections.filter { !$0.isEmpty }
        }
        let families = Command.families.filter { !settings.contains($0.parent.ungroupKey) }
        let visible = Command.primaryGroups(groups, settings: settings, order: order)
        let flat = visible.flatMap { $0 }
        for group in visible {
            var row: [Command] = []
            for cmd in group {
                if let (parent, members) = families.first(where: { $0.1.contains(cmd) }) {
                    let active = flat.filter { members.contains($0) }
                    if active.count > 1 {
                        if active.first == cmd {
                            let sections: [[Command]]
                            switch parent {
                            case .archives: sections = [[.unzip], [.zip, .separateZIP, .zipCopy,.zipAirDrop]]
                            case .imageTools: sections = [[.ocr], [.convertImage,.resizeImages,.limitJPEG], [.imagesPDF,.stitch]]
                            case .info: sections = [[.name,.nameWithoutExtension], [.copyList]]
                            default: sections = [active]
                            }
                            children[parent] = sections.map { section in
                                active.filter { section.contains($0) }.map { entry($0) }
                            }.filter { !$0.isEmpty }
                            row.append(parent)
                        }
                        continue
                    }
                }
                row.append(cmd)
            }
            if !row.isEmpty { primary.append(row) }
        }
        if familyOrder.contains(where: { Command(rawValue:$0) != nil }) {
            let present = Set(primary.flatMap { $0 })
            let parents = Command.familyOrder(familyOrder).filter { present.contains($0) }
            var sorted = parents.makeIterator()
            primary = primary.map { group in
                group.map { parents.contains($0) ? (sorted.next() ?? $0) : $0 }
            }
        }
        if settings.contains(Command.compactKey) {
            var extras: [[MenuEntry]] = []
            for cmd in commands where !cmd.staysInCompactMenu(settings) {
                if cmd == .new || cmd == .shelf {
                    extras += children[cmd] ?? []
                } else if cmd.usesPlaces {
                    extras.append([MenuEntry(cmd, title: cmd.nestedMenuTitle)])
                } else {
                    extras.append([entry(cmd)])
                }
            }
            if !extras.isEmpty {
                children[.more] = [extras.flatMap { $0 }]
                primary.append([.more])
            }
        }
        primary = arranged(primary, scope: "root", order: familyOrder) { $0.rawValue }
        for parent in Array(children.keys) where !parent.usesPlaces {
            children[parent] = arranged(children[parent] ?? [], scope: parent.rawValue, order: familyOrder) { $0.sortID }
        }
    }
}

struct MoveRecord: Codable {
    let source: URL
    let current: URL
    let device: Int32
    let inode: UInt64
    let birth: Int
    let nanos: Int
    let createdFolder: URL?
    // Optional for compatibility with journals written before 3.5.
    private var displacedItems: [MoveRecord]?
    var displaced: MoveRecord? { displacedItems?.first }

    init(source: URL, current: URL, createdFolder: URL? = nil, displaced: URL? = nil) throws {
        let info = try Self.info(current)
        self.source = source
        self.current = current
        self.createdFolder = createdFolder
        if let displaced {
            displacedItems = [try MoveRecord(source: current, current: displaced)]
        }
        device = info.st_dev
        inode = info.st_ino
        birth = info.st_birthtimespec.tv_sec
        nanos = info.st_birthtimespec.tv_nsec
    }
    static func info(_ url: URL) throws -> stat {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw failure("找不到或无法访问：" + url.path) }
        return info
    }
    func validateIdentity() throws {
        let info = try Self.info(current)
        guard device == info.st_dev, inode == info.st_ino, birth == info.st_birthtimespec.tv_sec, nanos == info.st_birthtimespec.tv_nsec else {
            throw failure("项目已被替换，请重新选择：" + current.path)
        }
    }
    func validate() throws {
        try validateIdentity()
        try displaced?.validateIdentity()
        var existing = stat()
        guard lstat(source.path, &existing) != 0, errno == ENOENT else {
            throw failure("原位置已有同名项目或无法访问。请先处理后再撤销：" + source.path)
        }
    }
}

func validDestination(_ path: String, for sources: [URL], sandbox: Bool = true) -> Bool {
    guard path.hasPrefix("/") else { return false }
    let target = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath().path
    for source in sources {
        let parent = source.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path
        if target == parent { return false }
        if source.hasDirectoryPath {
            let folder = source.standardizedFileURL.resolvingSymlinksInPath().path
            if target == folder || target.hasPrefix(folder + "/") { return false }
        }
    }
    var info = stat()
    if stat(target, &info) != 0 { return sandbox && errno == EPERM }
    guard info.st_mode & S_IFMT == S_IFDIR else { return false }
    return access(target, W_OK | X_OK) == 0 || (sandbox && errno == EPERM)
}

func usableJournal(_ file: URL, prune: Bool = false) -> Bool {
    guard let data = try? Data(contentsOf: file) else { return false }
    guard var records = try? JSONDecoder().decode([MoveRecord].self, from: data) else { return false }
    let originalCount = records.count
    records.removeAll { record in
        for item in [record,record.displaced].compactMap({ $0 }) {
            var info = stat()
            if lstat(item.current.path, &info) != 0 {
                // A disconnected volume or denied access does not invalidate the journal.
                if errno == ENOENT && !item.current.path.hasPrefix("/Volumes/") { return true }
                continue
            }
            if info.st_dev != item.device || info.st_ino != item.inode ||
                info.st_birthtimespec.tv_sec != item.birth || info.st_birthtimespec.tv_nsec != item.nanos { return true }
        }
        return false
    }
    if prune && (records.isEmpty || records.count != originalCount),
       (try? Data(contentsOf: file)) == data {
        do {
            if records.isEmpty { try fm.removeItem(at: file) }
            else { try JSONEncoder().encode(records).write(to: file, options: .atomic) }
        } catch { return false }
    }
    return !records.isEmpty
}
