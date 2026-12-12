#if os(iOS)
import HarnessCore
import SwiftUI
import UIKit

/// Owns only the local draft. The official editor and its session remain authoritative
/// after a successful, user-requested handoff.
@MainActor
final class NativeComposer: ObservableObject {
    @Published private(set) var visible = true
    @Published private(set) var transferring = false
    @Published var notice: String?
    @Published private(set) var previous: String?
    @Published var text: String { didSet { if !archiving { scheduleSave() } } }
    private var archiving = false
    private let draft: NativeDraft
    private let io = DispatchQueue(label: "app.native-draft", qos: .userInitiated)
    private var pending: DispatchWorkItem?
    private var engaged = false

    init(root: URL) {
        draft = NativeDraft(root: root)
        do { text = try draft.read() }
        catch {
            text = ""
            notice = "本地草稿读取失败"
            engaged = true
        }
        io.async { [weak self, draft] in
            let value = try? draft.lastTransfer()
            Task { @MainActor in self?.previous = value }
        }
    }

    func restore() {
        guard text.isEmpty, !transferring, let previous else { return }
        text = previous
        notice = nil
        show()
    }

    func forget() {
        io.async { [weak self, draft] in
            do {
                try draft.forgetTransfer()
                Task { @MainActor in self?.previous = nil }
            } catch { Task { @MainActor in self?.notice = "副本删除失败" } }
        }
    }

    func show() { engaged = true; visible = true }
    func hide() { flush(); visible = false }

    func ready() {
        if !engaged && text.isEmpty { visible = false }
    }

    func flush() {
        guard pending != nil else { return }
        scheduleSave(immediate: true)
    }

    private func scheduleSave(immediate: Bool = false) {
        pending?.cancel()
        let item = DispatchWorkItem { [draft, text, weak self] in
            do { try draft.save(text) }
            catch { Task { @MainActor in self?.notice = "草稿未保存，请先保留一份副本。" } }
        }
        pending = immediate ? nil : item
        if immediate { io.async(execute: item) }
        else { io.asyncAfter(deadline: .now() + 0.15, execute: item) }
    }

    func transfer(to web: WebHost) async {
        guard !transferring, !text.isEmpty else { return }
        transferring = true
        defer { transferring = false }
        notice = nil
        let submitted = text
        flush()
        switch await web.writeDraft(submitted) {
        case "accepted":
            let archived = await withCheckedContinuation { continuation in
                io.async { [draft] in
                    continuation.resume(returning: (try? draft.archive(ifUnchanged: submitted)) ?? false)
                }
            }
            if archived { previous = submitted }
            guard text.utf8.elementsEqual(submitted.utf8) else {
                notice = "前一版已放入会话，新的编辑仍在这里。"
                return
            }
            guard archived else {
                notice = "已放入会话，副本未保存。原文仍在这里。"
                return
            }
            archiving = true
            text = ""
            archiving = false
            visible = false
            web.saveSession()
        case "occupied": notice = "当前会话已有草稿。请先在工作台处理，或打开新会话。"
        case "busy": notice = "工作台正在输入，请先完成选词。"
        case "unsupported": notice = "包含编辑器不支持的特殊字符，原文已保留。"
        default: notice = "请在工作台打开可编辑的会话，再回来放入草稿。"
        }
    }
}

struct NativeStart: View {
    @ObservedObject var model: AppModel
    @ObservedObject var composer: NativeComposer
    @Binding var showingStatus: Bool
    @Environment(\.scenePhase) private var phase
    @FocusState private var focused: Bool
    @State private var showingFiles = false
    @State private var showingCommand = false
    @AppStorage("preferNativeDraft") private var preferNativeDraft = false
    @State private var confirmingForget = false
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    private let accent = Color(red: 0.24, green: 0.43, blue: 0.98)

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if composer.visible {
                GeometryReader { proxy in
                    VStack(spacing: 0) {
                        header
                        Spacer(minLength: 8)
                        VStack(spacing: 18) {
                            if proxy.size.height > 415 {
                                Text("探索未至之境").font(.system(size: 30, weight: .semibold))
                            }
                            input
                            footer
                        }
                        .frame(maxWidth: 728)
                        .padding(.horizontal, proxy.size.width > 570 ? 40 : 16)
                        Spacer(minLength: 8)
                        if proxy.size.height > 500 { Spacer().frame(height: 64) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(uiColor: .systemBackground).ignoresSafeArea())
                }
                .transition(.opacity)
            } else if model.previewURL == nil {
                HStack(spacing: 6) {
                    Button { composer.show() } label: {
                        Image(systemName: composer.text.isEmpty ? "square.and.pencil" : "pencil.and.list.clipboard")
                            .overlay(alignment: .topTrailing) {
                                if !composer.text.isEmpty { Circle().fill(accent).frame(width: 7, height: 7).offset(x: 4, y: -3) }
                            }
                    }
                    .accessibilityLabel("原生草稿")
                    .accessibilityIdentifier("native.compose")
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    files
                    command
                    status
                }
                .buttonStyle(UtilityButtonStyle())
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.08)))
                .padding(.trailing, 14)
                .padding(.bottom, 148)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .animation(reducedMotion ? nil : .easeOut(duration: 0.16), value: composer.visible)
        .sheet(isPresented: $showingCommand) { CommandPanel(model: model) }
        .sheet(isPresented: $showingFiles) { WorkspaceBrowser(model: model) }
        .onChange(of: focused) { if $0 { composer.show() } }
        .onChange(of: model.workbenchReady) { ready in
            if ready && !focused && !preferNativeDraft { composer.ready() }
            if !ready { composer.show() }
        }
        .onChange(of: phase) { if $0 != .active { composer.flush() } }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 18, weight: .bold)).foregroundStyle(accent)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text("deepseek").font(.system(size: 21, weight: .bold, design: .rounded))
                    badge
                }.fixedSize()
                badge
            }
            Spacer()
            files.buttonStyle(UtilityButtonStyle())
            command.buttonStyle(UtilityButtonStyle())
            status.buttonStyle(UtilityButtonStyle())
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private var badge: some View {
        Text("HARNESS")
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .tracking(0.6).padding(.horizontal, 5).padding(.vertical, 2)
            .foregroundStyle(Color(uiColor: .systemBackground))
            .background(Color.primary, in: RoundedRectangle(cornerRadius: 3))
    }

    private var command: some View {
        Button { showingCommand = true } label: { Image(systemName: "terminal") }
            .accessibilityLabel("运行命令")
            .accessibilityIdentifier("native.command")
            .keyboardShortcut("k", modifiers: [.command, .shift])
    }

    private var files: some View {
        Button { showingFiles = true } label: { Image(systemName: "folder") }
            .accessibilityLabel("工作区文件")
            .accessibilityIdentifier("native.files")
            .keyboardShortcut("o")
    }

    private var status: some View {
        Button { showingStatus = true } label: {
            let warning = model.sessionPhase == "BLOCKED" || model.diagnostic != nil || model.projects.contains { $0.writerUnknown }
            Image(systemName: warning ? "exclamationmark.triangle.fill" : "cpu")
                .foregroundStyle(warning ? Color.orange : Color.secondary)
        }
        .accessibilityLabel("运行状态")
        .accessibilityIdentifier("native.status")
        .keyboardShortcut("i", modifiers: [.command, .shift])
    }

    private var input: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topLeading) {
                if composer.text.isEmpty {
                    Text("描述你想完成的任务…").foregroundStyle(.tertiary)
                        .padding(.leading, 5).padding(.top, 8).allowsHitTesting(false)
                }
                TextEditor(text: $composer.text)
                    .scrollContentBackground(.hidden)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($focused)
                    .accessibilityLabel("原生草稿")
                    .accessibilityIdentifier("native.draft")
                    .background(MountedInput(mark: model.inputMounted))
            }
            .font(.body)
            .frame(minHeight: 54, idealHeight: 84, maxHeight: 126)
            HStack(spacing: 10) {
                if composer.previous != nil {
                    Menu {
                        Button { composer.restore(); focused = true } label: {
                            Label("恢复上次放入的草稿", systemImage: "arrow.counterclockwise")
                        }
                        .disabled(!composer.text.isEmpty || composer.transferring)
                        Button(role: .destructive) { confirmingForget = true } label: {
                            Label("删除上次副本", systemImage: "trash")
                        }
                        .disabled(composer.transferring)
                    } label: {
                        Label("本地草稿", systemImage: "clock.arrow.circlepath")
                            .font(.subheadline).frame(minHeight: 40)
                    }
                    .accessibilityIdentifier("native.history")
                    .confirmationDialog("删除上次放入会话的本地副本？", isPresented: $confirmingForget, titleVisibility: .visible) {
                        Button("删除副本", role: .destructive) { composer.forget() }
                    }
                } else {
                    Label("本地草稿", systemImage: "square.and.pencil")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    focused = false
                    Task { if let web = model.web { await composer.transfer(to: web) } }
                } label: {
                    Label("放入会话", systemImage: "arrow.up.right")
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14).frame(height: 40)
                        .background(accent, in: Capsule())
                        .foregroundStyle(.white)
                        .opacity(canTransfer ? 1 : 0.62)
                }
                .accessibilityIdentifier("native.transfer")
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canTransfer)
            }
        }
        .padding(.leading, 17).padding(.trailing, 12).padding(.vertical, 12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(focused ? accent.opacity(0.5) : Color.primary.opacity(0.13)))
        .shadow(color: .black.opacity(0.055), radius: 13, y: 4)
    }

    private var canTransfer: Bool {
        model.workbenchReady && !composer.text.isEmpty && !composer.transferring && model.sessionPhase != "BLOCKED"
    }

    private var footer: some View {
        VStack(spacing: 10) {
            if let notice = composer.notice {
                Text(notice).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if let code = model.webFailure ?? (model.workspacesReady ? nil : model.failure) {
                Text("工作台未就绪 · \(code)").foregroundStyle(.orange)
                if model.webFailure != nil { Button("重新载入工作台") { model.reloadPage() } }
            } else if model.workbenchReady {
                Button {
                    focused = false
                    composer.hide()
                } label: {
                    Label(composer.text.isEmpty ? "打开工作台" : "保留草稿，打开工作台", systemImage: "rectangle.split.2x1")
                        .padding(.vertical, 8)
                }
                .accessibilityIdentifier("native.workbench")
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("工作台载入中，可先输入").foregroundStyle(.secondary)
                }
            }
        }
        .font(.subheadline)
        .frame(minHeight: 36)
    }
}

private struct UtilityButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 16, weight: .medium))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.45 : 1)
    }
}

/// Record a laid-out, attached native input, not just SwiftUI body evaluation.
private struct MountedInput: UIViewRepresentable {
    let mark: () -> Void
    final class Marker: UIView {
        var mark: (() -> Void)?
        override func layoutSubviews() {
            super.layoutSubviews()
            if window != nil && !bounds.isEmpty {
                mark?()
                mark = nil
            }
        }
    }
    func makeUIView(context: Context) -> Marker {
        let view = Marker()
        view.isUserInteractionEnabled = false
        view.mark = mark
        return view
    }
    func updateUIView(_ uiView: Marker, context: Context) {}
}
#endif
