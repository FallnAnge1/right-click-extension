import AppKit
import SwiftUI
import CryptoKit
import FinderSync

enum UpdatePackage {
    static func newer(_ tag: String, than current: String) throws -> Bool {
        func parts(_ value: String) throws -> [Int] {
            let v = value.hasPrefix("v") ? String(value.dropFirst()) : value
            let fields = v.split(separator:".",omittingEmptySubsequences:false)
            guard (1...4).contains(fields.count), fields.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) && Int($0) != nil }) else {
                throw failure("无法识别版本号。")
            }
            return fields.map { Int($0)! } + Array(repeating:0,count:4-fields.count)
        }
        return try parts(current).lexicographicallyPrecedes(parts(tag))
    }

    static func verified(_ zip: Data, key: Data) throws -> Data {
        let invalid = failure("更新包未签名或内容已变更，请重新下载官方更新包。")
        guard zip.count >= 110, zip.suffix(110).prefix(4) == Data([80,75,5,6]),
              zip.suffix(90).prefix(2) == Data([88,0]),
              let signature = Data(base64Encoded:zip.suffix(88)) else { throw invalid }
        var unsigned = Data(zip.dropLast(90))
        unsigned.append(contentsOf:[0,0])
        let signer = try Curve25519.Signing.PublicKey(rawRepresentation:key)
        guard signer.isValidSignature(signature,for:unsigned) else { throw invalid }
        return unsigned
    }

    static func run(_ command: String, _ arguments: [String]) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath:command)
        task.arguments = arguments
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw failure("无法解压、验证或注册更新，请检查安装包和应用程序目录权限。") }
    }

    static func prepare(_ file: URL, in dir: URL, current: String, key: Data) throws -> String {
        guard let size = try file.resourceValues(forKeys:[.fileSizeKey]).fileSize, size < 256*1024*1024 else { throw failure("更新包过大。") }
        let archive = dir.appendingPathComponent("package.zip")
        try verified(Data(contentsOf:file),key:key).write(to:archive,options:.withoutOverwriting)
        try run("/usr/bin/ditto",["-x","-k",archive.path,dir.path])
        let app = dir.appendingPathComponent("右键拓展.app")
        try run("/usr/bin/codesign",["--verify","--deep","--strict",app.path])
        let ext = app.appendingPathComponent("Contents/PlugIns/DesktopMenu.appex")
        guard let bundle = Bundle(url:app), bundle.bundleIdentifier == "local.fallenangel.DesktopTools",
              let plugin = Bundle(url:ext), plugin.bundleIdentifier == extensionID,
              let version = bundle.infoDictionary?["CFBundleShortVersionString"] as? String,
              plugin.infoDictionary?["CFBundleShortVersionString"] as? String == version else { throw failure("应用或访达扩展不匹配。") }
        guard try newer(version,than:current) else { throw failure("所选版本 \(version) 不高于当前版本 \(current)，无需更新。") }
        if let min = bundle.infoDictionary?["LSMinimumSystemVersion"] as? String {
            let os = ProcessInfo.processInfo.operatingSystemVersion
            if try newer(min,than:"\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)") { throw failure("此版本需要 macOS \(min) 或以上。") }
        }
        return version
    }
}

enum ReleaseFeed {
    static let root = "https://github.com/FallnAnge1/right-click-extension/releases"
    static let latest = URL(string:root + "/latest")!
    static func tag() async throws -> String {
        let session = URLSession(configuration:.ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (_,response) = try await session.data(for:URLRequest(url:latest,timeoutInterval:20))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let url = http.url, url.deletingLastPathComponent().absoluteString.trimmingCharacters(in:CharacterSet(charactersIn:"/")) == root + "/tag" else {
            throw failure("无法读取 GitHub 正式版本，请稍后重试。")
        }
        let tag = url.lastPathComponent
        _ = try UpdatePackage.newer(tag,than:"0")
        return tag
    }
    static func download(_ tag:String, to destination:URL) async throws {
        let session = URLSession(configuration:.ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let number = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        for name in ["RightClickExtension-\(number)-AppleSilicon.zip","右键拓展-\(number)-Apple芯片.zip"] {
            let url = URL(string:root + "/download/")!.appendingPathComponent(tag).appendingPathComponent(name)
            let (temp,response) = try await session.download(for:URLRequest(url:url,timeoutInterval:90))
            guard let http = response as? HTTPURLResponse else { throw failure("下载响应无效。") }
            if http.statusCode == 404 { continue }
            guard http.statusCode == 200, http.url?.scheme == "https" else { throw failure("下载失败（\(http.statusCode)）。") }
            try fm.moveItem(at:temp,to:destination)
            return
        }
        throw failure("发布页暂未提供适用的 Apple 芯片安装包。")
    }
}

@MainActor final class SoftwareUpdates: ObservableObject {
    static let shared = SoftwareUpdates()
    @Published var message = "从 GitHub 获取正式版本，安装前会验证签名。"
    @Published var busy = false
    @Published var available: String?
    let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    func check(automatic:Bool = false) async {
        guard !busy else { return }
        let defaults = UserDefaults.standard
        if automatic {
            guard defaults.bool(forKey:"autoUpdateCheck") else { return }
            if let last = defaults.object(forKey:"lastUpdateCheck") as? Date,
               Date().timeIntervalSince(last) < 86400, let cached = defaults.string(forKey:"latestCheckedTag") {
                try? present(cached,automatic:true)
                return
            }
        }
        busy = true
        defer { busy = false }
        message = "正在检查更新…"
        do {
            let tag = try await ReleaseFeed.tag()
            try present(tag,automatic:automatic)
            defaults.set(tag,forKey:"latestCheckedTag")
            defaults.set(Date(),forKey:"lastUpdateCheck")
        } catch { message = "检查失败：" + error.localizedDescription }
    }
    func present(_ tag:String,automatic:Bool) throws {
        let newer = try UpdatePackage.newer(tag,than:current)
        let skipped = automatic && UserDefaults.standard.string(forKey:"skipUpdate") == tag
        available = newer && !skipped ? tag : nil
        message = newer ? (skipped ? "已跳过 \(tag)，可手动重新检查。" : "可更新至 \(tag)，安装后将重新启动应用。") : "当前版本 \(current) 无需更新。GitHub 最新发布为 \(tag)。"
    }
}

struct UpdatePanel: View {
    @ObservedObject private var updates = SoftwareUpdates.shared
    @AppStorage("autoUpdateCheck") private var automatic = false
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Label("软件更新",systemImage:"arrow.triangle.2.circlepath").font(.headline)
                Spacer()
                if updates.busy { ProgressView().controlSize(.small) }
                Button("检查更新") { Task { await updates.check() } }.disabled(updates.busy)
            }
            Text(updates.message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if let tag = updates.available {
                HStack {
                    Button("下载并安装 \(tag)") { install(tag:tag) }.buttonStyle(.borderedProminent)
                    Button("跳过此版本") {
                        UserDefaults.standard.set(tag,forKey:"skipUpdate")
                        try? updates.present(tag,automatic:true)
                    }
                }.disabled(updates.busy)
            }
            Toggle("打开设置时自动检查（每天一次）",isOn:$automatic)
                .onChange(of:automatic) { enabled in if enabled { Task { await updates.check(automatic:true) } } }
        }
    }
    @MainActor private func install(tag:String) {
        guard !updates.busy else { return }
        updates.busy = true
        Task { @MainActor in
            defer { updates.busy = false }
            do {
                let app = Bundle.main.bundleURL
                guard app.path == "/Applications/右键拓展.app",
                      let pub = Bundle.main.url(forResource:"UpdateKey",withExtension:"txt"),
                      let key = Data(base64Encoded:try Data(contentsOf:pub)) else { throw failure("请先将右键拓展安装到「应用程序」目录。") }
                let dir = try fm.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:app,create:true)
                var preserve = false
                defer { if !preserve { try? fm.removeItem(at:dir) } }
                let version = updates.current
                let file = dir.appendingPathComponent("download.zip")
                updates.message = "正在下载 " + tag + "…"
                try await ReleaseFeed.download(tag,to:file)
                updates.message = "正在验证更新包…"
                let next = try await Task.detached { try UpdatePackage.prepare(file,in:dir,current:version,key:key) }.value
                if next != (tag.hasPrefix("v") ? String(tag.dropFirst()) : tag) {
                    throw failure("下载包与发布版本不一致，已停止更新。")
                }
                let alert = NSAlert()
                alert.messageText = "更新至 \(next)？"
                alert.informativeText = "签名已验证。将保留个人设置并重新启动右键拓展。"
                alert.addButton(withTitle:"更新并重新启动")
                alert.addButton(withTitle:"取消")
                guard alert.runModal() == .alertFirstButtonReturn else { updates.message = "已取消更新。"; return }
                guard let host = NSApp.delegate as? DeskApp, !host.transferring, !host.archiving, !host.model.reloading,
                      NSApp.modalWindow == nil else { throw failure("请在当前任务完成后重试。") }
                let replacement = dir.appendingPathComponent("右键拓展.app")
                let plugin = app.appendingPathComponent("Contents/PlugIns/DesktopMenu.appex").path
                let enabled = FIFinderSyncController.isExtensionEnabled
                func swap() throws {
                    guard renamex_np(app.path,replacement.path,UInt32(RENAME_SWAP)) == 0 else {
                        throw failure("无法替换应用，请检查目录写入权限。")
                    }
                }
                func registerPlugin() throws {
                    try UpdatePackage.run("/usr/bin/pluginkit",["-a",plugin])
                    try UpdatePackage.run("/usr/bin/pluginkit",["-e",enabled ? "use" : "ignore","-i",extensionID])
                }
                try swap()
                do {
                    try registerPlugin()
                    let reopen = Process()
                    reopen.executableURL = URL(fileURLWithPath:"/bin/sh")
                    reopen.arguments = ["-c","while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$2\"","restart",String(getpid()),app.path]
                    try reopen.run()
                } catch {
                    preserve = true
                    try swap()
                    preserve = false
                    try? registerPlugin()
                    throw error
                }
                try? fm.trashItem(at:replacement,resultingItemURL:nil)
                try? fm.removeItem(at:dir)
                NSApp.terminate(nil)
            } catch { updates.message = error.localizedDescription }
        }
    }
}
