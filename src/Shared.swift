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
    case resizeImages, imagesPDF, tagItems, imageJPEG, totalSize, copyList, folderAndMove, more, rename, undoRename, undoMove, bookmark, named, new, docx, xlsx, pptx, txt, zip, unzip, openArchive, path, name, nameWithoutExtension, copy, move, cut, folders, paste, favorite, terminal
    var id: String { rawValue }
    var label: (String, String) {
        switch self {
        case .resizeImages: return ("缩放与压小图片…","arrow.down.right.and.arrow.up.left")
        case .imagesPDF: return ("图片转 PDF…","doc.richtext")
        case .tagItems: return ("添加标签","tag")
        case .imageJPEG: return ("转换为 JPG","photo")
        case .totalSize: return ("显示总大小","internaldrive")
        case .copyList: return ("拷贝文件清单","list.bullet.rectangle")
        case .folderAndMove: return ("按文件名建文件夹并移入","folder.badge.plus")
        case .more: return ("更多操作","ellipsis.circle")
        case .rename: return ("批量改名…","pencil.line")
        case .undoRename: return ("撤销上一次批量改名","arrow.uturn.backward")
        case .undoMove: return ("撤销上一次移动","arrow.uturn.backward")
        case .bookmark: return ("加入常用目录","folder.badge.plus")
        case .named: return ("命名后新建…","square.and.pencil")
        case .new: return ("新建文件","doc.badge.plus")
        case .docx: return ("Word 文档","doc.richtext")
        case .xlsx: return ("Excel 表格","tablecells")
        case .pptx: return ("PowerPoint 演示","play.rectangle")
        case .txt: return ("TXT 文本","doc.plaintext")
        case .zip: return ("压缩（自动选择）","archivebox")
        case .unzip: return ("解压 ZIP（自动选择）","shippingbox")
        case .openArchive: return ("用默认应用打开压缩包","arrow.up.forward.app")
        case .path: return ("拷贝路径","link")
        case .nameWithoutExtension: return ("拷贝名称（不含扩展名）","textformat")
        case .name: return ("拷贝名称","textformat")
        case .copy: return ("复制到","doc.on.doc")
        case .move: return ("移动到","folder")
        case .cut: return ("剪切","scissors")
        case .folders: return ("按文件名新建文件夹","folder.badge.plus")
        case .paste: return ("粘贴到此处","doc.on.clipboard")
        case .favorite: return ("常用目录","star")
        case .terminal: return ("进入终端","terminal")
        }
    }
    static let compactKey = "compactMenu"
    static let compactChoices: [Self] = [
        .new,.zip,.unzip,.openArchive,.path,.name,.nameWithoutExtension,.copy,.move,
        .cut,.paste,.rename,.folders,.folderAndMove,.imageJPEG,.resizeImages,.imagesPDF,.tagItems,.totalSize,.copyList,.bookmark,.favorite,.terminal,.undoMove,.undoRename
    ]
    var compactOverrideKey: String { "compactOverride." + rawValue }
    var compactDefault: Bool {
        [.new,.zip,.unzip,.path,.move,.favorite,.paste,.undoMove,.undoRename].contains(self)
    }
    func staysInCompactMenu(_ settings: Set<String>) -> Bool {
        compactDefault != settings.contains(compactOverrideKey)
    }
    static let formats: [Self] = [.txt,.docx,.xlsx,.pptx]
    var usesPlaces: Bool { self == .copy || self == .move || self == .favorite }
    var menuTitle: String { label.0 }
    var nestedMenuTitle: String {
        if self == .favorite { return "打开常用目录…" }
        return usesPlaces || self == .tagItems ? menuTitle + "…" : menuTitle
    }
    static func flattenedExtras(_ groups: [[Self]], settings: Set<String>) -> [Self] {
        groups.flatMap { $0 }.filter { !$0.staysInCompactMenu(settings) }.flatMap { command in
            command == .new ? [.named] + formats.filter { !settings.contains($0.rawValue) } : [command]
        }
    }
    static func groups(disabled: Set<String>, selected: Bool, archive: Bool, zipArchive: Bool = false, hasFile: Bool, canPaste: Bool, canUndo: Bool = false, canUndoRename: Bool = false, canBookmark: Bool = false, canRename: Bool = false, canConvert: Bool = false, canFileFolder: Bool = false, hasImages: Bool = false) -> [[Self]] {
        let create: [Self] = formats.allSatisfy { disabled.contains($0.rawValue) } ? [] : [.new]
        var organize: [Self] = selected ? [.copy,.move,.cut,.totalSize,.copyList,.tagItems] : []
        if canRename { organize.append(.rename) }
        if hasFile { organize.append(.folders) }
        if canFileFolder { organize.append(.folderAndMove) }
        if canConvert { organize.append(.imageJPEG) }
        if hasImages { organize.append(contentsOf: [.resizeImages,.imagesPDF]) }
        if canPaste { organize.append(.paste) }
        if canUndo { organize.append(.undoMove) }
        if canUndoRename { organize.append(.undoRename) }
        let groups: [[Self]] = selected ? [(zipArchive ? [.unzip] : []) + (archive ? [.openArchive] : []) + [.zip] + create, [.path,.name,.nameWithoutExtension] + organize, canBookmark ? [.bookmark,.favorite,.terminal] : [.favorite,.terminal]] : [create + [.favorite,.path,.terminal], organize]
        return groups.map { group in group.filter { !disabled.contains($0 == .paste ? "cut" : $0.rawValue) } }.filter { !$0.isEmpty }
    }
}
func switchesFile(host: Bool) -> URL {
    let library = host
        ? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Containers/" + extensionID + "/Data/Library")
        : fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]
    return library.appendingPathComponent("Application Support/DesktopTools/menu.json")
}
func disabledCommands(host: Bool) -> Set<String> {
    guard let data = try? Data(contentsOf: switchesFile(host: host)) else { return [] }
    return (try? JSONDecoder().decode(Set<String>.self, from: data)) ?? []
}

func placesFile(host: Bool) -> URL { switchesFile(host: host).deletingLastPathComponent().appendingPathComponent("places.json") }

func undoFile(host: Bool) -> URL { switchesFile(host: host).deletingLastPathComponent().appendingPathComponent("last-move.json") }

let openNewDocumentsKey = "openNewDocuments"
let revealZIPContentsKey = "revealZIPContents"

func renameUndoFile(host: Bool) -> URL { switchesFile(host: host).deletingLastPathComponent().appendingPathComponent("last-batch-rename.json") }


let revealZIPOutputKey = "revealZIPOutput"

func canConvertToJPEG(_ url: URL) -> Bool {
    guard !url.hasDirectoryPath, let type = UTType(filenameExtension: url.pathExtension) else { return false }
    return type.conforms(to: .image) && !type.conforms(to: .jpeg)
        && ["png","heic","heif","webp","tiff","tif","bmp"].contains(url.pathExtension.lowercased())
}

func placeSymbol(_ path: String) -> String {
    let url = URL(fileURLWithPath: path).standardizedFileURL
    let home = fm.homeDirectoryForCurrentUser
    for (name, symbol) in [("Desktop","desktopcomputer"), ("Documents","doc.on.doc"),
                           ("Downloads","arrow.down.circle"), ("Pictures","photo"),
                           ("Music","music.note"), ("Movies","film"), ("Applications","app.dashed")] {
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
    case order = "compact-order", tags = "quick-tags"

    func file(host: Bool) -> URL {
        switchesFile(host: host).deletingLastPathComponent().appendingPathComponent(rawValue + ".json")
    }

    func read(host: Bool) -> [String] {
        if let data = try? Data(contentsOf: file(host: host)),
           let saved = try? JSONDecoder().decode([String].self, from: data) { return saved }
        return self == .tags ? ["红色", "橙色", "黄色", "绿色", "蓝色", "紫色", "灰色"] : []
    }

    func save(_ values: [String]) throws {
        let url = file(host: true)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(values).write(to: url, options: .atomic)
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
