#if os(macOS)
import AppKit
#else
import Combine
#endif
import Foundation
import HarnessCore
import ModelGateway

/// The model key, typed by the user in the official settings page and handed straight to Swift. Read only
/// where a model request is built; never stored or logged, and the Worker keeps only a placeholder.
final class KeyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var key = ""
    var value: String? { lock.lock(); defer { lock.unlock() }; return key.isEmpty ? nil : key }
    func set(_ value: String) { lock.lock(); key = value; lock.unlock() }
}

/// One row of the projects panel, decoded from the host's `projects` reply.
struct ProjectRow: Identifiable, Equatable {
    struct Capability: Equatable { let name, path: String; let available: Bool; let reason: String? }
    let id, name, mount, phase: String
    let pluginEnabled, open, writerUnknown: Bool
    let reason: String?
    let pluginState: String?
    let recoveryComparison: String?
    let unknownCalls, viewableDrafts, missingDrafts, pendingOrAppliedDrafts: Int
    let capabilities: [Capability]

    init?(_ entry: [String: Any]) {
        guard let id = entry["id"] as? String, let name = entry["name"] as? String, let mount = entry["mount"] as? String,
              let phase = entry["phase"] as? String, let enabled = entry["pluginEnabled"] as? Bool, let open = entry["open"] as? Bool
        else { return nil }
        self.id = id; self.name = name; self.mount = mount; self.phase = phase; pluginEnabled = enabled; self.open = open
        writerUnknown = entry["writerUnknown"] as? Bool ?? false
        let recovery = entry["recovery"] as? [String: Any]
        recoveryComparison = recovery?["comparison"] as? String
        unknownCalls = recovery?["unknownCalls"] as? Int ?? 0
        viewableDrafts = recovery?["viewableDrafts"] as? Int ?? 0
        missingDrafts = recovery?["missingDrafts"] as? Int ?? 0
        let drafts = recovery?["drafts"] as? Int ?? 0
        pendingOrAppliedDrafts = max(0, drafts - viewableDrafts - missingDrafts)
        reason = entry["reason"] as? String
        let declaration = entry["capabilities"] as? [String: Any]
        pluginState = (declaration?["plugin"] as? [String: Any])?["state"] as? String
        capabilities = (declaration?["items"] as? [[String: Any]] ?? []).compactMap {
            guard let name = $0["name"] as? String, let path = $0["path"] as? String, let available = $0["available"] as? Bool else { return nil }
            return Capability(name: name, path: path, available: available, reason: $0["reason"] as? String)
        }
    }
}

struct WorkspaceLaunch: Sendable {
    let remaining: [String]
    let failed: Set<String>
}

/// Wires the App: projects under Application Support, one QEMU machine, the model gateway and
/// the official page. Linux binds to the first plugin-enabled project the user opens.
@MainActor
final class AppModel: ObservableObject {
    // Names the data folder only; it stays the same when a signing file overrides the bundle ID.
    static let bundleIdentifier = "org.lvivvde.harness.candidate"

    @Published private(set) var projects: [ProjectRow] = []
    @Published private(set) var openingProjects: Set<String> = []
    @Published private(set) var failedProjects: Set<String> = []
    var unreadableProjectCount: Int { host?.registry.unreadableProjectCount ?? 0 }
    @Published private(set) var linux = "…"
    @Published private(set) var boundProject: String?
    var boundPhase: String? { projects.first { $0.id == boundProject }?.phase }
    // The last VM diagnostic survives a successful restart. Only current issues
    // require attention in either platform's status button.
    var needsAttention: Bool {
        sessionPhase == "BLOCKED" || (sessionPhase == "UNSAVED" && sessionFailure != nil)
            || boundPhase == "FAILED" || projects.contains { $0.writerUnknown || $0.missingDrafts > 0 }
            || !failedProjects.isEmpty || unreadableProjectCount > 0
    }
    @Published private(set) var preferredProject: String?
    @Published private(set) var savingPreference = false
    @Published private(set) var diagnostic: String?
    @Published private(set) var failure: String?
    @Published private(set) var webStarted = false
    @Published private(set) var workbenchReady = false
    @Published private(set) var workspacesReady = false
    @Published private(set) var webFailure: String?
    #if os(iOS)
    lazy var composer = NativeComposer(root: root)
    private var draftObservation: AnyCancellable?
    @Published private(set) var keyboardLayout = WebHost.KeyboardLayout.hidden
    @Published private(set) var webEditorFocused = false
    #endif
    @Published private(set) var sessionPhase = "NOT_STARTED"
    @Published private(set) var sessionDiagnosis: String?
    @Published private(set) var sessionFailure: String?
    @Published private(set) var sessionSavedAt: Date?
    /// Ports listening in the guest, and the forwarded preview address while one is open (#23).
    @Published private(set) var previewPorts: [Int] = []
    @Published private(set) var previewURL: URL?

    private(set) var web: WebHost?
    private(set) var host: AppHost?
    private let root: URL
    private let key = KeyBox()
    var modelKeyConfigured: Bool { key.value != nil }
    private let background = DispatchQueue(label: "app.model", qos: .userInitiated)
    private let recoveryQueue = DispatchQueue(label: "app.projects", qos: .utility)
    private var waitingForEditor: [String] = []
    private var requestedAllProjects = false
    private var timer: Timer?
    private var readyFallback: Task<Void, Never>?
    private let startup = LaunchMetrics()

    init() {
        let environment = ProcessInfo.processInfo.environment
        root = environment["HARNESS_CANDIDATE_ROOT"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(Self.bundleIdentifier)
        startup.mark(.model)
        startup.logs = root.appendingPathComponent("logs")
        // Neither the JavaScript engine nor the registry must run before the first native frame.
        background.async { [weak self, root, key] in
            do {
                let host = try Self.makeHost(root: root, key: key)
                DispatchQueue.main.async { self?.attach(host, environment: environment) }
            } catch {
                let code = (error as? AppError)?.code ?? "APP_SETUP_FAILED"
                DispatchQueue.main.async { self?.failure = code }
            }
        }
    }

    nonisolated private static func makeHost(root: URL, key: KeyBox) throws -> AppHost {
        let logs = root.appendingPathComponent("logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let resources = Bundle.main.resourceURL!
        let webRoot = resources.appendingPathComponent("Web")
        let inputs = resources.appendingPathComponent("LinuxInputs")
        let registry = try ProjectRegistry(root: root.path, skipUnreadableRecords: true)
        var rng = SystemRandomNumberGenerator()
        let token = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &rng)) }.joined()
        let machine = try Self.machine(resources: resources, inputs: inputs, token: token, logs: logs)
        let scripts = try AppHost.gitScriptNames.map {
            (name: $0, source: try String(contentsOf: webRoot.appendingPathComponent($0), encoding: .utf8))
        }
        return AppHost(registry: registry, machine: machine, gitScripts: scripts,
                       model: ModelGateway(key: { key.value }), modelKey: { value in
            if let value { key.set(value.trimmingCharacters(in: .whitespacesAndNewlines)) }
            return key.value != nil
        })
    }

    private func attach(_ host: AppHost, environment: [String: String]) {
        self.host = host
        #if os(macOS)
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            host.shutdown()
        }
        #endif
        if let phase = environment["HARNESS_CANDIDATE_GATE1"].flatMap(Gate1Probe.Phase.init) {
            Thread.detachNewThread { Gate1Probe.run(phase, host: host) }
            return
        }
        if let phase = environment["HARNESS_CANDIDATE_MEASURE"].flatMap(MeasureProbe.Phase.init) {
            let bundle = Bundle.main.bundlePath
            let project = environment["HARNESS_CANDIDATE_MEASURE_PROJECT"]
            let remote = environment["HARNESS_CANDIDATE_MEASURE_REMOTE"]
            Thread.detachNewThread { MeasureProbe.run(phase, host: host, bundle: bundle, project: project, remote: remote) }
            return
        }
        let opening = Task.detached(priority: .userInitiated) {
            var failed = Set<String>()
            let ids = try host.openInitialWorkspace(only: environment["HARNESS_CANDIDATE_OPEN"]) { failed.insert($0) }
            return WorkspaceLaunch(remaining: ids, failed: failed)
        }
        // Restore waits for the initial workspace. The host can also open a
        // pending project's files on demand before the background walk reaches it.
        let page = WebHost(host: host, webRoot: Bundle.main.resourceURL!.appendingPathComponent("Web"),
                           logs: root.appendingPathComponent("logs"), opening: opening)
        web = page
        page.onEvent = { [weak self] in self?.webEvent($0) }
        #if os(iOS)
        page.onKeyboardLayout = { [weak self] in self?.keyboardLayout = $0 }
        page.onEditorFocus = { [weak self] in self?.update(\.webEditorFocused, $0) }
        page.onWorkbenchDraft = { [weak self] session, text in
            self?.composer.record(session: session, text: text)
        }
        draftObservation = composer.$recovery.map { $0?.enabled == true }
            .removeDuplicates()
            .sink { [weak page] enabled in page?.setDraftMirroring(enabled) }
        #endif
        webStarted = true
        startup.mark(.web)
        page.start { [weak self] in self?.webFailure = $0 }
        Task.detached(priority: .background) { host.registry.discardInterruptedBackups() }
        Task {
            do {
                let launch = try await opening.value
                let remaining = launch.remaining
                failedProjects = launch.failed
                if launch.failed.isEmpty && unreadableProjectCount == 0 { startup.mark(.projects) }
                preferredProject = host.registry.preferredLinux
                openingProjects = Set(remaining)
                workspacesReady = true
                refresh()
                if remaining.isEmpty || requestedAllProjects || webFailure != nil {
                    openRemaining(remaining[...])
                } else {
                    waitingForEditor = remaining
                    // A plugin or settings tab may never mount an editor.
                    // Bound the pause even if WebKit fails during launch.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak model = self] in
                        model?.resumeProjectOpening()
                    }
                }
                timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak model = self] _ in
                    MainActor.assumeIsolated { model?.refresh() }
                }
            } catch {
                failure = (error as? AppError)?.code ?? "WORKSPACE_OPEN_FAILED"
            }
        }
    }

    func inputMounted() { startup.mark(.input) }

    private func webEvent(_ event: String) {
        switch event {
        case "installed":
            startup.mark(.worker)
            // A restored plugin/settings tab can be perfectly usable with no composer at all.
            readyFallback?.cancel()
            readyFallback = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(4)) }
                catch { return }
                guard let self, !workbenchReady, webFailure == nil else { return }
                workbenchReady = true
            }
        case "workbench-ready":
            readyFallback?.cancel()
            startup.mark(.workbench)
            webFailure = nil
            workbenchReady = true
            resumeProjectOpening()
        case "webcontent-terminated":
            readyFallback?.cancel()
            webFailure = nil
            workbenchReady = false
        case "worker-error", "connect-failed", "page-failed":
            readyFallback?.cancel()
            webFailure = event
            workbenchReady = false
            resumeProjectOpening()
        default: break
        }
    }

    func reloadPage() {
        readyFallback?.cancel()
        webFailure = nil
        workbenchReady = false
        web?.reload { [weak self] in self?.webFailure = $0 }
    }

    /// Homebrew QEMU as a child process on macOS; on iPad the bundled QEMU framework inside this process,
    /// which ends with it.
    nonisolated private static func machine(resources: URL, inputs: URL, token: String, logs: URL) throws -> GuestMachine {
        #if os(macOS)
        return try QemuMachine(.init(inputs: inputs.path, token: token, logs: logs.path))
        #else
        guard let frameworks = Bundle.main.privateFrameworksURL else { throw AppError("VM_EXECUTOR_MISSING") }
        let library = frameworks.appendingPathComponent("qemu-aarch64-softmmu.framework/qemu-aarch64-softmmu")
        return try EmbeddedMachine(.init(inputs: inputs.path, firmware: resources.appendingPathComponent("qemu").path,
                                         token: token, logs: logs.path),
                                   engine: EmbeddedMachine.library(at: library.path))
        #endif
    }

    /// Only after the user confirmed: whatever the lost writer left in the workspace is kept as is.
    func releaseWriter(_ id: String) {
        failure = nil
        call(["operation": "writer-release", "id": id]) { [weak self] reply in
            if let status = reply["status"] as? String, status != "RELEASED" { self?.failure = status }
            self?.refresh()
        }
    }

    func createWorkspace(_ name: String, completion: @escaping @MainActor (Result<String, AppError>) -> Void) {
        guard workspacesReady else { return completion(.failure(AppError("PROJECT_NOT_OPEN"))) }
        call(["operation": "project-create", "name": name, "pluginEnabled": true], reportFailure: false) { result in
            guard let created = result["project"] as? [String: Any], let id = created["id"] as? String else {
                return completion(.failure(AppError(result["error"] as? String ?? "PROJECT_REFUSED")))
            }
            self.openWorkspace(id, completion: completion)
        }
    }

    /// Prioritize the selected project and first editable frame. Entering
    /// Files or Status requests the other stores immediately.
    func resumeProjectOpening() {
        requestedAllProjects = true
        guard !waitingForEditor.isEmpty else { return }
        let ids = waitingForEditor
        waitingForEditor = []
        openRemaining(ids[...])
    }

    private func openRemaining(_ ids: ArraySlice<String>) {
        guard let id = ids.first else {
            if failedProjects.isEmpty && unreadableProjectCount == 0 { startup.mark(.allProjects) }
            return
        }
        openWorkspace(id, on: recoveryQueue) { [weak self] result in
            guard let self else { return }
            finishedOpening(id, result)
            openRemaining(ids.dropFirst())
        }
    }

    private func finishedOpening(_ id: String, _ result: Result<String, AppError>) {
        openingProjects.remove(id)
        if case .failure = result, !projects.contains(where: { $0.id == id && $0.open }) {
            failedProjects.insert(id)
        }
    }

    func retryWorkspace(_ id: String) {
        guard failedProjects.remove(id) != nil else { return }
        openingProjects.insert(id)
        openWorkspace(id) { [weak self] result in self?.finishedOpening(id, result) }
    }

    func openWorkspace(_ id: String, on queue: DispatchQueue? = nil,
                       completion: @escaping @MainActor (Result<String, AppError>) -> Void) {
        guard workspacesReady else { return completion(.failure(AppError("PROJECT_NOT_OPEN"))) }
        call(["operation": "project-open", "id": id], reportFailure: false, on: queue) { reply in
            guard let project = reply["project"] as? [String: Any], let row = ProjectRow(project), row.open else {
                return completion(.failure(AppError(reply["error"] as? String ?? "PROJECT_NOT_OPEN")))
            }
            self.failedProjects.remove(id)
            self.startup.mark(.projects)
            if let index = self.projects.firstIndex(where: { $0.id == id }) {
                self.projects[index] = row
            } else {
                self.projects.append(row)
            }
            self.web?.projectOpened(project)
            if queue == nil { self.refresh() }
            completion(.success(id))
        }
    }

    var linuxChoices: [ProjectRow] { projects.filter { $0.open && $0.pluginEnabled } }

    func preferLinux(_ project: String?) {
        guard let host, workspacesReady, !savingPreference, project != preferredProject else { return }
        if let project, !linuxChoices.contains(where: { $0.id == project }) { return }
        savingPreference = true
        Task {
            defer { savingPreference = false }
            do {
                try await Task.detached(priority: .userInitiated) { try host.registry.preferLinux(project) }.value
                preferredProject = project
            } catch {
                failure = (error as? AppError)?.code ?? "PREFERENCE_SAVE_FAILED"
            }
        }
    }

    func saveSession() {
        #if os(iOS)
        composer.flush()
        #endif
        web?.saveSession()
    }

    /// Lists the guest's listening ports; only the bound, ready project has any.
    func scanPreviewPorts() {
        call(["operation": "preview-ports"]) { [weak self] reply in
            let entries = reply["ports"] as? [[String: Any]] ?? []
            self?.previewPorts = entries.compactMap { $0["port"] as? Int }
        }
    }

    func openPreview(port: Int) {
        failure = nil
        call(["operation": "preview-open", "port": port]) { [weak self] reply in
            if let url = (reply["url"] as? String).flatMap(URL.init(string:)) { self?.previewURL = url }
        }
    }

    /// Closing the panel only clears the forward; the dev server keeps running.
    func closePreview() {
        previewURL = nil
        call(["operation": "preview-close"]) { _ in }
    }

    // Called only by the UI's explicit fresh-start confirmation.
    func freshSession() {
        call(["operation": "session-fresh"]) { [weak self] reply in
            guard reply["fresh"] as? Bool == true else { return }
            self?.reloadPage()
            self?.refresh()
        }
    }

    private var refreshing = false
    func refresh() {
        guard host != nil, !refreshing else { return }
        refreshing = true
        call(["operation": "status"]) { [weak self] reply in
            guard let self else { return }
            refreshing = false
            let rows = (reply["projects"] as? [[String: Any]] ?? []).compactMap(ProjectRow.init)
            if rows != projects {
                projects = rows
                if rows.contains(where: \.open) { startup.mark(.projects) }
                if !failedProjects.isEmpty { failedProjects.subtract(rows.filter(\.open).map(\.id)) }
            }
            let session = reply["session"] as? [String: Any]
            update(\.sessionPhase, session?["phase"] as? String ?? "NOT_STARTED")
            update(\.sessionDiagnosis, session?["diagnosis"] as? String)
            update(\.sessionFailure, session?["failure"] as? String)
            update(\.sessionSavedAt, (session?["savedAt"] as? Double).map(Date.init(timeIntervalSince1970:)))
            update(\.linux, reply["linux"] as? String ?? "…")
            update(\.boundProject, reply["boundProject"] as? String)
            let record = reply["diagnostic"] as? [String: Any]
            update(\.diagnostic, record.map { "\($0["code"] as? String ?? "?") · \($0["stage"] as? String ?? "?")" })
        }
    }

    private func update<T: Equatable>(_ path: ReferenceWritableKeyPath<AppModel, T>, _ value: T) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    private func call(_ body: [String: Any], reportFailure: Bool = true, on queue: DispatchQueue? = nil,
                      _ done: @escaping @MainActor ([String: Any]) -> Void) {
        guard let host else { return }
        nonisolated(unsafe) let request = body
        (queue ?? background).async {
            nonisolated(unsafe) let reply = host.handle(request)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if reportFailure, let code = reply["error"] as? String { self.failure = code }
                    done(reply)
                }
            }
        }
    }
}
