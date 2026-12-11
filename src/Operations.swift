import AppKit
let titleForType = ["docx":"文字文档", "xlsx":"工作表", "pptx":"演示文稿", "txt":"文本"]
func freeURL(_ url: URL, directory: Bool = false) -> URL {
    let ext = directory ? "" : url.pathExtension
    let stem = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
    var result = url
    var count = 1
    while fm.fileExists(atPath: result.path) || (try? fm.destinationOfSymbolicLink(atPath: result.path)) != nil {
        count += 1
        let name = stem + " " + String(count) + (ext.isEmpty ? "" : "." + ext)
        result = url.deletingLastPathComponent().appendingPathComponent(name)
    }
    return result
}
func newFile(_ ext: String, in directory: URL, named input: String? = nil) throws -> URL {
    guard let title = titleForType[ext] else { throw failure("不支持的文件格式。") }
    var stem = (input ?? "新建" + title).trimmingCharacters(in: .whitespacesAndNewlines)
    if stem.lowercased().hasSuffix("." + ext) { stem.removeLast(ext.count + 1) }
    guard !stem.isEmpty, stem != ".", stem != "..", !stem.contains("/"), !stem.contains(":"),
          stem.rangeOfCharacter(from: .controlCharacters) == nil else { throw failure("请输入有效的文件名。") }
    let file = freeURL(directory.appendingPathComponent(stem + "." + ext))
    let data: Data
    if ext == "txt" { data = Data() }
    else {
        guard let template = Bundle.main.url(forResource: "Blank", withExtension: ext, subdirectory: "Templates") else {
            throw failure("缺少内置文档模板。")
        }
        data = try Data(contentsOf: template)
    }
    try data.write(to: file, options: .withoutOverwriting)
    return file
}
@discardableResult
func transfer(_ src: URL, to directory: URL, move: Bool) throws -> URL? {
    let parent = directory.resolvingSymlinksInPath().standardizedFileURL
    let real = src.resolvingSymlinksInPath().standardizedFileURL
    if move && src.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == parent.path { return nil }
    if parent.path == real.path || parent.path.hasPrefix(real.path + "/") { throw failure("不能把文件夹放进自身。") }
    let dest = freeURL(directory.appendingPathComponent(src.lastPathComponent), directory: src.hasDirectoryPath)
    if move { try fm.moveItem(at: src, to: dest) } else { try fm.copyItem(at: src, to: dest) }
    return dest
}
func makeFolders(_ files: [URL]) throws {
    for file in files where !file.hasDirectoryPath {
        let stem = file.deletingPathExtension().lastPathComponent
        let folder = freeURL(file.deletingLastPathComponent().appendingPathComponent(stem), directory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    }
}
// macOS has no default compression-app association for ordinary files.
func handOffArchive(_ files: [URL], unpack: Bool) -> Bool {
    let bundleID = "com.jinghaoshe.ezip"
    guard !files.isEmpty,
          let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
              .first(where: { $0.isFinishedLaunching && !$0.isTerminated }),
          let url = app.bundleURL, let provider = Bundle(url: url) else { return false }

    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let filenames = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    if unpack { pasteboard.writeObjects(files as [NSURL]) }
    else { pasteboard.declareTypes([filenames], owner: nil) }
    guard pasteboard.setPropertyList(files.map(\.path), forType: filenames) else { return false }
    let service = unpack ? "Decompress with MacZip" : "Compress with MacZip"
    let localized = provider.localizedString(forKey: service, value: service, table: "ServicesMenu")
    return NSPerformService(localized, pasteboard)
        || (localized != service && NSPerformService(service, pasteboard))
}

private func runArchiveTool(_ arguments: [String], in directory: URL) throws {
    let process = Process()
    let errors = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
    process.currentDirectoryURL = directory
    process.arguments = arguments
    process.standardError = errors
    process.standardOutput = FileHandle.nullDevice
    try process.run()
    let message = errors.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw failure(String(decoding: message, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
func archive(_ files: [URL], in directory: URL, unpack: Bool) throws -> [URL] {
    guard !files.isEmpty else { return [] }
    var outputs: [URL] = []
    // Keep partial outputs isolated until the archive tool succeeds.
    let scratch = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: directory, create: true)
    defer { try? fm.removeItem(at: scratch) }
    if unpack {
        for file in files {
            guard file.pathExtension.lowercased() == "zip" else { throw failure("请选中 ZIP 文件。") }
            let staged = scratch.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: staged, withIntermediateDirectories: false)
            try runArchiveTool(["-xf", file.path, "--no-same-owner", "--no-same-permissions"], in: staged)
            let output = freeURL(directory.appendingPathComponent(file.deletingPathExtension().lastPathComponent), directory: true)
            try fm.moveItem(at: staged, to: output)
            outputs.append(output)
        }
    } else {
        let parent = files[0].deletingLastPathComponent()
        guard files.allSatisfy({ $0.deletingLastPathComponent().path == parent.path }) else {
            throw failure("请选择同一文件夹里的文件进行压缩。")
        }
        let name = files.count == 1 ? files[0].deletingPathExtension().lastPathComponent : "归档"
        let temp = scratch.appendingPathComponent("result.zip")
        try runArchiveTool(["-a", "-cf", temp.path, "--"] + files.map { "./" + $0.lastPathComponent }, in: parent)
        let output = freeURL(directory.appendingPathComponent(name + ".zip"))
        try fm.moveItem(at: temp, to: output)
        outputs.append(output)
    }
    return outputs
}

struct MoveRecord: Codable {
    let source: URL
    let current: URL
    let device: Int32
    let inode: UInt64
    let birth: Int
    let nanos: Int
    let createdFolder: URL?

    init(source: URL, current: URL, createdFolder: URL? = nil) throws {
        let info = try Self.info(current)
        self.source = source
        self.current = current
        self.createdFolder = createdFolder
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
    func validate() throws {
        let info = try Self.info(current)
        guard device == info.st_dev, inode == info.st_ino, birth == info.st_birthtimespec.tv_sec, nanos == info.st_birthtimespec.tv_nsec else {
            throw failure("目标位置的文件已被替换，无法撤销：" + current.path)
        }
        var existing = stat()
        guard lstat(source.path, &existing) != 0, errno == ENOENT else {
            throw failure("原位置已有同名项目或无法访问。请先处理后再撤销：" + source.path)
        }
    }
}
func saveMoves(_ records: [MoveRecord], at file: URL) throws {
    if records.isEmpty { try fm.removeItem(at: file) }
    else { try JSONEncoder().encode(records).write(to: file, options: .atomic) }
}
func undoMoves(at file: URL) throws {
    var records = try JSONDecoder().decode([MoveRecord].self, from: Data(contentsOf: file))
    for record in records { try record.validate() }
    while let record = records.last {
        try record.validate()
        try fm.moveItem(at: record.current, to: record.source)
        if let folder = record.createdFolder { _ = rmdir(folder.path) }
        records.removeLast()
        try saveMoves(records, at: file)
    }
}
