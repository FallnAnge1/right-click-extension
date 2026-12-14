import AppKit
import FinderSync
import UniformTypeIdentifiers

struct Preferences: Codable {
    let schema: Int
    let disabled: Set<String>
    let order: [String]
    let families: [String]
    let favorites: [String]
    let options: [String: Bool]

    static let defaults = [renameNewKey:true, openNewDocumentsKey:true, revealZIPOutputKey:true,
                           revealZIPContentsKey:true, cleanZIPKey:false, "previewPrimaryOnly":false, "showsMenuPreview":true]

    static func capture(favorites: [String]) -> Self {
        var options = defaults
        for key in defaults.keys {
            if let value = UserDefaults.standard.object(forKey:key) as? Bool { options[key] = value }
        }
        return Self(schema: 1, disabled: disabledCommands(host:true), order: MenuLists.order.read(host:true),
                    families: MenuLists.familyOrder.read(host:true), favorites:favorites, options:options)
    }

    func validate() throws {
        guard schema == 1, Set(options.keys).isSubset(of: Self.defaults.keys),
              Set(favorites).count == favorites.count,
              favorites.allSatisfy({ $0.hasPrefix("/") && !$0.contains("\0") }),
              Set(order).count == order.count, Set(families).count == families.count else {
            throw failure("配置格式无效或版本不兼容。")
        }
    }

    func apply() throws {
        try validate()
        let entries = try [
            (switchesFile(host:true), JSONEncoder().encode(disabled)),
            (MenuLists.order.file(host:true), JSONEncoder().encode(order)),
            (MenuLists.familyOrder.file(host:true), JSONEncoder().encode(families)),
            (placesFile(host:true), JSONEncoder().encode(favorites))
        ]
        try fm.createDirectory(at: entries[0].0.deletingLastPathComponent(), withIntermediateDirectories:true)
        let originals = try entries.map { fm.fileExists(atPath:$0.0.path) ? try Data(contentsOf:$0.0) : nil }
        var written = 0
        do {
            for (url, data) in entries {
                try data.write(to:url, options:.atomic)
                written += 1
            }
        } catch {
            for index in (0..<written).reversed() {
                let url = entries[index].0
                if let old = originals[index] { try old.write(to:url, options:.atomic) }
                else { try fm.removeItem(at:url) }
            }
            throw error
        }
        UserDefaults.standard.set(favorites, forKey:"places")
        for (key, value) in Self.defaults { UserDefaults.standard.set(options[key] ?? value, forKey:key) }
    }
}

func maintainRequests(in directory: URL, now: Date = Date()) {
    let keys: Set<URLResourceKey> = [.isRegularFileKey,.isSymbolicLinkKey,.contentModificationDateKey]
    guard let files = try? fm.contentsOfDirectory(at:directory, includingPropertiesForKeys:Array(keys)) else { return }
    for file in files where UUID(uuidString:file.lastPathComponent) != nil {
        guard let info = try? file.resourceValues(forKeys:keys), info.isRegularFile == true, info.isSymbolicLink != true,
              let date = info.contentModificationDate, now.timeIntervalSince(date) > 86400 else { continue }
        try? fm.removeItem(at:file)
    }
}

extension DeskApp {
    var inbox: URL {
        fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Containers/" + extensionID + "/Data/Library/Caches/MenuRequests")
    }

    func exportPreferences() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "右键拓展设置.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
            try encoder.encode(Preferences.capture(favorites:favorites)).write(to:url,options:.atomic)
            notice("已导出设置")
        } catch { showOperationError(error) }
    }

    func importPreferences() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let config = try JSONDecoder().decode(Preferences.self,from:Data(contentsOf:url))
            try config.validate()
            let alert = toolDialog()
            alert.messageText = "导入设置？"
            alert.informativeText = "将替换菜单偏好、排列顺序和常用目录（\(config.favorites.count) 个）。"
            alert.addButton(withTitle:"导入")
            alert.addButton(withTitle:"取消").keyEquivalent = "\u{1b}"
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            try config.apply()
            refresh()
            notice("已导入设置")
        } catch { showOperationError(error) }
    }

    func reloadExtension() {
        guard !model.reloading else { return }
        guard model.enabled else { enable(); return }
        model.reloading = true
        utilityQueue.async {
            func plugin(_ args: [String]) throws {
                let process = Process()
                process.executableURL = URL(fileURLWithPath:"/usr/bin/pluginkit")
                process.arguments = args
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else { throw failure("请在系统设置中检查访达扩展。") }
            }
            do {
                let path = Bundle.main.bundleURL.appendingPathComponent("Contents/PlugIns/DesktopMenu.appex")
                try plugin(["-e","ignore","-i",extensionID])
                let binary = path.appendingPathComponent("Contents/MacOS/DesktopMenu")
                let stop = Process()
                stop.executableURL = URL(fileURLWithPath:"/usr/bin/pkill")
                stop.arguments = ["-TERM", "-f", "^" + NSRegularExpression.escapedPattern(for:binary.path) + "( |$)"]
                try stop.run()
                stop.waitUntilExit()
                try plugin(["-a",path.path])
                try plugin(["-e","use","-i",extensionID])
            } catch {
                try? plugin(["-e","use","-i",extensionID])
                DispatchQueue.main.async {
                    self.refresh()
                    self.model.reloading = false
                    showOperationError(error)
                }
                return
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
                self.refresh()
                self.model.reloading = false
                if self.model.enabled { self.notice("访达扩展已启用") }
                else { self.enable() }
            }
        }
    }
}
