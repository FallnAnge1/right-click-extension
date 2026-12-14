import SwiftUI

enum RenameMode: String, CaseIterable {
    case prefix = "加前缀", replace = "替换文字", number = "连续编号"
}

struct RenameItem: Identifiable {
    let source: URL
    let destination: URL
    var id: URL { source }
    var changed: Bool { source.lastPathComponent != destination.lastPathComponent }
}

func renamePlan(_ files: [URL], mode: RenameMode, text: String, replacement: String) throws -> [RenameItem] {
    guard files.count > 1 else { throw failure("请选中至少两个文件或文件夹。") }
    guard mode == .number || !text.isEmpty else {
        throw failure(mode == .prefix ? "请输入前缀。" : "请输入要查找的文字。")
    }
    return try files.enumerated().map { index, file in
        let original = file.lastPathComponent
        let ext = file.hasDirectoryPath ? "" : file.pathExtension
        let stem = ext.isEmpty ? original : file.deletingPathExtension().lastPathComponent
        let updated: String
        switch mode {
        case .prefix: updated = text + stem
        case .replace: updated = stem.replacingOccurrences(of: text, with: replacement)
        case .number:
            let sequence = String(format: "%0*d", max(2, String(files.count).count), index + 1)
            updated = text + sequence
        }
        guard !updated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              updated != ".", updated != "..", !updated.contains("/"), !updated.contains(":"),
              updated.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw failure("文件名无效：" + original)
        }
        let name = ext.isEmpty ? updated : updated + "." + ext
        return RenameItem(source: file, destination: file.deletingLastPathComponent().appendingPathComponent(name))
    }
}

func renameConflicts(_ plan: [RenameItem]) -> [URL: String] {
    func key(_ item: RenameItem) -> String {
        let folder = item.destination.deletingLastPathComponent().resolvingSymlinksInPath()
        return folder.appendingPathComponent(item.destination.lastPathComponent.lowercased()).path.precomposedStringWithCanonicalMapping
    }
    let groups = Dictionary(grouping: plan, by: key)
    var issues: [URL: String] = [:]
    for item in plan {
        let destination = item.destination
        if (groups[key(item)]?.count ?? 0) > 1 {
            issues[item.source] = "新名称重复"
        } else if item.changed {
            var existing = stat()
            if (try? MoveRecord.info(item.source)) == nil {
                issues[item.source] = "找不到原项目"
            } else if lstat(destination.path, &existing) == 0 || errno != ENOENT {
                issues[item.source] = "名称已存在或无法使用"
            }
        }
    }
    return issues
}

func validateRename(_ plan: [RenameItem]) throws {
    let issues = renameConflicts(plan)
    if let item = plan.first(where: { issues[$0.source] != nil }), let reason = issues[item.source] {
        throw failure(reason + "：" + item.destination.lastPathComponent)
    }
}

private func highlightedName(_ name: String, comparedTo other: String) -> AttributedString {
    let letters = Array(name)
    let diff = letters.difference(from: Array(other))
    let changed = Set(diff.insertions.compactMap { change -> Int? in
        if case let .insert(offset, _, _) = change { return offset }
        return nil
    })
    var result = AttributedString()
    for (index, character) in letters.enumerated() {
        var part = AttributedString(String(character))
        if changed.contains(index) {
            part.foregroundColor = .accentColor
            part.inlinePresentationIntent = .stronglyEmphasized
        }
        result += part
    }
    return result
}

func applyRename(_ plan: [RenameItem], journal: URL) throws {
    try validateRename(plan)
    try fm.createDirectory(at: journal.deletingLastPathComponent(), withIntermediateDirectories: true)
    var completed: [RenameItem] = []
    var records: [MoveRecord] = []
    do {
        for item in plan where item.changed {
            try fm.moveItem(at: item.source, to: item.destination)
            completed.append(item)
            records.append(try MoveRecord(source: item.source, current: item.destination))
        }
        if !records.isEmpty { try saveMoves(records, at: journal) }
    } catch {
        var failures: [String] = []
        for item in completed.reversed() {
            do { try fm.moveItem(at: item.destination, to: item.source) }
            catch { failures.append(item.destination.path) }
        }
        if !failures.isEmpty { throw failure("有项目未能恢复原名：\n" + failures.joined(separator: "\n")) }
        throw error
    }
}

private struct RenamePreviewRow: Identifiable {
    let id: Int
    let file: URL
}

struct RenameSettings: View {
    let files: [URL]
    let close: () -> Void
    let confirm: ([RenameItem]) -> Void
    @State private var mode = RenameMode.prefix
    @State private var text = ""
    @State private var replacement = ""

    var body: some View {
        let plan = Result { try renamePlan(files, mode: mode, text: text, replacement: replacement) }
        let changes = (try? plan.get()) ?? []
        let conflicts = renameConflicts(changes)
        let destinations = Dictionary(changes.map { ($0.source, $0.destination.lastPathComponent) },
                                      uniquingKeysWith: { first, _ in first })
        let canConfirm = conflicts.isEmpty && changes.contains(where: \.changed)
        VStack(alignment: .leading, spacing: 12) {
            Picker("改名方式", selection: $mode) {
                ForEach(RenameMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            TextField(mode == .replace ? "查找文字" : mode == .number ? "编号前缀（可选）" : "输入前缀", text: $text)
            if mode == .replace { TextField("替换为（留空则删除）", text: $replacement) }
            Table(files.enumerated().map { RenamePreviewRow(id: $0.offset, file: $0.element) }) {
                TableColumn("原名称") { row in
                    let name = row.file.lastPathComponent
                    Text(highlightedName(name, comparedTo: destinations[row.file] ?? name))
                        .lineLimit(1).truncationMode(.middle)
                }
                TableColumn("新名称") { row in
                    let original = row.file.lastPathComponent
                    let updated = destinations[row.file] ?? original
                    HStack(spacing: 5) {
                        if let reason = conflicts[row.file] {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Color.orange).help(reason)
                                .accessibilityLabel(reason)
                        }
                        Text(highlightedName(updated, comparedTo: original))
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(updated == original ? .secondary : .primary)
                    }.help(conflicts[row.file] ?? updated)
                }
            }.clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.1)))
            if case let .failure(error) = plan {
                Text(error.localizedDescription).foregroundStyle(.secondary).font(.caption)
            } else if !conflicts.isEmpty {
                Text("有 \(conflicts.count) 项名称冲突，请调整后再确认。").foregroundStyle(.secondary).font(.caption)
            }
            Divider()
            HStack {
                Text("共选中 \(files.count) 项，保留原文件扩展名").foregroundStyle(.secondary).font(.caption)
                Spacer()
                Button("取消", action: close).keyboardShortcut(.cancelAction)
                Button("确认改名") { confirm(changes) }.buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction).disabled(!canConfirm)
            }
        }.padding(20).frame(width: 600, height: 440)
    }
}
