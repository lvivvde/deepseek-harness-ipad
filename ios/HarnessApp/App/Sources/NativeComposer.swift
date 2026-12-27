#if os(iOS)
import HarnessCore
import SwiftUI
import UIKit

/// The official editor owns the live conversation. Recovery always goes to
/// the native editor first and never sends a message.
@MainActor
final class NativeComposer: ObservableObject {
    @Published private(set) var visible = true
    @Published private(set) var transferring = false
    @Published var notice: String?
    @Published private(set) var previous: String?
    @Published private(set) var nativeReadable = true
    @Published private(set) var restoring = false
    @Published private(set) var recovery: WorkbenchDrafts.State?
    @Published private var copyFailed = false
    @Published private var oversized: Set<String> = []
    var recoveryProblem: String? {
        if copyFailed { return "本机无法读写工作台草稿副本，请先另存原文。" }
        return oversized.isEmpty ? nil : "有工作台草稿超过 64 KiB，最新文字未备份，请另存原文。"
    }
    var copies: [WorkbenchDrafts.Entry] { recovery?.entries ?? [] }
    @Published var text: String { didSet { if !loadingSavedText && nativeReadable { scheduleSave() } } }
    private var loadingSavedText = false
    private let draft: NativeDraft
    private let workbench: WorkbenchDrafts
    private var staged: (session: String, text: String)?
    private var delay: Task<Void, Never>?
    private let io = DispatchQueue(label: "app.native-draft", qos: .userInitiated)
    private var pending: DispatchWorkItem?
    private var engaged = false

    init(root: URL) {
        draft = NativeDraft(root: root)
        workbench = WorkbenchDrafts(root: root)
        do { text = try draft.read() }
        catch {
            text = ""
            nativeReadable = false
            engaged = true
        }
        io.async { [weak self, draft] in
            let value = try? draft.lastTransfer()
            Task { @MainActor in self?.previous = value }
        }
        reloadCopies()
    }

    private func loadSavedText(_ value: String) {
        loadingSavedText = true
        text = value
        loadingSavedText = false
        notice = nil
    }

    func reloadNative() {
        do {
            loadSavedText(try draft.read())
            nativeReadable = true
        } catch {
            nativeReadable = false
        }
    }

    func reloadCopies() {
        updateCopies { try $0.read() }
    }

    /// An oversized paste is reported without its contents. Keep the latest
    /// complete copy, even if that edit was still waiting for the debounce.
    func record(session: String, text: String?) {
        guard recovery?.enabled == true, !session.isEmpty, session.utf8.count <= 256 else { return }
        guard let text, text.utf8.count <= WorkbenchDrafts.byteLimit else {
            flushWorkbench()
            if !oversized.contains(session) { oversized.insert(session) }
            return
        }
        if oversized.contains(session) { oversized.remove(session) }
        if staged?.session != session { flushWorkbench() }
        delay?.cancel()
        staged = (session, text)
        // Do not leave a submitted or explicitly erased message on disk.
        if text.isEmpty { flushWorkbench(); return }
        delay = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
            self?.flushWorkbench()
        }
    }

    private func flushWorkbench() {
        delay?.cancel()
        delay = nil
        guard let staged else { return }
        self.staged = nil
        updateCopies { try $0.update(session: staged.session, text: staged.text) }
    }

    func setRecovery(_ enabled: Bool) {
        if !enabled {
            staged = nil
            delay?.cancel()
            delay = nil
        }
        updateCopies { try $0.setEnabled(enabled) }
    }

    private func updateCopies(_ edit: @escaping @Sendable (WorkbenchDrafts) throws -> WorkbenchDrafts.State) {
        io.async { [weak self, workbench] in
            do {
                let state = try edit(workbench)
                DispatchQueue.main.async { [weak self] in
                    self?.recovery = state
                    self?.copyFailed = false
                    if !state.enabled { self?.oversized.removeAll() }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in self?.copyFailed = true }
            }
        }
    }

    var canRestore: Bool { nativeReadable && text.isEmpty && !transferring && !restoring }

    func discard(_ entry: WorkbenchDrafts.Entry) {
        updateCopies { try $0.remove(entry) }
    }

    func recover(_ entry: WorkbenchDrafts.Entry) {
        guard canRestore, copies.contains(entry) else { return }
        restoring = true
        flush()
        show()
        io.async { [weak self, workbench, draft] in
            let result = Result { try workbench.restore(entry, into: draft) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                restoring = false
                switch result {
                case .success(let state):
                    recovery = state
                    loadSavedText(entry.text)
                case .failure:
                    reloadNative()
                    reloadCopies()
                    notice = "恢复未完成，请检查原生草稿和工作台副本。"
                }
            }
        }
    }

    func restore() {
        guard canRestore, let previous else { return }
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
        flushWorkbench()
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
            loadSavedText("")
            visible = false
            web.saveSession()
        case "occupied": notice = "当前会话已有草稿。请先在工作台处理，或打开新会话。"
        case "busy": notice = "工作台正在输入，请先完成选词。"
        case "unsupported": notice = "包含编辑器不支持的特殊字符，原文已保留。"
        default: notice = "请在工作台打开可编辑的会话，再回来放入草稿。"
        }
    }
}

struct NativeStart: ViewModifier {
    @ObservedObject var model: AppModel
    @ObservedObject var composer: NativeComposer
    @Binding var showingStatus: Bool
    @FocusState private var focused: Bool
    @State private var showingFiles = false
    @State private var showingCommand = false
    @State private var showingCopies = false
    @State private var toolbarWidth: CGFloat = 0
    @AppStorage("preferNativeDraft") private var preferNativeDraft = false
    @State private var confirmingForget = false
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    private let accent = Color(red: 0.24, green: 0.43, blue: 0.98)

    func body(content: Content) -> some View {
        let placement = model.keyboardLayout.toolbar(width: toolbarWidth, editorFocused: model.webEditorFocused)
        let systemInset = if case .raised = placement { false } else { model.keyboardLayout.occupiesBottom }
        content.overlay {
            if composer.visible {
                GeometryReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            header
                            Spacer(minLength: 8)
                            VStack(spacing: 18) {
                                if proxy.size.height > 415 && !typeSize.isAccessibilitySize {
                                    Text("探索未至之境").font(.system(size: 30, weight: .semibold))
                                }
                                input
                                footer
                            }
                            .frame(maxWidth: 728)
                            .padding(.horizontal, proxy.size.width > 570 ? 40 : 16)
                            Spacer(minLength: 8)
                            if proxy.size.height > 500 && !typeSize.isAccessibilitySize { Spacer().frame(height: 64) }
                        }
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                    }
                    .scrollDismissesKeyboard(.never)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(uiColor: .systemBackground).ignoresSafeArea())
                }
                .transition(.opacity)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { toolbarWidth = $0 }
        // A floating row intercepts taps on tall drafts before the keyboard
        // opens. Give tools their own space without replacing the WebView.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !composer.visible && model.previewURL == nil && model.keyboardLayout != .docked {
                toolbar(placement)
                    .buttonStyle(UtilityButtonStyle())
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial)
                    .overlay(alignment: .top) { Divider() }
            }
        }
        // A floating frame followed by didHide can leave the workbench's old
        // docked inset. The native draft can focus before WebHost exists, so
        // always let SwiftUI avoid the keyboard while that draft is visible.
        .ignoresSafeArea(.keyboard, edges: composer.visible || systemInset ? [] : .bottom)
        .animation(reducedMotion ? nil : .easeOut(duration: 0.16), value: composer.visible)
        .sheet(isPresented: $showingCommand) { CommandPanel(model: model) }
        .sheet(isPresented: $showingFiles) { WorkspaceBrowser(model: model) }
        .sheet(isPresented: $showingCopies) { WorkbenchCopies(composer: composer) }
        .onChange(of: focused) { if $0 { composer.show() } }
        .onChange(of: model.workbenchReady) { ready in
            if ready && !focused && !preferNativeDraft { composer.ready() }
            if !ready { composer.show() }
        }
    }

    @ViewBuilder private func toolbar(_ placement: KeyboardLayout.Toolbar) -> some View {
        switch placement {
        case .standard:
            toolButtons(iconSpacing: 16)
        case .sides(let width):
            HStack(spacing: 0) {
                keyboardHint.padding(.horizontal, 12).frame(width: width)
                Spacer(minLength: 0)
                toolButtons(iconSpacing: 4).padding(.horizontal, 12).frame(width: width)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        case .split(let width):
            HStack(spacing: 0) {
                HStack(spacing: 4) {
                    keyboardHint.frame(width: 72)
                    draftButtons
                }.frame(width: width)
                Spacer(minLength: 0)
                HStack(spacing: 4) { workspaceButtons }.frame(width: width)
            }
            .labelStyle(.iconOnly)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        case .raised(let bottom):
            // This inset replaces automatic avoidance for a short keyboard
            // frame; otherwise a reported bar would be counted twice.
            // Keep 236 points for five buttons, plus the hint and one gap.
            let row = toolbarWidth >= 312 ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(spacing: 0))
            row {
                keyboardHint.frame(minWidth: 72)
                toolButtons(iconSpacing: 4).layoutPriority(1)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.bottom, bottom)
        }
    }

    private func toolButtons(iconSpacing: CGFloat) -> some View {
        ViewThatFits(in: .horizontal) {
            tools(spacing: 16).labelStyle(.titleAndIcon).fixedSize()
            tools(spacing: iconSpacing).labelStyle(.iconOnly).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }

    private func tools(spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            draftButtons
            workspaceButtons
        }
    }

    @ViewBuilder private var draftButtons: some View {
        Button { composer.show() } label: {
            Label("草稿", systemImage: composer.text.isEmpty ? "square.and.pencil" : "pencil.and.list.clipboard")
                .overlay(alignment: .topTrailing) {
                    if !composer.text.isEmpty { Circle().fill(accent).frame(width: 7, height: 7).offset(x: 4, y: -3) }
                }
        }
        .accessibilityLabel("原生草稿")
        .accessibilityIdentifier("native.compose")
        .keyboardShortcut("e", modifiers: [.command, .shift])
        recovery
    }

    @ViewBuilder private var workspaceButtons: some View {
        files
        command
        status
    }

    // A hardware keyboard can also leave the shortcut bar visible. Keep this
    // passive and in the same row so typing and focus stay with the workbench.
    private var keyboardHint: some View {
        let instruction = "只剩快捷栏？点「拼」或键盘图标，选「显示键盘」"
        return ViewThatFits(in: .horizontal) {
            Text(instruction).fixedSize()
            Text("「拼」或键盘图标 → 显示键盘").fixedSize()
            Text("拼 / \(Image(systemName: "keyboard"))\n显示键盘")
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .font(.caption)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .accessibilityLabel(instruction)
        .accessibilityIdentifier("native.keyboardHint")
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 18, weight: .bold)).foregroundStyle(accent)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text("deepseek").font(.system(size: 21, weight: .bold, design: .rounded))
                    badge
                }.fixedSize()
                badge.fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
            Spacer()
            recovery.buttonStyle(UtilityButtonStyle())
            files.buttonStyle(UtilityButtonStyle())
            command.buttonStyle(UtilityButtonStyle())
            status.buttonStyle(UtilityButtonStyle())
        }
        .labelStyle(.iconOnly)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private var badge: some View {
        Text("HARNESS")
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .tracking(0.6).padding(.horizontal, 5).padding(.vertical, 2)
            .foregroundStyle(Color(uiColor: .systemBackground))
            .background(Color.primary, in: RoundedRectangle(cornerRadius: 3))
    }

    @ViewBuilder private var recovery: some View {
        if !composer.copies.isEmpty {
            Button { showingCopies = true } label: {
                Label("找回", systemImage: "clock.arrow.circlepath")
            }
            .accessibilityLabel("找回工作台草稿")
            .accessibilityIdentifier("native.recover")
        }
    }

    private var command: some View {
        Button { showingCommand = true } label: { Label("命令", systemImage: "terminal") }
            .accessibilityLabel("运行命令")
            .accessibilityIdentifier("native.command")
            .keyboardShortcut("k", modifiers: [.command, .shift])
    }

    private var files: some View {
        Button { showingFiles = true } label: { Label("文件", systemImage: "folder") }
            .accessibilityLabel("工作区文件")
            .accessibilityIdentifier("native.files")
            .keyboardShortcut("o")
    }

    private var status: some View {
        let warning = model.needsAttention || composer.recoveryProblem != nil
        return Button { showingStatus = true } label: {
            Label("状态", systemImage: warning ? "exclamationmark.triangle.fill" : "cpu")
                .foregroundStyle(warning ? Color.orange : Color.secondary)
        }
        .accessibilityLabel("运行状态")
        .accessibilityValue(warning ? "需要处理" : "")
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
                    .disabled(!composer.nativeReadable || composer.restoring)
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
                        .disabled(!composer.canRestore)
                        Button(role: .destructive) { confirmingForget = true } label: {
                            Label("删除上次副本", systemImage: "trash")
                        }
                        .disabled(composer.transferring)
                    } label: {
                        ViewThatFits(in: .horizontal) {
                            Label("本地草稿", systemImage: "clock.arrow.circlepath").fixedSize()
                            Image(systemName: "clock.arrow.circlepath")
                        }
                        .font(.subheadline).frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("本地草稿")
                    .accessibilityIdentifier("native.history")
                    .confirmationDialog("删除上次放入会话的本地副本？", isPresented: $confirmingForget, titleVisibility: .visible) {
                        Button("删除副本", role: .destructive) { composer.forget() }
                    }
                } else if !typeSize.isAccessibilitySize {
                    Label("本地草稿", systemImage: "square.and.pencil")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button {
                    focused = false
                    Task { if let web = model.web { await composer.transfer(to: web) } }
                } label: {
                    ViewThatFits(in: .horizontal) {
                        Label("放入会话", systemImage: "arrow.up.right").fixedSize()
                        Text("放入会话").fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14).padding(.vertical, 4).frame(minHeight: 44)
                    .background(accent, in: Capsule())
                    .foregroundStyle(.white)
                    .opacity(canTransfer ? 1 : 0.62)
                }
                .layoutPriority(1)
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
            if !composer.nativeReadable {
                Text("暂时无法读取原生草稿，已暂停编辑以保留原文。")
                Button("重试读取") { composer.reloadNative() }
                    .accessibilityIdentifier("native.retryDraft")
            } else if let notice = composer.notice ?? composer.recoveryProblem {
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
                        .frame(minHeight: 44)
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
        configuration.label.font(.subheadline.weight(.medium))
            .frame(minWidth: 44, minHeight: 44)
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
