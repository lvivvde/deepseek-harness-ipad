#if os(iOS)
import HarnessCore
import SwiftUI

/// Keep failed saves visible even when the docked keyboard hides the toolbar.
struct WorkbenchDraftWarning: View {
    @ObservedObject var composer: NativeComposer

    var body: some View {
        if !composer.visible, let problem = composer.recoveryProblem {
            Label(problem, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .padding(.horizontal).padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(Color.orange.opacity(0.16))
                .accessibilityIdentifier("drafts.warning")
        }
    }
}

struct WorkbenchDraftSettings: View {
    @ObservedObject var composer: NativeComposer
    @State private var confirming = false

    var body: some View {
        Section {
            if let recovery = composer.recovery {
                Toggle("在本机保留工作台草稿", isOn: Binding(
                    get: { recovery.enabled },
                    set: { enabled in
                        if enabled { composer.setRecovery(true) }
                        else { confirming = true }
                    }
                ))
                .accessibilityIdentifier("drafts.enabled")
            } else if composer.recoveryProblem != nil {
                Button("重试读取工作台草稿") { composer.reloadCopies() }
                Button("关闭并清除本机副本…", role: .destructive) { confirming = true }
            } else {
                ProgressView("读取工作台草稿…")
            }
            if let problem = composer.recoveryProblem {
                Text(problem).foregroundStyle(.orange)
            }
        } footer: {
            Text("可从时钟按钮找回最近 5 个会话未发送的文字，每条上限 64 KiB。恢复时先放入空白原生草稿，不会自动发送。")
        }
        .alert("关闭并删除工作台草稿副本？", isPresented: $confirming) {
            Button("关闭并删除副本", role: .destructive) { composer.setRecovery(false) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("工作台输入框、原生草稿和聊天记录不受影响。")
        }
    }
}

struct WorkbenchCopies: View {
    @ObservedObject var composer: NativeComposer
    @Environment(\.dismiss) private var dismiss
    @State private var removing: WorkbenchDrafts.Entry?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(composer.copies) { entry in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(entry.edited.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                            Text(verbatim: entry.text).lineLimit(3)
                            HStack {
                                Button("恢复到原生草稿") {
                                    composer.recover(entry)
                                    dismiss()
                                }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("drafts.restore")
                                .disabled(!composer.canRestore)
                                Spacer()
                                Button(role: .destructive) { removing = entry } label: {
                                    Label("删除", systemImage: "trash").labelStyle(.iconOnly)
                                        .frame(width: 44, height: 44)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityIdentifier("drafts.delete")
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    if !composer.nativeReadable { Text("原生草稿读取失败，请先返回原生草稿页重试。") }
                    else if !composer.canRestore { Text("原生草稿已有内容，请先处理后再恢复。") }
                } footer: {
                    Text("仅在本机保留最近 5 个会话未发送的文字，不包含附件。恢复后请确认会话再发送。")
                }
            }
            .navigationTitle("工作台草稿")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
            .onChange(of: composer.copies.isEmpty) { if $0 { dismiss() } }
            .alert("删除本机恢复副本？", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), presenting: removing) { entry in
                Button("删除这条草稿", role: .destructive) { composer.discard(entry) }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("不会修改工作台输入框或原生草稿。")
            }
        }
    }
}
#endif
