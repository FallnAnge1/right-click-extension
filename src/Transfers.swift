import AppKit
import SwiftUI

func toolDialog() -> NSAlert {
    let alert = NSAlert()
    alert.alertStyle = .informational
    alert.icon = NSApp.applicationIconImage
    alert.window.title = "右键拓展"
    return alert
}

// The destination is private staging storage until the copy has finished.
func copyWithProgress(_ source: URL, to target: URL, progress: Progress) throws {
    if progress.isCancelled { throw CancellationError() }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    process.arguments = [source.path, target.path]
    process.standardError = FileHandle.nullDevice
    try process.run()
    progress.cancellationHandler = { [weak process] in
        if let process, process.isRunning { process.terminate() }
    }
    defer { progress.cancellationHandler = nil }
    if progress.isCancelled && process.isRunning { process.terminate() }
    let bytes = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    if bytes > 4 * 1024 * 1024 && !source.hasDirectoryPath {
        while process.isRunning {
            if let copied = try? MoveRecord.info(target).st_size {
                progress.setUserInfoObject(min(0.99, Double(copied) / Double(bytes)), forKey: ProgressUserInfoKey("DesktopTools.copyFraction"))
            }
            Thread.sleep(forTimeInterval: 0.08)
        }
    }
    process.waitUntilExit()
    if progress.isCancelled { throw CancellationError() }
    guard process.terminationStatus == 0 else { throw failure("复制失败，请检查空间和权限：" + source.path) }
}

private final class TransferStatus: ObservableObject {
    @Published var filename = ""
    @Published var archiveSize = ""
    @Published var completed = 0
    @Published var fraction = 0.0
    @Published var stopping = false
    var timer: Timer?
    let progress: Progress
    init(count: Int) { progress = Progress(totalUnitCount: Int64(count)) }
}

private struct TransferView: View {
    @ObservedObject var status: TransferStatus
    let title: String
    let symbol: String
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: symbol)
                    .font(.headline)
                Spacer()
                if !status.archiveSize.isEmpty {
                    Text(status.archiveSize).foregroundStyle(.secondary).monospacedDigit()
                }
                Text("\(status.completed) / \(status.progress.totalUnitCount)").monospacedDigit()
            }
            Text(status.filename).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            if status.progress.totalUnitCount == 1 && status.fraction == 0 {
                ProgressView().progressViewStyle(.linear)
            } else {
                ProgressView(value: min(Double(status.progress.totalUnitCount), Double(status.completed) + status.fraction), total: Double(status.progress.totalUnitCount))
            }
            HStack {
                Spacer()
                Button(status.stopping ? "正在停止…" : "取消") {
                    status.stopping = true
                    status.progress.cancel()
                }.disabled(status.stopping).keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 360)
    }
}

private func chooseConflict(_ url: URL, move: Bool, hasMore: Bool) -> (ConflictChoice, Bool) {
    let alert = toolDialog()
    alert.messageText = "已有“" + url.lastPathComponent + "”"
    alert.informativeText = move
        ? "替换会将原项目移到废纸篓。撤销本次移动时会一起还原，请保留废纸篓中的原件。"
        : "替换会将原项目移到废纸篓。"
    alert.addButton(withTitle: "保留两者")
    alert.addButton(withTitle: "跳过").keyEquivalent = "\u{1b}"
    alert.addButton(withTitle: "替换").hasDestructiveAction = true
    alert.showsSuppressionButton = hasMore
    alert.suppressionButton?.title = "对本次剩余的同名项目执行相同操作"
    NSApp.activate(ignoringOtherApps: true)
    let choice: ConflictChoice
    switch alert.runModal() {
    case .alertFirstButtonReturn: choice = .both
    case .alertThirdButtonReturn: choice = .replace
    default: choice = .skip
    }
    return (choice, hasMore && alert.suppressionButton?.state == .on)
}

private enum RetryAction { case retry, skip, stop }

private func retryDialog(_ error: Error, item: String) -> RetryAction {
    let alert = toolDialog()
    alert.messageText = "无法处理“" + item + "”"
    alert.informativeText = error.localizedDescription
    alert.addButton(withTitle: "重试")
    alert.addButton(withTitle: "跳过")
    alert.addButton(withTitle: "停止").keyEquivalent = "\u{1b}"
    NSApp.activate(ignoringOtherApps: true)
    switch alert.runModal() {
    case .alertFirstButtonReturn: return .retry
    case .alertSecondButtonReturn: return .skip
    default: return .stop
    }
}

private struct Outcome {
    var success = 0
    var skipped = 0
    var failed = 0
    func summary(_ action: String, total: Int) -> String {
        let rest = total - success - skipped - failed
        let suffix = rest > 0 ? " · 未处理 \(rest)" : ""
        return "\(action) \(success) · 跳过 \(skipped) · 失败 \(failed)" + suffix
    }
}

enum TransferOrigin {
    case standard, shelf, folders, cut(Int)
}

extension DeskApp {
    func startTransfer(_ items: [MoveRecord], to directory: URL, move: Bool, origin: TransferOrigin = .standard) {
        guard !items.isEmpty else { return }
        let preferences = disabledCommands(host: true)
        let status = TransferStatus(count: items.count)
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 155),
                            styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = move ? "移动项目" : "复制项目"
        panel.contentView = NSHostingView(rootView: TransferView(status: status, title: move ? "正在移动" : "正在复制", symbol: move ? "folder" : "doc.on.doc"))
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.center()
        transferring = true
        let reveal = DispatchWorkItem {
            panel.orderFrontRegardless()
            status.timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
                let fraction = status.progress.userInfo[ProgressUserInfoKey("DesktopTools.copyFraction")] as? Double ?? 0
                if fraction != status.fraction { status.fraction = fraction }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: reveal)
        transferQueue.async {
            var outcome = Outcome()
            var pending = items
            var completed: [MoveRecord] = []
            var batchChoice: ConflictChoice?
            var written = Set<String>()
            var folders: [URL] = []
            var caught: Error?
            let journal = undoFile(host: true)
            let progress = status.progress
            let byFolder: Bool
            if case .folders = origin { byFolder = true } else { byFolder = false }
            do {
                if move { try fm.createDirectory(at: journal.deletingLastPathComponent(), withIntermediateDirectories: true) }
                for (index,item) in items.enumerated() {
                    if progress.isCancelled { throw CancellationError() }
                    let source = item.current
                    let previousCount = outcome.success
                    attempts: while true {
                        do {
                            if progress.isCancelled { throw CancellationError() }
                            try item.validateIdentity()
                            DispatchQueue.main.async { status.filename = source.lastPathComponent }
                            var target = directory
                            if byFolder {
                                target = freeURL(source.deletingLastPathComponent().appendingPathComponent(source.deletingPathExtension().lastPathComponent), directory: true)
                                try fm.createDirectory(at: target, withIntermediateDirectories: false)
                            }
                            var committed = false
                            defer { if byFolder && !committed { _ = rmdir(target.path) } }
                            let result = try transfer(source, to: target, move: move, progress: progress,
                                validate: item.validateIdentity, commit: { output, displaced in
                                    guard move else { return }
                                    let record = try MoveRecord(source: source, current: output, createdFolder: byFolder ? target : nil, displaced: displaced)
                                    try saveMoves(completed + [record], at: journal)
                                    completed.append(record)
                                }, conflict: { path in
                                    if preferences.contains("keepBoth") || written.contains(path.path.lowercased()) { return .both }
                                    if let batchChoice { return batchChoice }
                                    let (choice, remember) = DispatchQueue.main.sync {
                                        chooseConflict(path, move: move, hasMore: index + 1 < items.count)
                                    }
                                    if remember { batchChoice = choice }
                                    return choice
                                })
                            if let output = result {
                                committed = true
                                outcome.success += 1
                                written.insert(output.path.lowercased())
                                if byFolder { folders.append(target) }
                                pending.removeAll { $0.current == source }
                                if case .shelf = origin, move { try storeShelf(pending) }
                                if written.count == 1 && !byFolder && !preferences.contains("noRecent") {
                                    let path = target.standardizedFileURL.path
                                    let recent = availableRecent().filter { $0 != path }
                                    do { try MenuLists.recent.save([path] + recent.prefix(4)) }
                                    catch { NSLog("保存最近目录失败 %@", error.localizedDescription) }
                                }
                            } else {
                                outcome.skipped += 1
                                if case .cut = origin, source.deletingLastPathComponent().path == target.path {
                                    pending.removeAll { $0.current == source }
                                }
                            }
                            break attempts
                        } catch {
                            if error is CancellationError || outcome.success != previousCount { throw error }
                            let action = DispatchQueue.main.sync { retryDialog(error, item:source.lastPathComponent) }
                            switch action {
                            case .retry: continue attempts
                            case .skip: outcome.skipped += 1; break attempts
                            case .stop: outcome.failed += 1; throw CancellationError()
                            }
                        }
                    }
                    progress.setUserInfoObject(nil, forKey: ProgressUserInfoKey("DesktopTools.copyFraction"))
                    DispatchQueue.main.async {
                        status.fraction = 0
                        status.completed = index + 1
                    }
                }
            } catch { caught = error }
            DispatchQueue.main.async { [pending, folders, caught, outcome] in
                reveal.cancel()
                status.timer?.invalidate()
                status.timer = nil
                panel.orderOut(nil)
                self.transferring = false
                if self.window?.isVisible == true { self.model.reload() }
                if case let .cut(change) = origin, NSPasteboard.general.changeCount == change {
                    let board = NSPasteboard.general
                    if pending.isEmpty { board.clearContents() }
                    else if let data = try? JSONEncoder().encode(pending) {
                        board.clearContents()
                        board.setData(data, forType: cutType)
                    }
                }
                let message = outcome.summary(move ? "移动" : "复制",total:items.count)
                if let caught, !(caught is CancellationError) {
                    showOperationError(failure(message + "\n" + caught.localizedDescription))
                } else {
                    if !folders.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(folders) }
                    self.notice(message)
                }
            }
        }
    }
}

extension DeskApp {
    func startArchive(_ files: [URL], in folder: URL, unpack: Bool = false,
                      separate: Bool = false, copy: Bool = false, reveal: Bool = true, airDrop: Bool = false) {
        guard !files.isEmpty else { return }
        guard !archiving else { notice("请等待当前压缩任务完成"); return }
        let clean = UserDefaults.standard.bool(forKey: cleanZIPKey)
        let change = NSPasteboard.general.changeCount
        let tasks = unpack || separate ? files.map { [$0] } : [files]
        let status = TransferStatus(count:tasks.count)
        let panel = NSPanel(contentRect:NSRect(x:0,y:0,width:360,height:155), styleMask:[.titled], backing:.buffered, defer:false)
        panel.title = unpack ? "解压 ZIP" : "创建 ZIP"
        panel.contentView = NSHostingView(rootView:TransferView(status:status, title:unpack ? "正在解压" : "正在压缩",symbol:"archivebox"))
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.center()
        let show = DispatchWorkItem {
            panel.orderFrontRegardless()
            if !unpack {
                status.timer = Timer.scheduledTimer(withTimeInterval:0.3,repeats:true) { _ in
                    guard let file = status.progress.userInfo[ProgressUserInfoKey("DesktopTools.zipFile")] as? URL,
                          let size = try? MoveRecord.info(file).st_size else { status.archiveSize = ""; return }
                    status.archiveSize = "已写入 " + ByteCountFormatter.string(fromByteCount:size,countStyle:.file)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45,execute:show)
        archiving = true
        archiveQueue.async {
            var outputs: [URL] = []
            var outcome = Outcome()
            let progress = status.progress
            batches: for (index, task) in tasks.enumerated() {
                let title = task.count == 1 ? task[0].lastPathComponent : "共 \(task.count) 个项目"
                DispatchQueue.main.async { status.filename = title }
                attempts: while !progress.isCancelled {
                    do {
                        if unpack {
                            outputs += try archive(task,in:folder,unpack:true,progress:progress)
                        } else {
                            let destination = separate ? task[0].deletingLastPathComponent() : folder
                            outputs.append(try combinedZIP(task,in:destination,clean:clean,progress:progress))
                        }
                        outcome.success += 1
                        break attempts
                    } catch {
                        if error is CancellationError { break batches }
                        switch DispatchQueue.main.sync(execute:{ retryDialog(error,item:title) }) {
                        case .retry: continue attempts
                        case .skip: outcome.skipped += 1; break attempts
                        case .stop: outcome.failed += 1; break batches
                        }
                    }
                }
                if progress.isCancelled { break }
                DispatchQueue.main.async { status.completed = index + 1 }
            }
            DispatchQueue.main.async { [outputs,outcome] in
                show.cancel()
                status.timer?.invalidate()
                status.timer = nil
                panel.orderOut(nil)
                self.archiving = false
                let board = NSPasteboard.general
                if airDrop, !progress.isCancelled, outcome.success == 1, let output = outputs.first {
                    do { try self.shareViaAirDrop([output]) }
                    catch { self.notice("ZIP 已保存。" + error.localizedDescription) }
                    return
                }
                if copy, let output = outputs.first, board.changeCount == change || self.confirmClipboard() {
                    board.clearContents()
                    if board.writeObjects([output as NSURL]) {
                        self.notice("已拷贝 " + output.lastPathComponent)
                        return
                    }
                }
                if reveal && !outputs.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(outputs) }
                self.notice(outcome.summary(unpack ? "解压" : "压缩",total:tasks.count))
            }
        }
    }
}
