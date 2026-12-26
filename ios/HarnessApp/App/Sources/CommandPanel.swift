#if os(iOS)
import HarnessCore
import SwiftUI

/// The native panel runs single commands. The official terminal still owns interactive shells.
struct CommandPanel: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var current: WorkspaceCommand?
    @State private var stopping = false
    @State private var result: WorkspaceCommand.Outcome?
    @State private var problem: String?
    @FocusState private var focused: Bool

    private var project: ProjectRow? { model.projects.first { $0.id == model.boundProject && $0.open } }
    private var ready: Bool { project?.phase == "READY" && project?.writerUnknown == false }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(project?.name ?? (model.workspacesReady ? "未绑定工作区" : "正在打开工作区"), systemImage: "folder")
                        .font(.headline).lineLimit(1)
                    Spacer()
                    if ready {
                        Label("Linux 就绪", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green).accessibilityIdentifier("command.ready")
                    } else if project?.writerUnknown == true {
                        Text("请先检查工作区写入状态").foregroundStyle(.orange)
                    } else if model.boundPhase == "FAILED" {
                        Text(project?.reason ?? model.diagnostic ?? "Linux 运行失败").foregroundStyle(.orange)
                    } else if let reason = project?.reason ?? model.failure {
                        Text(reason).foregroundStyle(.orange)
                    } else if project == nil && (!model.failedProjects.isEmpty || model.unreadableProjectCount > 0) {
                        Text("请到文件中重试或恢复备份").foregroundStyle(.orange)
                    } else if model.workspacesReady && model.linux != "AVAILABLE" {
                        Text("Linux 不可用").foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                        Text("Linux 正在启动").foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)
                if model.unreadableProjectCount > 0 && project != nil {
                    Label("部分项目无法读取。运行前请核对上方的工作区。", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                } else if let preference = model.preferredProject, model.failedProjects.contains(preference), project != nil {
                    Label("首选工作区未能打开。本次命令将在上方显示的工作区运行。", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
                ZStack(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("输入 shell 命令").foregroundStyle(.secondary).padding(.leading, 5).padding(.top, 8)
                    }
                    TextEditor(text: $text)
                        .scrollContentBackground(.hidden)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused)
                        .disabled(current != nil)
                        .accessibilityLabel("命令")
                        .accessibilityIdentifier("command.input")
                }
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 56, idealHeight: 80, maxHeight: 116)
                .padding(8)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                if text.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(["pwd", "ls -la", "node --version", "git status --short"], id: \.self) { command in
                                Button(command) { text = command; focused = true }
                                    .font(.system(.subheadline, design: .monospaced)).buttonStyle(.bordered)
                            }
                        }
                    }
                }
                Text("每次在上方工作区根目录运行，最长 2 分钟。交互式操作请使用工作台终端。")
                    .font(.footnote).foregroundStyle(.secondary)
                Divider()
                if current != nil {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(stopping ? "正在停止…" : "正在运行…")
                        Spacer()
                        Button("停止", role: .destructive, action: stop).disabled(stopping)
                            .accessibilityIdentifier("command.stop")
                    }
                } else if let problem {
                    Text(problem).foregroundStyle(.orange)
                } else if let result {
                    Text(summary(result)).font(.headline).accessibilityIdentifier("command.result")
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if !result.output.isEmpty { Text(verbatim: result.output).accessibilityIdentifier("command.output") }
                            if !result.errors.isEmpty { Text(verbatim: result.errors).foregroundStyle(.secondary) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle("运行命令")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(current != nil)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }.disabled(current != nil)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("运行", action: run).keyboardShortcut(.return, modifiers: .command)
                        .accessibilityIdentifier("command.run")
                        .disabled(!ready || current != nil || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func summary(_ reply: WorkspaceCommand.Outcome) -> String {
        if reply.writerUnknown { return "无法确认写入已停止，请查看运行状态" }
        if reply.timedOut { return "命令超时" }
        if reply.cancelled { return "已取消" }
        if reply.refusal == "LEASE_BUSY" { return "工作区正执行其他命令，请稍后重试" }
        if let refusal = reply.refusal { return "未执行 · \(refusal)" }
        if let signal = reply.signal { return "已中断 · \(signal)" }
        if let code = reply.exitCode { return code == 0 ? "运行完成" : "退出码 \(code)" }
        return "未收到退出状态"
    }

    private func run() {
        guard current == nil, let host = model.host, let project, ready else { return }
        focused = false
        problem = nil
        result = nil
        do {
            let job = try host.command(in: project.id, text: text)
            current = job
            Task { @MainActor in
                result = await Task.detached(priority: .userInitiated) { job.run() }.value
                current = nil
                stopping = false
                model.refresh()
            }
        } catch { problem = "命令无效或工作区未就绪。" }
    }

    private func stop() {
        guard let current, !stopping else { return }
        stopping = true
        Task.detached(priority: .userInitiated) { current.cancel() }
    }
}
#endif
