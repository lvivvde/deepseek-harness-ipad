#if os(iOS)
import HarnessCore
import SwiftUI
import UniformTypeIdentifiers
import UIKit

private let archiveType = UTType(exportedAs: "org.lvivvde.harness.project-backup", conformingTo: .data)

struct ProjectBackupPanel: View {
    private enum ListingStatus: Equatable {
        case pending, loaded(unreadableCount: Int), failed
    }

    @ObservedObject var model: AppModel
    let host: AppHost
    let project: ProjectRow?
    let restored: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var copies: [ProjectBackup] = []
    @State private var listingStatus = ListingStatus.pending
    @State private var choosing = false
    @State private var exporting: ProjectBackup?
    @State private var deleting: ProjectBackup?
    @State private var source: URL?
    @State private var newName = ""
    @State private var notice: String?
    @State private var problem: String?
    @State private var activity: String?
    @State private var operation: Task<Void, Never>?

    private var name: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Group {
                if let activity {
                    VStack(spacing: 20) {
                        ProgressView(activity)
                        if let operation {
                            Button("取消操作") { operation.cancel() }
                                .accessibilityIdentifier("backup.cancel")
                        }
                    }
                } else if let source {
                    restoreForm(source)
                } else {
                    library
                }
            }
            .navigationTitle(source == nil ? "工作区备份" : "恢复为新工作区")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(source == nil ? "完成" : "取消") {
                        if source == nil { dismiss() } else { source = nil }
                    }
                    .accessibilityIdentifier("backup.close")
                    .disabled(activity != nil)
                }
            }
            .interactiveDismissDisabled(activity != nil)
            .alert("工作区备份", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(problem ?? "") }
        }
        .onAppear { reload() }
    }

    private var library: some View {
        List {
            if let project {
                Section {
                    Label(project.name, systemImage: "folder")
                    if let notice { Text(notice).foregroundStyle(.secondary).font(.footnote) }
                    Button { create(project.id) } label: { Label("备份当前工作区", systemImage: "externaldrive.badge.plus") }
                        .accessibilityIdentifier("backup.create")
                        .disabled(listingStatus == .failed)
                } footer: {
                    Text("包含项目文件、隐藏文件、Git 历史和工作区文件草稿。聊天记录和输入框草稿单独保留。应用内的副本会随 App 删除，换机前请导出。")
                }
            }
            Section {
                Button { choosing = true } label: {
                    Label("从「文件」恢复备份", systemImage: "square.and.arrow.down")
                }
                .accessibilityIdentifier("backup.import")
            }
            Section("本机备份") {
                switch listingStatus {
                case .pending: EmptyView()
                case .failed:
                    listingWarning("无法读取本机备份目录。仍可从「文件」恢复备份。")
                case .loaded(let count) where count > 0:
                    listingWarning("有 \(count) 个文件或目录无法读取，已保留原件。")
                case .loaded:
                    if copies.isEmpty { Text("还没有备份").foregroundStyle(.secondary) }
                }
                // Multiple archives can share the same local directory ID.
                ForEach(copies, id: \.url) { copy in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(copy.name).font(.headline)
                        Text(copy.created.formatted(date: .numeric, time: .standard) + " · " +
                             ByteCountFormatter.string(fromByteCount: copy.size, countStyle: .file))
                            .font(.subheadline).foregroundStyle(.secondary)
                        HStack(spacing: 16) {
                            Button { prepare(copy.url) } label: { action("恢复") }
                                .accessibilityIdentifier("backup.restore")
                            Button { exporting = copy } label: { action("导出") }
                                .accessibilityIdentifier("backup.export")
                            Spacer()
                            Button(role: .destructive) { deleting = copy } label: { action("删除") }
                                .accessibilityIdentifier("backup.delete")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityHint(copy.name + "，" + copy.created.formatted(date: .numeric, time: .standard))
                    }
                    .padding(.top, 4)
                }
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [archiveType]) { result in
            do { prepare(try result.get()) } catch { problem = "无法读取所选备份。" }
        }
        .sheet(item: $exporting) { copy in
            ExportBackup(copy: copy)
        }
        .alert("删除这份本机备份？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { copy in
            Button("取消", role: .cancel) {}
            Button("删除备份", role: .destructive) {
                run("正在删除备份…", { [host] in try host.registry.deleteBackup(copy) }) { _ in
                    copies.removeAll { $0.url == copy.url }
                    notice = nil
                }
            }
        } message: { copy in Text("只删除「\(copy.name)」的这份副本。项目和已导出的文件不受影响。") }
    }

    @ViewBuilder private func listingWarning(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .accessibilityIdentifier("backup.listWarning")
        Button("重新读取本机备份", action: reload)
            .accessibilityIdentifier("backup.retry")
    }

    private func action(_ title: String) -> some View {
        Text(title).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }

    private func restoreForm(_ url: URL) -> some View {
        Form {
            Section("备份文件") { Text(url.lastPathComponent) }
            Section {
                TextField("新工作区名称", text: $newName)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("backup.name")
            } footer: {
                Text("仅恢复你信任的备份。核对内容后创建独立的工作区，不会替换已有项目或执行项目中的命令。")
                if model.unreadableProjectCount > 0 {
                    Text("工作区登记信息不完整或有重名。为避免旧会话指向恢复的项目，名称会附加短标识，过长时会缩短。")
                }
            }
            Section {
                Button("恢复为新工作区") { restore(url, as: name) }
                    .accessibilityIdentifier("backup.confirm")
                    .disabled(name.isEmpty)
            }
        }
    }

    private func prepare(_ url: URL) {
        notice = nil
        var stem = url.deletingPathExtension().lastPathComponent
        while stem.utf8.count > 44 { stem.removeLast() }
        if stem.isEmpty || stem.hasPrefix(".") { stem = "项目" }
        let prefix = stem + "-恢复"
        var counter = 1
        newName = prefix
        while model.projects.contains(where: { $0.name == newName }) {
            counter += 1
            newName = prefix + String(counter)
        }
        source = url
    }

    private func reload() {
        guard activity == nil else { return }
        run("读取备份…", { [host] in try? host.registry.backupListing() }) { listing in
            copies = listing?.copies ?? []
            listingStatus = listing.map { .loaded(unreadableCount: $0.unreadableCount) } ?? .failed
        }
    }

    private func create(_ id: String) {
        run("正在备份工作区…", { [host] in try host.backupProject(id) }) { copy in
            copies.insert(copy, at: 0)
            notice = "已在本机保存 " + ByteCountFormatter.string(fromByteCount: copy.size, countStyle: .file)
        }
    }

    private func restore(_ url: URL, as name: String) {
        run("核对并恢复文件…", { [host] in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var value: Result<AppProject, Error>?
            var error: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { location in
                value = Result { try host.registry.restoreBackup(from: location, as: name) }
            }
            guard let value else { throw AppError("BACKUP_IO") }
            return try value.get()
        }) { project in
            activity = "打开新工作区…"
            model.openWorkspace(project.id) { result in
                activity = nil
                switch result {
                case .success(let id): restored(id)
                case .failure:
                    source = nil
                    problem = "「\(project.name)」已恢复，但无法打开。请重新启动后查看，无需再次导入。"
                }
            }
        }
    }

    private func run<T: Sendable>(_ text: String, _ work: @Sendable @escaping () throws -> T,
                                  then: @escaping @MainActor (T) -> Void) {
        guard activity == nil else { return }
        activity = text
        operation = Task { @MainActor in
            let task = Task.detached(priority: .userInitiated, operation: work)
            let result = await withTaskCancellationHandler(operation: { await task.result }, onCancel: { task.cancel() })
            operation = nil
            activity = nil
            switch result {
            case .success(let value): then(value)
            case .failure(let error) where error is CancellationError: break
            case .failure(let warning as BackupSyncWarning):
                switch warning {
                case .saved:
                    problem = "已生成备份，但无法确认保存结果。请保留原工作区，重启后检查备份。"
                    reload()
                case .removed:
                    problem = "这份备份已从列表移除，但无法确认删除结果。请在重启后检查。"
                    reload()
                case .restored(let project):
                    source = nil
                    problem = "已创建「\(project.name)」，但未确认写入磁盘。请保留原备份，重启后先检查这个工作区。"
                    model.openWorkspace(project.id) { _ in }
                }
            case .failure(let error):
                switch (error as? AppError)?.code {
                case "WORKSPACE_LEASE_BUSY": problem = "工作区正在写入，等命令结束后再备份。"
                case "WRITER_UNKNOWN": problem = "尚未确认写入是否结束。请先查看运行状态，写入锁已保留。"
                case "BACKUP_INVALID": problem = "备份不完整、格式不支持或校验失败。请检查原文件。"
                case "BACKUP_UNSUPPORTED": problem = "工作区包含不支持的特殊文件或链接，无法完整复制。"
                case "BACKUP_DRAFT_INCOMPLETE": problem = "有文件草稿缺失或损坏，无法完整备份。"
                case "BACKUP_CHANGED": problem = "读取时项目发生变化，请停止修改后重试。"
                case "BACKUP_DELETE_FAILED": problem = "无法删除所选备份。"
                case "BACKUP_TOO_LARGE": problem = "项目条目、目录深度或草稿大小超过备份上限。"
                case "PROJECT_NAME_TAKEN": problem = "已有同名工作区，请换一个名称。"
                case "PROJECT_NAME_REFUSED": problem = "名称最多 64 个 UTF-8 字节，不能以点开头或包含斜杠、控制字符。"
                default: problem = "读写失败。请检查文件是否可用，设备空间是否充足。"
                }
            }
        }
    }
}

/// Let Files copy an already-complete archive. No second in-memory copy of the workspace.
private struct ExportBackup: View {
    let copy: ProjectBackup
    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(copy.url.lastPathComponent, systemImage: "doc.zipper")
                    Text("备份没有加密，可能包含 .env、Git 配置、私有代码和文件草稿。请保存到受信任的位置。")
                        .foregroundStyle(.secondary)
                }
                Button("存储到「文件」") { choosing = true }
                    .accessibilityIdentifier("backup.saveToFiles")
            }
            .navigationTitle("导出备份")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .sheet(isPresented: $choosing) {
                BackupPicker(file: copy.url) { dismiss() }
            }
        }
    }

    private struct BackupPicker: UIViewControllerRepresentable {
        let file: URL
        let completed: () -> Void

        final class Coordinator: NSObject, UIDocumentPickerDelegate {
            let completed: () -> Void
            init(_ completed: @escaping () -> Void) { self.completed = completed }
            func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
                if !urls.isEmpty { completed() }
            }
        }
        func makeCoordinator() -> Coordinator { Coordinator(completed) }
        func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
            let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
            picker.delegate = context.coordinator
            return picker
        }
        func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    }
}
#endif
