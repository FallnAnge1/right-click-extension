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
    let stem = try documentStem(input ?? "新建" + title, ext: ext)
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
enum ConflictChoice { case both, skip, replace }

@discardableResult
func transfer(_ src: URL, to directory: URL, move: Bool,
              progress: Progress? = nil,
              validate: () throws -> Void = {},
              commit: (URL, URL?) throws -> Void = { _,_ in },
              conflict: (URL) -> ConflictChoice = { _ in .both }) throws -> URL? {
    let parent = directory.resolvingSymlinksInPath().standardizedFileURL
    let real = src.resolvingSymlinksInPath().standardizedFileURL
    if move && src.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == parent.path { return nil }
    if parent.path == real.path || parent.path.hasPrefix(real.path + "/") { throw failure("不能把文件夹放进自身。") }
    let original = directory.appendingPathComponent(src.lastPathComponent)
    var dest = freeURL(original, directory: src.hasDirectoryPath)
    var existing: MoveRecord?
    if dest != original && original.resolvingSymlinksInPath().standardizedFileURL.path != real.path {
        let identity = try MoveRecord(source: original, current: original)
        switch conflict(original) {
        case .skip: return nil
        case .both: break
        case .replace:
            let path = original.resolvingSymlinksInPath().standardizedFileURL.path
            guard !real.path.hasPrefix(path + "/") else { throw failure("不能替换源文件所在的文件夹。") }
            existing = identity
            dest = original
        }
    }
    var staged: URL?
    defer { if let staged { try? fm.removeItem(at: staged) } }
    var prepared = src
    try validate()
    if !move {
        let folder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: directory, create: true)
        staged = folder
        prepared = folder.appendingPathComponent(src.lastPathComponent)
        if let progress, (try MoveRecord.info(src).st_mode & S_IFMT) != S_IFLNK {
            try copyWithProgress(src, to: prepared, progress: progress)
        } else {
            try fm.copyItem(at: src, to: prepared)
        }
    }
    if progress?.isCancelled == true { throw CancellationError() }
    try validate()
    var displaced: NSURL?
    if let existing {
        try existing.validateIdentity()
        try fm.trashItem(at: original, resultingItemURL: &displaced)
    }
    do {
        try fm.moveItem(at: prepared, to: dest)
        do { try commit(dest, displaced as URL?) }
        catch {
            do { try fm.moveItem(at: dest, to: prepared) }
            catch { throw failure("无法回退已完成的操作，请检查 " + dest.path) }
            throw error
        }
    } catch {
        if let displaced {
            do { try fm.moveItem(at: displaced as URL, to: original) }
            catch { throw failure("原项目已保存在废纸篓：" + original.lastPathComponent) }
        }
        throw error
    }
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

private func runArchiveTool(_ arguments: [String], in directory: URL, progress: Progress?) throws {
    if progress?.isCancelled == true { throw CancellationError() }
    let process = Process()
    let errors = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
    process.currentDirectoryURL = directory
    if arguments.contains("--no-mac-metadata") {
        process.environment = ProcessInfo.processInfo.environment.merging(["COPYFILE_DISABLE":"1"]) { _, new in new }
    }
    process.arguments = arguments
    process.standardError = errors
    process.standardOutput = FileHandle.nullDevice
    try process.run()
    progress?.cancellationHandler = { [weak process] in
        if let process, process.isRunning { process.terminate() }
    }
    defer { progress?.cancellationHandler = nil }
    if progress?.isCancelled == true && process.isRunning { process.terminate() }
    let message = errors.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    if progress?.isCancelled == true { throw CancellationError() }
    guard process.terminationStatus == 0 else {
        throw failure(String(decoding: message, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
func archive(_ files: [URL], in directory: URL, unpack: Bool, clean: Bool = UserDefaults.standard.bool(forKey: cleanZIPKey), progress: Progress? = nil) throws -> [URL] {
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
            try runArchiveTool(["-xf", file.path, "--no-same-owner", "--no-same-permissions"], in: staged, progress:progress)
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
        var arguments = ["-a", "-cf", temp.path]
        if clean {
            guard !files.contains(where: { [".DS_Store", "__MACOSX"].contains($0.lastPathComponent) || $0.lastPathComponent.hasPrefix("._") }) else {
                throw failure("选中的项目包含将被过滤的 Mac 元数据，请取消选择这些项目或关闭「兼容 Windows」。")
            }
            arguments += ["--no-mac-metadata", "--no-xattrs", "--exclude=.DS_Store", "--exclude=__MACOSX", "--exclude=._*"]
        }
        progress?.setUserInfoObject(temp,forKey:ProgressUserInfoKey("DesktopTools.zipFile"))
        defer { progress?.setUserInfoObject(nil,forKey:ProgressUserInfoKey("DesktopTools.zipFile")) }
        try runArchiveTool(arguments + ["--"] + files.map { "./" + $0.lastPathComponent }, in: parent, progress:progress)
        let output = freeURL(directory.appendingPathComponent(name + ".zip"))
        try fm.moveItem(at: temp, to: output)
        outputs.append(output)
    }
    return outputs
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
        var restored = false
        do {
            if let previous = record.displaced {
                try fm.moveItem(at: previous.current, to: record.current)
                restored = true
            }
            records.removeLast()
            try saveMoves(records, at: file)
        } catch {
            if restored, let previous = record.displaced {
                try fm.moveItem(at: record.current, to: previous.current)
            }
            try fm.moveItem(at: record.source, to: record.current)
            throw error
        }
        if let folder = record.createdFolder { _ = rmdir(folder.path) }
    }
}

func documentStem(_ input: String, ext: String) throws -> String {
    var stem = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if stem.lowercased().hasSuffix("." + ext.lowercased()) { stem.removeLast(ext.count + 1) }
    guard !stem.isEmpty, stem != ".", stem != "..", !stem.contains("/"), !stem.contains(":"),
          stem.rangeOfCharacter(from: .controlCharacters) == nil else { throw failure("请输入有效的文件名。") }
    return stem
}

func saveClipboard(_ board: NSPasteboard, expected: String?, in directory: URL) throws -> URL {
    guard let format = clipboardFormat(board), expected == format else { throw failure("剪贴板已变化，请重新打开右键菜单。") }
    let bytes: Data
    if format == "png" {
        guard let data = board.data(forType: .png) ?? board.data(forType: .tiff),
              let bitmap = NSBitmapImageRep(data: data),
              let png = bitmap.representation(using: .png, properties: [:]) else { throw failure("无法读取剪贴板图片。") }
        bytes = png
    } else {
        guard let text = board.string(forType: .string), !text.isEmpty else { throw failure("剪贴板没有文字。") }
        bytes = Data(text.utf8)
    }
    let output = freeURL(directory.appendingPathComponent(format == "png" ? "剪贴板图片.png" : "剪贴板文本.txt"))
    try bytes.write(to: output, options: .withoutOverwriting)
    return output
}

func backupCopies(_ files: [URL]) throws -> [URL] {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
    let stamp = formatter.string(from: Date())
    var outputs: [URL] = []
    for file in files {
        let parent = file.deletingLastPathComponent()
        do {
            let folder = file.hasDirectoryPath
            let stem = folder ? file.lastPathComponent : file.deletingPathExtension().lastPathComponent
            let suffix = folder || file.pathExtension.isEmpty ? "" : "." + file.pathExtension
            let target = freeURL(parent.appendingPathComponent(stem + " 备份 " + stamp + suffix), directory: folder)
            let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: parent, create: true)
            defer { try? fm.removeItem(at: staging) }
            let copy = staging.appendingPathComponent(file.lastPathComponent)
            try fm.copyItem(at: file, to: copy)
            try fm.moveItem(at: copy, to: target)
            outputs.append(target)
        } catch {
            throw failure("已完成 \(outputs.count) 项，在「\(file.lastPathComponent)」处停止。\(error.localizedDescription)")
        }
    }
    return outputs
}

@discardableResult
func copyDocument(_ source: URL, into folder: URL) throws -> URL {
    let output = freeURL(folder.appendingPathComponent(source.lastPathComponent))
    let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
    defer { try? fm.removeItem(at: staging) }
    let file = staging.appendingPathComponent("document")
    try Data(contentsOf: source, options: .mappedIfSafe).write(to: file, options: .withoutOverwriting)
    try fm.moveItem(at: file, to: output)
    return output
}

func loadShelf() throws -> [MoveRecord] {
    let url = shelfFile(host: true)
    guard fm.fileExists(atPath: url.path) else { return [] }
    return try JSONDecoder().decode([MoveRecord].self, from: Data(contentsOf: url))
}

func storeShelf(_ items: [MoveRecord]) throws {
    let url = shelfFile(host: true)
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(items).write(to: url, options: .atomic)
}

func combinedZIP(_ files: [URL], in directory: URL, clean: Bool = UserDefaults.standard.bool(forKey: cleanZIPKey), progress: Progress? = nil) throws -> URL {
    guard !files.isEmpty else { throw failure("没有可压缩的项目。") }
    let parent = files[0].deletingLastPathComponent()
    if files.allSatisfy({ $0.deletingLastPathComponent().path == parent.path }) {
        return try archive(files, in: directory, unpack: false, clean: clean, progress:progress)[0]
    }
    let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: directory, create: true)
    defer { try? fm.removeItem(at: staging) }
    let copies = try files.compactMap { try transfer($0, to: staging, move: false, progress:progress) }
    return try archive(copies, in: directory, unpack: false, clean: clean, progress:progress)[0]
}
