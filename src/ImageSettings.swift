import SwiftUI

struct DragOrder: ViewModifier {
    let id: String
    let scope: UUID
    let move: (String, String) -> Bool
    @State private var targeted = false

    func body(content: Content) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary).frame(width: 23, height: 28)
                .contentShape(Rectangle())
                .accessibilityLabel("拖动排序")
                .draggable(scope.uuidString + id)
            content
        }
        .background(targeted ? Color.accentColor.opacity(0.13) : .clear,
                    in: RoundedRectangle(cornerRadius: 5))
        .dropDestination(for: String.self) { values, _ in
            guard let value = values.first, value.hasPrefix(scope.uuidString) else { return false }
            return move(String(value.dropFirst(scope.uuidString.count)), id)
        } isTargeted: { targeted = $0 }
    }
}

func placeBeforeTarget<T>(_ source: T, target: T, in values: inout [T]) -> Bool where T: Equatable {
    guard let from = values.firstIndex(of: source), let to = values.firstIndex(of: target), from != to else { return false }
    values.remove(at: from)
    values.insert(source, at: to)
    return true
}

struct ImageBatchSettings: View {
    enum Mode { case resize, pdf, stitch }
    let mode: Mode
    let cancel: () -> Void
    let confirm: ([URL], Int, Double, Bool) -> Void
    @State var files: [URL]
    @State private var scope = UUID()
    @State private var edge = "1600"
    @State private var horizontal = false
    @State private var quality = 0.8

    var body: some View {
        let maxEdge = Int(edge)
        VStack(alignment: .leading, spacing: 14) {
            if mode == .resize {
                VStack(alignment: .leading, spacing: 12) {
                    LabeledContent("最长边") {
                        HStack { TextField("最长边", text: $edge).frame(width: 75); Text("像素").foregroundStyle(.secondary) }
                    }
                    LabeledContent("JPG 画质") {
                        Slider(value: $quality, in: 0.1...1, step: 0.05).frame(width: 175).accessibilityLabel("JPG 画质")
                        Text(quality, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(width: 42)
                    }
                }.padding(14).background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
                Text("选择 64 至 12,000 像素。较小的图片保持原尺寸。").foregroundStyle(.secondary)
                Spacer()
            } else {
                if mode == .stitch {
                    Picker("拼接方向", selection: $horizontal) {
                        Text("纵向").tag(false)
                        Text("横向").tag(true)
                    }.pickerStyle(.segmented)
                }
                Text("拖动左侧手柄调整顺序。").foregroundStyle(.secondary)
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(files, id: \.self) { file in
                            HStack {
                                Text("\((files.firstIndex(of: file) ?? 0) + 1)").monospacedDigit().foregroundStyle(.secondary).frame(width: 26)
                                Image(systemName: "photo").foregroundStyle(.secondary)
                                Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Spacer()
                            }.modifier(DragOrder(id: file.absoluteString, scope: scope) { source, target in
                                guard let source = URL(string: source), let target = URL(string: target) else { return false }
                                return placeBeforeTarget(source, target: target, in: &files)
                            })
                        }
                    }
                }
            }
            Divider()
            HStack {
                Text("已选 \(files.count) 张图片").foregroundStyle(.secondary)
                Spacer()
                Button("取消", action: cancel).keyboardShortcut(.cancelAction)
                Button(mode == .resize ? "生成 JPG" : mode == .stitch ? "拼接为 PNG" : "生成 PDF") {
                    confirm(files, maxEdge ?? 1600, quality, horizontal)
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(mode == .resize && !(64...12000).contains(maxEdge ?? 0))
            }
        }.padding(20).frame(width: 460, height: mode == .resize ? 233 : 390)
    }
}
