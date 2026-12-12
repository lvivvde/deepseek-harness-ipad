import SwiftUI

/// Read notices only when requested. Large Debian copyright files stay off the launch path.
struct OpenSourceView: View {
    struct Entry: Decodable, Identifiable {
        let group, title, file: String
        var id: String { file }
    }

    private static var directory: URL? { Bundle.main.resourceURL?.appendingPathComponent("Notices") }
    static var included: Bool {
        guard let index = directory?.appendingPathComponent("index.json") else { return false }
        return FileManager.default.fileExists(atPath: index.path)
    }

    @State private var entries: [Entry] = []
    @State private var filter = ""
    @State private var error = false
    private var filtered: [Entry] {
        entries.filter { filter.isEmpty || $0.title.localizedCaseInsensitiveContains(filter) || $0.group.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        List {
            Section {
                Text("本项目是独立的 iPad 移植版。点击组件名称可离线查看许可和版权声明。")
                Link("本版本源码与重建说明", destination: URL(string: "https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.1")!)
            }
            if error {
                Text("无法读取许可证清单。").foregroundStyle(.secondary)
            } else if entries.isEmpty {
                ProgressView("正在读取…")
            } else if filtered.isEmpty {
                Text("没有匹配的组件").foregroundStyle(.secondary)
            } else {
                let grouped = Dictionary(grouping: filtered, by: \.group)
                ForEach(grouped.keys.sorted(), id: \.self) { group in
                    Section(group) {
                        ForEach(grouped[group] ?? []) { entry in
                            NavigationLink(entry.title) { NoticeDetail(entry: entry) }
                        }
                    }
                }
            }
        }
        .searchable(text: $filter, prompt: "查找组件或许可证")
        .navigationTitle("开源许可")
        .task {
            guard let index = Self.directory?.appendingPathComponent("index.json") else { error = true; return }
            do {
                entries = try await Task.detached {
                    try JSONDecoder().decode([Entry].self, from: Data(contentsOf: index))
                }.value
            } catch { self.error = true }
        }
    }

    private struct NoticeDetail: View {
        let entry: Entry
        @State private var content: String?
        var body: some View {
            Group {
                if let content {
                    #if os(iOS)
                    NoticeText(content: content)
                    #else
                    ScrollView { Text(content).font(.body).textSelection(.enabled).padding() }
                    #endif
                } else { ProgressView() }
            }
            .navigationTitle(entry.title)
            .task {
                let file = entry.file
                guard file.range(of: #"^[0-9]{3,5}\.txt$"#, options: .regularExpression) != nil,
                      let url = OpenSourceView.directory?.appendingPathComponent(file) else { content = "无法读取文件"; return }
                content = await Task.detached { (try? String(contentsOf: url, encoding: .utf8)) ?? "无法读取文件" }.value
            }
        }
    }
}

#if os(iOS)
import UIKit

private struct NoticeText: UIViewRepresentable {
    let content: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.adjustsFontForContentSizeCategory = true
        view.font = .preferredFont(forTextStyle: .body)
        view.textContainerInset = UIEdgeInsets(top: 18, left: 15, bottom: 20, right: 15)
        view.text = content
        view.accessibilityIdentifier = "notices.text"
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {}
}
#endif
