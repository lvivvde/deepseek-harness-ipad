#if os(iOS)
import HarnessCore
import SwiftUI
import UniformTypeIdentifiers

/// Bound to the selected workspace. Read a draft only when its detail opens.
struct FileDraftPanel: View {
    let files: ProjectDocuments
    let project: String
    @Environment(\.dismiss) private var dismiss
    @State private var drafts: [ProjectDocuments.FileDraft]?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let drafts {
                        if drafts.isEmpty {
                            Text("暂无可查看的冲突草稿或恢复草稿。").foregroundStyle(.secondary)
                        }
                        ForEach(drafts) { draft in
                            NavigationLink {
                                DraftPreview(files: files, draft: draft).id(draft.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: draft.path)
                                    Text("\(draft.title) · \(draft.id.prefix(8))")
                                        .foregroundStyle(.secondary).font(.caption)
                                }
                            }
                            .accessibilityIdentifier("drafts.item")
                        }
                    } else { ProgressView("正在读取草稿…") }
                } header: {
                    Text(verbatim: project)
                } footer: {
                    Text("按保存时间从新到旧排列。查看或导出副本不会改动工作区。等待写入或已写入的草稿不在这里显示。")
                }
            }
            .navigationTitle("工作区草稿")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("drafts.close")
                }
            }
            .task {
                let items = await Task.detached(priority: .userInitiated) { [files] in files.fileDrafts() }.value
                if !Task.isCancelled { drafts = items }
            }
        }
    }
}

private extension ProjectDocuments.FileDraft {
    var title: String { status == .conflict ? "版本冲突" : "中断后恢复" }
}

private struct DraftPreview: View {
    let files: ProjectDocuments
    let draft: ProjectDocuments.FileDraft
    @State private var copy: ProjectDocuments.DraftCopy?
    @State private var problem: String?
    @State private var exporting = false
    @State private var exportFailed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(verbatim: draft.path).font(.headline)
                if let copy {
                    Text("\(copy.bytes.count) 字节 · 只读").foregroundStyle(.secondary)
                    Button { exporting = true } label: {
                        Label("导出副本到「文件」", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("drafts.export")
                    .fileExporter(isPresented: $exporting, document: FileCopy.bytes(copy.bytes),
                                  contentType: .data, defaultFilename: draft.exportName) { result in
                        if case .failure = result { exportFailed = true }
                    }
                    Divider()
                    switch copy.preview {
                    case .text(let text):
                        Text(verbatim: text.isEmpty ? "草稿内容为空" : text)
                            .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                            .accessibilityIdentifier("drafts.preview")
                    case .binary:
                        Text("二进制或非 UTF-8 内容，可导出原始文件。").accessibilityIdentifier("drafts.binary")
                    case .tooLarge:
                        Text("超过 64 KiB，无法预览。可导出完整副本。")
                    }
                } else if let problem {
                    Text(problem).foregroundStyle(.secondary).accessibilityIdentifier("drafts.error")
                } else { ProgressView("正在校验草稿…") }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .navigationTitle(draft.title)
        .navigationBarTitleDisplayMode(.inline)
        .alert("无法导出草稿", isPresented: $exportFailed) { Button("好", role: .cancel) {} }
        .task {
            do {
                let verified = try await Task.detached(priority: .userInitiated) { [files, draft] in
                    try files.readDraft(draft)
                }.value
                if !Task.isCancelled { copy = verified }
            } catch {
                guard !Task.isCancelled else { return }
                problem = (error as? AppError)?.code == "FS_TOO_LARGE"
                    ? "草稿超过 16 MiB，无法查看或导出。"
                    : "草稿内容缺失、无法读取或校验失败，无法查看或导出。"
            }
        }
    }
}
#endif
