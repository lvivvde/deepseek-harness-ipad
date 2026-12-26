#if os(iOS)
import HarnessCore
import SwiftUI
import UniformTypeIdentifiers

/// SwiftUI and the official page operate on the same project. Files imports are explicit copies.
struct WorkspaceBrowser: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String?
    @State private var folders: [ProjectDocuments.Entry] = []
    @State private var creatingProject = false
    @State private var showingBackups = false
    @State private var name = ""
    @State private var problem: String?

    private var projects: [ProjectRow] { model.projects.filter(\.open) }
    private var current: ProjectRow? {
        projects.first { $0.id == selected } ?? projects.first { $0.id == model.boundProject } ?? projects.first
    }

    var body: some View {
        NavigationStack(path: $folders) {
            Group {
                if let project = current, let files = try? model.host?.documents(for: project.id) {
                    DirectoryView(files: files, directory: "", draftProject: project.viewableDrafts > 0 ? project.name : nil)
                        .id(project.id)
                        .navigationDestination(for: ProjectDocuments.Entry.self) { folder in
                            DirectoryView(files: files, directory: folder.path)
                                .navigationTitle(folder.name)
                        }
                } else if model.workspacesReady && model.unreadableProjectCount > 0 {
                    Text("工作区登记信息无法读取或名称冲突，原目录已保留。请先重启检查，或点备份按钮恢复为新工作区。")
                        .foregroundStyle(.secondary).padding()
                } else if model.workspacesReady && model.openingProjects.isEmpty {
                    Text("暂无打开的工作区。可在上方菜单中重试，或点备份按钮恢复为新工作区。")
                        .foregroundStyle(.secondary).padding()
                } else if let failure = model.failure {
                    Text(fileMessage(failure)).foregroundStyle(.secondary)
                } else {
                    ProgressView("正在打开工作区…")
                }
            }
            .navigationTitle("工作区文件")
            .onAppear { model.resumeProjectOpening() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("files.close")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { showingBackups = true } label: {
                        Label("工作区备份", systemImage: "externaldrive.badge.timemachine")
                    }
                    .accessibilityIdentifier("files.backups")
                    .disabled(!model.workspacesReady)
                }
                ToolbarItem(placement: .principal) {
                    Menu {
                        ForEach(model.projects) { project in
                            if project.open {
                                Button {
                                    selected = project.id
                                } label: {
                                    if current?.id == project.id { Label(project.name, systemImage: "checkmark") }
                                    else { Text(project.name) }
                                }
                            } else {
                                WorkspaceRecoveryAction(model: model, project: project)
                            }
                        }
                        Divider()
                        Button { name = ""; creatingProject = true } label: {
                            Label("新建工作区", systemImage: "folder.badge.plus")
                        }
                        .disabled(!model.workspacesReady)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "folder")
                            Text(current?.name ?? "工作区文件").lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                        .font(.headline)
                    }
                    .accessibilityIdentifier("files.project")
                }
            }
            .sheet(isPresented: $showingBackups) {
                if let host = model.host {
                    ProjectBackupPanel(model: model, host: host, project: current) { id in
                        folders = []
                        selected = id
                        showingBackups = false
                    }
                }
            }
            .alert("新建工作区", isPresented: $creatingProject) {
                TextField("名称", text: $name).autocorrectionDisabled().textInputAutocapitalization(.never)
                Button("取消", role: .cancel) {}
                Button("创建") {
                    model.createWorkspace(name.trimmingCharacters(in: .whitespacesAndNewlines)) { result in
                        switch result {
                        case .success(let id): selected = id
                        case .failure(let error): problem = fileMessage(error.code)
                        }
                    }
                }
            } message: {
                if model.unreadableProjectCount > 0 {
                    Text("工作区登记信息不完整或有重名。为避免旧会话指向新项目，名称会附加短标识，过长时会缩短。")
                }
            }
            .alert("工作区创建失败", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(problem ?? "") }
        }
    }
}

private struct DirectoryView: View {
    let files: ProjectDocuments
    let directory: String
    var draftProject: String?
    @State private var showingDrafts = false
    @State private var entries: [ProjectDocuments.Entry] = []
    @State private var loading = true
    private struct Selection: Identifiable {
        let path, name: String
        var imported: String?
        var id: String { path }
    }
    @State private var editing: Selection?
    @State private var problem: String?
    @State private var filter = ""
    @State private var choosing = false
    @State private var importing = false

    var body: some View {
        List {
            let visible = entries.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }
            if draftProject != nil && filter.isEmpty {
                Button { showingDrafts = true } label: {
                    Label("工作区草稿", systemImage: "doc.on.doc")
                }
                .accessibilityIdentifier("files.drafts")
            }
            if let problem {
                Text(problem).foregroundStyle(.secondary)
                Button("重新载入") { Task { await load() } }
            } else if loading && entries.isEmpty {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            } else if visible.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: filter.isEmpty ? "folder" : "magnifyingglass").font(.largeTitle).foregroundStyle(.secondary)
                    Text(filter.isEmpty ? "文件夹为空" : "没有匹配的文件").font(.headline)
                    if filter.isEmpty { Button("新建文本文件", action: create) }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 48).listRowBackground(Color.clear)
            } else {
                ForEach(visible) { item in
                    if item.kind == .folder {
                        NavigationLink(value: item) { Label(item.name, systemImage: "folder") }
                    } else {
                        Button {
                            editing = Selection(path: item.path, name: item.name)
                        } label: {
                            HStack {
                                Label(item.name, systemImage: item.kind == .file ? "doc.text" : "link")
                                Spacer()
                                if item.kind == .other {
                                    Text("链接或特殊文件").foregroundStyle(.secondary).font(.caption)
                                } else if let size = item.size {
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                                        .foregroundStyle(.secondary).font(.caption)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(item.kind != .file)
                    }
                }
            }
        }
        .searchable(text: $filter, prompt: "筛选当前文件夹")
        .refreshable { await load() }
        .task { await load() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if importing { ProgressView() }
                else {
                    Button { choosing = true } label: { Label("从文件导入文本", systemImage: "square.and.arrow.down") }
                        .accessibilityIdentifier("files.import")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: create) { Label("新建文件", systemImage: "doc.badge.plus") }
                    .accessibilityIdentifier("files.new")
                    .disabled(importing)
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { result in
            switch result {
            case .failure: problem = "无法打开所选文件。"
            case .success(let url):
                importing = true
                Task { @MainActor in
                    defer { importing = false }
                    do {
                        let preview = try await Task.detached(priority: .userInitiated) { try coordinatedText(url) }.value
                        guard editing == nil else { return }
                        editing = Selection(path: "", name: url.lastPathComponent, imported: preview)
                    } catch { problem = fileMessage((error as? AppError)?.code) }
                }
            }
        }
        .sheet(isPresented: $showingDrafts) {
            if let draftProject { FileDraftPanel(files: files, project: draftProject) }
        }
        .sheet(item: $editing, onDismiss: { Task { await load() } }) { item in
            DocumentEditor(files: files, directory: directory, path: item.path, name: item.name, imported: item.imported)
        }
    }

    private func create() { editing = Selection(path: "", name: "") }

    @MainActor private func load() async {
        loading = true
        defer { loading = false }
        do {
            let listed = try await Task.detached(priority: .userInitiated) { [files, directory] in
                try files.list(directory)
            }.value
            guard !Task.isCancelled else { return }
            entries = listed
            problem = nil
        } catch { problem = fileMessage((error as? AppError)?.code) }
    }
}

private struct DocumentEditor: View {
    let files: ProjectDocuments
    let directory: String
    let path: String
    @Environment(\.dismiss) private var dismiss
    @State private var document: ProjectDocuments.Document?
    @State private var name: String
    @State private var text = ""
    @State private var problem: String?
    @State private var saving = false
    @State private var confirming = false
    @State private var saveCopy = false
    @State private var exporting = false
    @State private var exportFailed = false
    let previewingImport: Bool

    init(files: ProjectDocuments, directory: String, path: String, name: String, imported: String?) {
        previewingImport = imported != nil
        _text = .init(initialValue: imported ?? "")
        self.files = files
        self.directory = directory
        self.path = path
        _name = .init(initialValue: name)
    }

    private var creating: Bool { path.isEmpty || saveCopy }
    private var loaded: Bool { creating || document != nil }
    private var changed: Bool {
        creating ? !text.isEmpty || !name.isEmpty : !text.utf8.elementsEqual((document?.text ?? "").utf8)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                if let problem {
                    Text(fileMessage(problem)).foregroundStyle(.orange)
                    if !creating, document != nil, ["FS_STALE_VERSION", "FS_NOT_FOUND"].contains(problem) {
                        Button("另存为新文件") { name = ""; saveCopy = true; self.problem = nil }
                    }
                }
                if creating {
                    TextField("文件名，例如 README.md", text: $name)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder).accessibilityIdentifier("files.name")
                }
                if loaded {
                    TextEditor(text: $text)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityLabel("文件内容")
                        .accessibilityIdentifier("files.editor")
                        .disabled(saving)
                    HStack {
                        Button { exporting = true } label: {
                            Label("导出副本", systemImage: "square.and.arrow.up")
                                .frame(minHeight: 44)
                        }
                        .disabled(saving || name.isEmpty || text.utf8.count > ProjectDocuments.limit)
                        .accessibilityIdentifier("files.export")
                        Text("UTF-8")
                        Spacer()
                        Text("\(text.utf8.count) / \(ProjectDocuments.limit) 字节")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                } else if problem == nil { ProgressView("正在读取…") }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
            .navigationTitle(previewingImport ? "导入文本副本" : (creating ? "新建文本文件" : name))
            .fileExporter(isPresented: $exporting, document: FileCopy.text(text),
                          contentType: .data, defaultFilename: name) { result in
                if case .failure = result { exportFailed = true }
            }
            .alert("无法导出文件", isPresented: $exportFailed) { Button("好", role: .cancel) {} }
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(changed || saving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { if changed { confirming = true } else { dismiss() } }
                        .disabled(saving)
                        .confirmationDialog("放弃未保存的编辑？", isPresented: $confirming) {
                            Button("放弃编辑", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { Task { await save() } }
                        .keyboardShortcut("s")
                        .accessibilityIdentifier("files.save")
                        .disabled(saving || !loaded || !changed || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .task {
                guard !creating else { return }
                do {
                    let current = try await Task.detached(priority: .userInitiated) { [files, path] in try files.read(path) }.value
                    document = current
                    text = current.text
                } catch { problem = (error as? AppError)?.code ?? "FS_IO_ERROR" }
            }
        }
    }

    @MainActor private func save() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let original = creating ? nil : document
            _ = try await Task.detached(priority: .userInitiated) { [files, directory, name, text] in
                if let original { return try files.save(original, text: text) }
                return try files.create(name, in: directory, text: text)
            }.value
            dismiss()
        } catch { problem = (error as? AppError)?.code ?? "FS_IO_ERROR" }
    }
}

/// The security scope ends before any workspace change. Never retain a provider URL or bookmark.
private func coordinatedText(_ url: URL) throws -> String {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    var result: Result<String, Error>?
    var coordinationError: NSError?
    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { location in
        result = Result { try ProjectDocuments.importText(from: location) }
    }
    if let coordinationError { throw coordinationError }
    guard let result else { throw AppError("FS_IO_ERROR") }
    return try result.get()
}

enum FileCopy: FileDocument {
    static let readableContentTypes = [UTType.data]
    case text(String), bytes(Data)

    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        switch self {
        case .text(let text): return FileWrapper(regularFileWithContents: Data(text.utf8))
        case .bytes(let data): return FileWrapper(regularFileWithContents: data)
        }
    }
}

private func fileMessage(_ code: String?) -> String {
    switch code {
    case "FS_STALE_VERSION": return "文件已经更改。你的编辑仍在这里，可另存为新文件。"
    case "FS_NOT_OBSERVED": return "同名文件已存在，请使用其他名称。"
    case "FS_NOT_FOUND": return "找不到文件，请刷新文件夹。"
    case "TEXT_ONLY": return "编辑器仅支持 UTF-8 文本。"
    case "FS_TOO_LARGE": return "文本编辑器最多支持 512 KiB。"
    case "INVALID_FILE_NAME", "FS_SANDBOX_DENIED", "FS_LINK_REFUSED": return "请选择工作区中的普通文件，并使用有效文件名。"
    case "WORKSPACE_LEASE_BUSY": return "Linux 正在写入此工作区，完成后可重新打开文件。"
    case "WORKSPACE_DRAFT_HELD": return "Linux 正在写入。已暂存为草稿，命令完成后会核对版本。"
    case "PROJECT_NAME_TAKEN": return "已有同名工作区。"
    case "PROJECT_NAME_REFUSED", "PROJECT_REFUSED": return "请使用有效的工作区名称。"
    default: return "操作未完成（\(code ?? "FS_IO_ERROR")）"
    }
}
#endif
