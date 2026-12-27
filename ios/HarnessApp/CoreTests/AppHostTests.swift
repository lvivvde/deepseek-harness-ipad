import Foundation
import CryptoKit
import XCTest
import HarnessCore
import HarnessHost
import LinuxPlugin
import NativeWorkspace

/// The App's single native authority, seen through the operations the Worker bridge sends.
/// Linux runs on a fake machine whose guest reads the 9P share it was booted with.
final class AppHostTests: XCTestCase {
    final class FakeMachine: GuestMachine, GuestRPC, @unchecked Sendable {
        let lock = NSLock()
        var share: String?
        var boots = 0, stops = 0
        var executed: [[String: Any]] = []
        /// What the mount check reads; nil reads the real sentinel through the share.
        var mountCheckAnswer: String?
        var exitOnStop = true
        /// Open guest terminals and the fence a run line leased to one of them.
        var terminals = Set<String>()
        var terminalFence: Int?
        var onExit: ((Int32?) -> Void)?
        var beforeTerminalOpen: (() -> Void)?
        var beforeTerminalClose: (() -> Void)?
        private var ended = false

        var rpc: GuestRPC { self }
        var exited: Bool { lock.lock(); defer { lock.unlock() }; return ended }

        func boot(workspace: String) throws {
            lock.lock(); defer { lock.unlock() }
            boots += 1; share = workspace
        }

        func stop() {
            lock.lock(); stops += 1; let first = !ended; ended = true; lock.unlock()
            if first && exitOnStop { onExit?(9) }
        }

        func call(_ route: String, _ body: [String: Any]?) throws -> [String: Any] {
            if route == "/terminal/open" { beforeTerminalOpen?() }
            if route == "/terminal/close" { beforeTerminalClose?() }
            lock.lock(); defer { lock.unlock() }
            guard let share, !ended else { throw GuestRPCError.unreachable("down") }
            let identity = (try? String(contentsOfFile: share + "/.plan500-identity", encoding: .utf8)) ?? ""
            switch route {
            case "/ready":
                return ["protocol": 1, "projectId": identity, "mount": "9p", "workspaceReadOnly": true, "cgroupKill": true]
            case "/bind": return ["bound": true]
            case "/execute":
                let request = body ?? [:]
                executed.append(request)
                guard request["projectId"] as? String == identity else { throw GuestRPCError.refused("PROJECT_REFUSED") }
                let argv = request["argv"] as? [String] ?? []
                if argv.last == "cat /workspace/.dsh-mount-check" {
                    let text = mountCheckAnswer ?? ((try? String(contentsOfFile: share + "/.dsh-mount-check", encoding: .utf8)) ?? "")
                    return ["code": 0, "stdout": text, "stderr": "", "writerQuiescent": true]
                }
                return ["code": 0, "stdout": "ran " + (argv.last ?? ""), "stderr": "", "writerQuiescent": !(argv.last ?? "").hasPrefix("detach"),
                        "joined": request["join"] != nil]
            case "/revoke": return ["revoked": true]
            case "/terminal/open":
                let request = body ?? [:]
                guard request["projectId"] as? String == identity, request["cwd"] as? String == "/workspace/src" else { throw GuestRPCError.refused("CWD_REFUSED") }
                terminals.insert(request["id"] as? String ?? "")
                return ["pid": 42]
            case "/terminal/write":
                guard terminals.contains(body?["id"] as? String ?? "") else { throw GuestRPCError.refused("TERMINAL_NOT_FOUND") }
                if let lease = body?["lease"] as? [String: Any] { terminalFence = lease["fence"] as? Int }
                return ["written": 1, "leased": terminalFence != nil]
            case "/terminal/read":
                guard terminals.contains(body?["id"] as? String ?? "") else { throw GuestRPCError.refused("TERMINAL_NOT_FOUND") }
                return ["data": Data("$ ".utf8).base64EncodedString(), "next": 2, "dropped": 0, "exited": NSNull(),
                        "activity": ["state": "idle", "revision": 3], "leased": terminalFence != nil, "releasable": terminalFence != nil]
            case "/terminal/unlease":
                terminalFence = nil
                return ["writerQuiescent": true]
            case "/terminal/close":
                let fence = terminalFence
                terminals.remove(body?["id"] as? String ?? ""); terminalFence = nil
                return ["closed": true, "releasedFence": fence as Any? ?? NSNull()]
            default: return [:]
            }
        }
    }

    var root = ""
    var machine: FakeMachine!

    override func setUpWithError() throws {
        root = try realpath(NSTemporaryDirectory()) + "/app-host-" + UUID().uuidString
        machine = FakeMachine()
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: root) }

    func realpath(_ path: String) throws -> String {
        guard let resolved = Darwin.realpath(path, nil) else { throw AppError("REALPATH") }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    func host() throws -> AppHost {
        try AppHost(registry: ProjectRegistry(root: root), machine: machine, availability: .available,
                          gitScripts: Self.gitScripts(), pollInterval: 0.01)
    }

    func testCancelledConnectionCheckReportsNoNetworkTimingsOrLinuxStartup() async throws {
        let app = try host()
        let check = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await app.checkPublicWeb()
        }.value
        XCTAssertEqual(check.outcome, .failed(.cancelled))
        XCTAssertNil(check.dnsMS)
        XCTAssertNil(check.connectionMS)
        XCTAssertNil(check.tlsMS)
        XCTAssertNil(check.firstByteMS)
        XCTAssertEqual(machine.boots, 0)
    }

    func testWebFetchReadsPublicProjectWithoutOpeningLinuxOrConfiguringAModel() throws {
        guard ProcessInfo.processInfo.environment["HARNESS_LIVE_WEB_FETCH"] == "1" else {
            throw XCTSkip("Set HARNESS_LIVE_WEB_FETCH=1 to fetch a public GitHub reference")
        }
        let app = try host()
        let dns = app.handle(["operation": "web-lookup", "hostname": "api.github.com"])
        let answers = try XCTUnwrap(dns["addresses"] as? [[String: Any]], dns["error"] as? String ?? "")
        let url = "https://api.github.com/repos/lvivvde/deepseek-harness-ipad/git/ref/heads/main"
        let response = app.handle(["operation": "web-get", "id": "web-test", "url": url, "addresses": answers,
                                   "userAgent": "deepseek-harness/0.0.1"])
        XCTAssertEqual(response["status"] as? Int, 200, response["error"] as? String ?? "")
        let bytes = try XCTUnwrap(Data(base64Encoded: response["data"] as? String ?? "invalid"))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(json["ref"] as? String, "refs/heads/main")
        XCTAssertEqual((json["object"] as? [String: String])?["sha"]?.count, 40)
        XCTAssertEqual(machine.boots, 0)
    }

    func testWebFetchRejectsNonPublicAndMalformedDestinationsBeforeConnecting() throws {
        let app = try host()
        let shared: [String: Any] = ["operation": "web-get", "id": "web-test", "url": "https://example.com/",
                                     "userAgent": "deepseek-harness/0.0.1"]
        for entry in ["127.0.0.1", "192.168.1.5", "198.18.1.2", "::1", "fd00::1234", "fe80::a%en0",
                      "64:ff9b::c0a8:105", "not-an-address"] {
            var request = shared
            request["addresses"] = [["address": "93.184.216.34", "family": 4],
                                    ["address": entry, "family": entry.contains(":") ? 6 : 4]]
            XCTAssertEqual(app.handle(request)["error"] as? String, "WEB_BLOCKED_URL", entry)
        }
        for name in ["localhost", "device.local", ".example.com", "example..com", "example.com\0.invalid"] {
            let reply = app.handle(["operation": "web-lookup", "hostname": name])
            XCTAssertEqual(reply["error"] as? String, "WEB_BLOCKED_URL", name)
        }
        XCTAssertEqual(machine.boots, 0)
    }

    static func gitScripts() throws -> [(name: String, source: String)] {
        let web = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../runtime/native-git").standardized
        return try AppHost.gitScriptNames.map { ($0, try String(contentsOf: web.appendingPathComponent($0), encoding: .utf8)) }
    }

    func open(_ host: AppHost, _ name: String, plugin: Bool) -> [String: Any] {
        let created = host.handle(["operation": "project-create", "name": name, "pluginEnabled": plugin])
        let id = (created["project"] as? [String: Any])?["id"] as? String ?? ""
        return host.handle(["operation": "project-open", "id": id])
    }

    func id(_ opened: [String: Any]) -> String { (opened["project"] as? [String: Any])?["id"] as? String ?? "" }

    func execute(_ host: AppHost, _ id: String, cwd: String, _ command: String = "pwd", trigger: String = "shell") -> [String: Any] {
        host.handle(["operation": "execute", "operationId": id, "command": command, "cwd": cwd, "timeoutMs": 5000, "trigger": trigger])
    }

    func testPreferredWorkspaceSurvivesRelaunchWithoutRebindingLiveCommands() throws {
        let first = try host()
        let alpha = try first.registry.create(name: "Alpha", pluginEnabled: true)
        let beta = try first.registry.create(name: "Beta", pluginEnabled: true)
        let native = try first.registry.create(name: "Native", pluginEnabled: false)
        try first.openWorkspaces()
        XCTAssertEqual(first.handle(["operation": "status"])["boundProject"] as? String, alpha.id)
        try first.registry.preferLinux(beta.id)
        XCTAssertThrowsError(try first.registry.preferLinux(native.id))
        XCTAssertThrowsError(try first.registry.preferLinux("../missing"))
        XCTAssertEqual(first.handle(["operation": "status"])["boundProject"] as? String, alpha.id)
        first.shutdown()
        machine = FakeMachine()
        let second = try host()
        defer { second.shutdown() }
        try second.openWorkspaces()
        XCTAssertEqual(second.registry.preferredLinux, beta.id)
        XCTAssertEqual(second.handle(["operation": "status"])["boundProject"] as? String, beta.id)
        XCTAssertNoThrow(try second.documents(for: alpha.id))
        XCTAssertNoThrow(try second.documents(for: native.id))
        try second.registry.preferLinux(nil)
        XCTAssertNil(try ProjectRegistry(root: root).preferredLinux)
    }

    func testUnavailablePreferenceDoesNotHideOtherWorkspacesOrChangeTheSavedChoice() throws {
        let app = try host()
        defer { app.shutdown() }
        let healthy = try app.registry.create(name: "Alpha", pluginEnabled: true)
        let broken = try app.registry.create(name: "Preferred", pluginEnabled: true)
        let later = try app.registry.create(name: "Zulu", pluginEnabled: false)
        try app.registry.preferLinux(broken.id)
        let state = URL(fileURLWithPath: app.registry.state(broken))
        try FileManager.default.moveItem(at: state, to: state.appendingPathExtension("old"))
        let placeholder = Data("unreadable state".utf8)
        try placeholder.write(to: state, options: .withoutOverwriting)
        XCTAssertThrowsError(try app.openWorkspaces())
        var failures: [String] = []
        XCTAssertEqual(try app.openInitialWorkspace(only: broken.name) { failures.append($0) }, [])
        XCTAssertEqual(failures, [broken.id])
        XCTAssertNil(app.handle(["operation": "projects"])["initialMount"] as? String)
        XCTAssertThrowsError(try app.documents(for: healthy.id))
        failures.removeAll()
        XCTAssertEqual(try app.openInitialWorkspace { failures.append($0) }, [later.id])
        XCTAssertEqual(failures, [broken.id])
        XCTAssertEqual(app.handle(["operation": "projects"])["initialMount"] as? String, healthy.mount)
        XCTAssertNoThrow(try app.documents(for: healthy.id))
        XCTAssertThrowsError(try app.documents(for: broken.id))
        XCTAssertEqual(app.handle(["operation": "status"])["boundProject"] as? String, healthy.id)
        XCTAssertEqual(try ProjectRegistry(root: root).preferredLinux, broken.id)
        XCTAssertEqual(try Data(contentsOf: state), placeholder)
    }

    func testLaunchOpensThePreferredProjectFirstAndKeepsOtherProjectsDiscoverable() throws {
        let app = try host()
        defer { app.shutdown() }
        let alpha = try app.registry.create(name: "Alpha", pluginEnabled: true)
        let beta = try app.registry.create(name: "Beta", pluginEnabled: true)
        let gamma = try app.registry.create(name: "Gamma", pluginEnabled: false)
        try app.registry.preferLinux(beta.id)
        let remaining = try app.openInitialWorkspace()
        XCTAssertEqual(remaining, [alpha.id, gamma.id])
        let launch = app.handle(["operation": "projects"])
        XCTAssertEqual(launch["initialMount"] as? String, beta.mount)
        let rows = try XCTUnwrap(launch["projects"] as? [[String: Any]])
        XCTAssertEqual(rows.compactMap { $0["name"] as? String }, ["Alpha", "Beta", "Gamma"])
        XCTAssertEqual(rows.compactMap { $0["open"] as? Bool }, [false, true, false])
        XCTAssertEqual(app.handle(["operation": "status"])["boundProject"] as? String, beta.id)
        let active = try app.documents(for: beta.id)
        _ = try active.create("notes.md", text: "selected")
        for id in remaining {
            let reply = app.handle(["operation": "project-open", "id": id])
            XCTAssertEqual((reply["project"] as? [String: Any])?["open"] as? Bool, true)
        }
        XCTAssertEqual(try active.read("notes.md").text, "selected")
        XCTAssertTrue(try app.documents(for: alpha.id).list().isEmpty)
        XCTAssertTrue(try app.documents(for: gamma.id).list().isEmpty)
        XCTAssertEqual(app.handle(["operation": "projects"])["initialMount"] as? String, beta.mount)
        XCTAssertEqual(app.handle(["operation": "status"])["boundProject"] as? String, beta.id)
    }

    func testRestoredWorkerCanReadAPendingProjectWithoutOpeningAnExcludedOne() throws {
        let app = try host()
        defer { app.shutdown() }
        let first = try app.registry.create(name: "First", pluginEnabled: false)
        let second = try app.registry.create(name: "Second", pluginEnabled: false)
        let third = try app.registry.create(name: "Second copy", pluginEnabled: false)
        let bytes = Data("restored session".utf8)
        try bytes.write(to: URL(fileURLWithPath: app.registry.workspace(second) + "/note"))
        let request: [String: Any] = ["operation": "path", "method": "readFile", "args": ["path": second.mount + "/note"]]
        XCTAssertEqual(try app.openInitialWorkspace(only: first.name), [])
        XCTAssertNil(app.handle(request)["value"])
        XCTAssertEqual(try app.openInitialWorkspace(), [second.id, third.id])
        let outside = execute(app, "outside", cwd: second.mount + "2/nested")
        XCTAssertEqual(outside["reason"] as? String, "CWD_REFUSED")
        XCTAssertThrowsError(try app.documents(for: second.id))
        XCTAssertEqual(app.handle(request)["value"] as? String, bytes.base64EncodedString())
        XCTAssertEqual(try app.documents(for: second.id).read("note").text, "restored session")
        XCTAssertThrowsError(try app.documents(for: third.id))
        let later = try app.registry.create(name: "Later", pluginEnabled: false)
        XCTAssertNil(app.handle(["operation": "fs", "method": "list", "args": ["path": later.mount]])["value"])
        XCTAssertThrowsError(try app.documents(for: later.id))
        XCTAssertEqual(machine.boots, 0)
    }

    func testLaunchOpensNativeProjectsOnceWithoutWaitingForLinuxOrCompilingGit() throws {
        let host = try AppHost(registry: ProjectRegistry(root: root), machine: machine, availability: .available,
                               gitScripts: [("broken.js", "not () valid javascript")], pollInterval: 0.01)
        defer { host.shutdown() }
        try host.openWorkspaces()
        try host.openWorkspaces()
        let projects = try XCTUnwrap(host.handle(["operation": "projects"])["projects"] as? [[String: Any]])
        XCTAssertEqual(projects.count, 1)
        XCTAssertEqual(projects.first?["name"] as? String, "默认工作区")
        XCTAssertEqual(projects.first?["pluginEnabled"] as? Bool, true)
        XCTAssertEqual(projects.first?["open"] as? Bool, true)
        let path = try XCTUnwrap(projects.first?["mount"] as? String)
        let listing = host.handle(["operation": "fs", "method": "list", "args": ["path": path]])
        XCTAssertNotNil(listing["value"] as? [[String: Any]])
        let git = host.handle(["operation": "spawn", "args": ["tool": "git", "argv": ["git", "status"], "cwd": path]])
        XCTAssertEqual((git["failure"] as? [String: Any])?["code"] as? String, "ENOEXEC")
    }

    func testFilesImportPreviewsOnlyBoundedPlainTextAndNeverOverwritesTheDestination() throws {
        let host = try host()
        let workspace = try host.documents(for: id(open(host, "import", plugin: false)))
        let url = URL(fileURLWithPath: root).appendingPathComponent("试用.md")
        let original = "import { read } from 'fs'\r\n// 你好\n"
        try Data(original.utf8).write(to: url)
        let preview = try ProjectDocuments.importText(from: url)
        XCTAssertEqual(Data(preview.utf8), Data(original.utf8))
        XCTAssertTrue(try workspace.list().isEmpty)
        _ = try workspace.create(url.lastPathComponent, text: "existing")
        XCTAssertThrowsError(try workspace.create(url.lastPathComponent, text: preview))
        XCTAssertEqual(try workspace.read(url.lastPathComponent).text, "existing")
        let link = url.deletingLastPathComponent().appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        XCTAssertThrowsError(try ProjectDocuments.importText(from: link))
        for value in [Data([0]), Data([0xff]), Data(repeating: 65, count: ProjectDocuments.limit + 1)] {
            try value.write(to: url)
            XCTAssertThrowsError(try ProjectDocuments.importText(from: url))
        }
        try Data().write(to: url)
        XCTAssertEqual(try ProjectDocuments.importText(from: url), "")
        XCTAssertThrowsError(try ProjectDocuments.importText(from: url.deletingLastPathComponent()))
    }

    func testNativeEditorSharesVersionsWithOfficialToolsAndRestoresAfterRestart() throws {
        let host = try host()
        let opened = open(host, "测试文档", plugin: false)
        let projectID = id(opened)
        let files = try host.documents(for: projectID)
        let original = try files.create("说明.md", text: "第一行\r\n第二行\n")
        XCTAssertEqual(try files.list().map(\.name), ["说明.md"])
        XCTAssertEqual(try files.read(original.path).text, "第一行\r\n第二行\n")
        let updated = try files.save(original, text: "# 已保存 🐳\n")
        let path = "/dsh/workspace/测试文档/说明.md"
        let request: [String: Any] = ["operation": "fs", "method": "read", "args": ["path": path, "limit": 4096]]
        let reply = try XCTUnwrap(host.handle(request)["value"] as? [String: Any])
        XCTAssertEqual(reply["data"] as? String, Data(updated.text.utf8).base64EncodedString())
        _ = host.handle(["operation": "fs", "method": "write",
                         "args": ["path": path, "data": Data("来自工作台".utf8).base64EncodedString()]])
        XCTAssertThrowsError(try files.save(updated, text: "过期内容")) { XCTAssertEqual(($0 as? AppError)?.code, "FS_STALE_VERSION") }
        XCTAssertThrowsError(try files.create("说明.md", text: "已存在"))
        let reopened = try self.host()
        try reopened.openWorkspaces()
        XCTAssertEqual(try reopened.documents(for: projectID).read("说明.md").text, "来自工作台")
        XCTAssertEqual(machine.boots, 0)
    }

    func testNativeEditorRejectsNonTextShortcutsAndWritesAcrossProjects() throws {
        let host = try host()
        let id1 = id(open(host, "one", plugin: false))
        let files = try host.documents(for: id1)
        let other = try host.documents(for: id(open(host, "two", plugin: false)))
        let file = try files.create("one.txt", text: "safe")
        let project = try XCTUnwrap(host.registry.project(id1))
        let root = URL(fileURLWithPath: host.registry.workspace(project))
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("alias").path,
                                                  withDestinationPath: "one.txt")
        try Data([0, 1, 255]).write(to: root.appendingPathComponent("binary"))
        XCTAssertEqual(try files.list().first { $0.name == "alias" }?.kind, .other)
        XCTAssertThrowsError(try files.read("alias"))
        XCTAssertThrowsError(try files.read("binary")) { XCTAssertEqual(($0 as? AppError)?.code, "TEXT_ONLY") }
        XCTAssertThrowsError(try files.read("../one/one.txt"))
        XCTAssertThrowsError(try files.create(".plan500-identity"))
        XCTAssertThrowsError(try files.create("too-large", text: String(repeating: "a", count: ProjectDocuments.limit + 1)))
        XCTAssertThrowsError(try other.save(file, text: "no"))
        XCTAssertEqual(try files.read("one.txt").text, "safe")
    }

    func testPluginPackagesAreStoredOnlyUnderTheirIntegrityAndPrunedToTheLock() throws {
        let host = try host()
        let tarball = Data("package bytes".utf8), other = Data("other bytes".utf8)
        let integrity = { (data: Data) in "sha512-" + Data(SHA512.hash(data: data)).base64EncodedString() }
        let put = { (data: Data, claimed: String) in
            host.handle(["operation": "package-put", "integrity": claimed, "base64": data.base64EncodedString()])
        }
        XCTAssertEqual(put(tarball, integrity(other))["error"] as? String, "PACKAGE_INTEGRITY")
        XCTAssertEqual(put(tarball, "sha1-abc")["error"] as? String, "PACKAGE_REFUSED")
        XCTAssertEqual(put(tarball, integrity(tarball))["stored"] as? Bool, true)
        XCTAssertEqual(put(other, integrity(other))["stored"] as? Bool, true)
        XCTAssertEqual(host.handle(["operation": "package-get", "integrity": integrity(tarball)])["base64"] as? String, tarball.base64EncodedString())
        XCTAssertEqual(host.handle(["operation": "package-keep", "integrities": [integrity(other)]])["removed"] as? Int, 1)
        XCTAssertEqual(host.handle(["operation": "package-get", "integrity": integrity(tarball)])["error"] as? String, "PACKAGE_MISSING")
        // A stored file that no longer matches its name is never handed back.
        let stored = root + "/packages/" + SHA512.hash(data: other).map { String(format: "%02x", $0) }.joined() + ".tgz"
        try Data("damaged".utf8).write(to: URL(fileURLWithPath: stored))
        XCTAssertEqual(host.handle(["operation": "package-get", "integrity": integrity(other)])["error"] as? String, "PACKAGE_MISSING")
    }

    func testANativeProjectReadsAndWritesTheRealWorkspace() throws {
        let host = try host()
        let opened = open(host, "演示", plugin: false)
        XCTAssertEqual((opened["project"] as? [String: Any])?["phase"] as? String, "DISABLED")
        let data = Data("你好\n".utf8).base64EncodedString()
        let written = host.handle(["operation": "fs", "method": "write",
                                   "args": ["path": "/dsh/workspace/演示/a.txt", "data": data, "expected": ["kind": "createIfAbsent"]]])
        XCTAssertEqual((written["value"] as? [String: Any])?["operation"] as? String, "create", "\(written)")
        let registry = try ProjectRegistry(root: root)
        let project = try XCTUnwrap(registry.projects.first)
        XCTAssertEqual(FileManager.default.contents(atPath: registry.workspace(project) + "/a.txt"), Data("你好\n".utf8))
        let read = host.handle(["operation": "path", "method": "readFile", "args": ["path": "/dsh/workspace/演示/a.txt"]])
        XCTAssertEqual(read["value"] as? String, data)
        let search = host.handle(["operation": "spawn", "args": ["tool": "rg", "argv": ["rg", "--files"], "cwd": "/dsh/workspace/演示"]])
        let stdout = ((search["value"] as? [String: Any])?["stdout"] as? String).flatMap { Data(base64Encoded: $0) }
        XCTAssertEqual(stdout.map { String(decoding: $0, as: UTF8.self) }, "a.txt\n")
    }

    func testToolFailuresAndRefusalsKeepTheirCodes() throws {
        let host = try host()
        _ = open(host, "a", plugin: false)
        let missing = host.handle(["operation": "fs", "method": "read", "args": ["path": "/dsh/workspace/a/none"]])
        XCTAssertEqual((missing["failure"] as? [String: Any])?["code"] as? String, "FS_NOT_FOUND")
        let other = host.handle(["operation": "fs", "method": "read", "args": ["path": "/dsh/workspace/closed/x"]])
        XCTAssertEqual((other["failure"] as? [String: Any])?["code"] as? String, "FS_NOT_FOUND")
        XCTAssertEqual(host.handle(["operation": "nope"])["error"] as? String, "OPERATION_REFUSED")
        XCTAssertEqual(host.handle(["operation": "project-create", "name": "a", "pluginEnabled": false])["error"] as? String,
                       "PROJECT_NAME_TAKEN")
        XCTAssertEqual(host.handle(["operation": "project-open", "id": UUID().uuidString])["error"] as? String, "PROJECT_UNKNOWN")
    }

    func testShellOnANativeProjectIsRefusedWithoutStartingLinux() throws {
        let host = try host()
        _ = open(host, "notes", plugin: false)
        let answer = execute(host, "op-1", cwd: "/dsh/workspace/notes")
        XCTAssertEqual(answer["status"] as? String, "REFUSED")
        XCTAssertEqual(answer["reason"] as? String, LinuxPlugin.notEnabledCode)
        XCTAssertEqual(machine.boots, 0)
    }

    func testShellRunsInThePluginProjectsGuestDirectory() throws {
        let host = try host()
        let opened = open(host, "演示", plugin: true)
        let project = id(opened)
        let answer = execute(host, "op-1", cwd: "/dsh/workspace/演示/src/深", "ls")
        XCTAssertEqual(answer["status"] as? String, "COMPLETED", "\(answer)")
        XCTAssertEqual(answer["exitCode"] as? Int, 0)
        XCTAssertEqual(answer["stdout"] as? String, "ran ls")
        let request = try XCTUnwrap(machine.executed.last)
        XCTAssertEqual(request["cwd"] as? String, "/workspace/src/深")
        XCTAssertEqual(request["argv"] as? [String], ["/bin/sh", "-c", "ls"])
        XCTAssertEqual(request["projectId"] as? String, project)
        XCTAssertNotNil(request["lease"])
        XCTAssertEqual(machine.boots, 1)
        let workspace = try XCTUnwrap(machine.share)
        XCTAssertEqual(try String(contentsOfFile: workspace + "/.plan500-identity", encoding: .utf8), project)
        XCTAssertFalse(FileManager.default.fileExists(atPath: workspace + "/.dsh-mount-check"))
        XCTAssertEqual(projectEntry(host, project)?["phase"] as? String, "READY")
        // A cwd outside every open project never reaches the guest.
        let outside = execute(host, "op-2", cwd: "/dsh/home")
        XCTAssertEqual(outside["reason"] as? String, "CWD_REFUSED")
        XCTAssertEqual(machine.executed.count, 2, "the mount check and op-1 only")
    }

    func testAnUnknownWriterIsShownAndReleasedOnlyWhenAsked() throws {
        let host = try host()
        let project = id(open(host, "p", plugin: true))
        XCTAssertEqual(execute(host, "op-1", cwd: "/dsh/workspace/p", "detach sleep 9")["status"] as? String, "WRITER_UNKNOWN")
        XCTAssertEqual(projectEntry(host, project)?["writerUnknown"] as? Bool, true)
        XCTAssertEqual(execute(host, "op-2", cwd: "/dsh/workspace/p")["status"] as? String, "REFUSED", "the lease stays held")
        XCTAssertEqual(host.handle(["operation": "writer-release", "id": project])["status"] as? String, "RELEASED")
        XCTAssertEqual(projectEntry(host, project)?["writerUnknown"] as? Bool, false)
        XCTAssertEqual(execute(host, "op-3", cwd: "/dsh/workspace/p")["status"] as? String, "COMPLETED")
    }

    func testTheDeclarationShowsWhereTheAppFallsShortOfTheFormalScope() throws {
        let host = try host()
        let project = id(open(host, "p", plugin: true))
        XCTAssertEqual(execute(host, "op-1", cwd: "/dsh/workspace/p")["status"] as? String, "COMPLETED")
        XCTAssertEqual(execute(host, "op-2", cwd: "/dsh/workspace/p", trigger: "hook")["status"] as? String, "COMPLETED")
        let declaration = try XCTUnwrap(projectEntry(host, project)?["capabilities"] as? [String: Any])
        let items = Dictionary(uniqueKeysWithValues: (declaration["items"] as? [[String: Any]] ?? []).map { ($0["name"] as? String ?? "", $0) })
        XCTAssertEqual(items["shell"]?["available"] as? Bool, true)
        XCTAssertEqual(items["shell"]?["reason"] as? String, "ONE_COMMAND_AT_A_TIME")
        XCTAssertEqual(items["hook.command"]?["available"] as? Bool, true)
        XCTAssertEqual(items["hook.command"]?["reason"] as? String, "NO_OFFICIAL_CALLER")
        XCTAssertEqual(items["git.write"]?["reason"] as? String, "SHELL_ONLY")
        XCTAssertEqual(items["subprocess"]?["reason"] as? String, "BASH_C_ONLY")
        XCTAssertEqual(items["terminal"]?["path"] as? String, "linux")
        XCTAssertEqual(items["terminal"]?["available"] as? Bool, true)
        XCTAssertEqual(items["terminal"]?["reason"] as? String, "WRITE_LEASE_WHILE_BUSY")
        let workspace = try XCTUnwrap(machine.share)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: workspace + "/.plan500-identity")[.posixPermissions] as? Int, 0o644)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: workspace).filter { $0.hasPrefix(".dsh-tmp-") }, [])
    }

    func terminal(_ host: AppHost, _ operation: String, _ id: String = "t-1", _ fields: [String: Any] = [:]) -> [String: Any] {
        host.handle(fields.merging(["operation": "terminal-" + operation, "terminalId": id]) { $1 })
    }

    func testATerminalLeasesOnlyWhileALineRunsAndClosesForGood() throws {
        let host = try host()
        _ = open(host, "p", plugin: true)
        XCTAssertEqual(execute(host, "op-0", cwd: "/dsh/workspace/p")["status"] as? String, "COMPLETED")
        let opened = terminal(host, "open", "t-1", ["cwd": "/dsh/workspace/p/src", "argv": ["/bin/bash", "-i"], "cols": 80, "rows": 24,
                                                    "env": ["DSH_SESSION_ID": "s"], "terminalType": "xterm-256color"])
        XCTAssertEqual(opened["pid"] as? Int, 42)
        XCTAssertEqual(terminal(host, "write", "t-1", ["data": Data("ls".utf8).base64EncodedString()])["leased"] as? Bool, false)
        XCTAssertNil(machine.terminalFence, "typing at the prompt takes no lease")
        let ran = terminal(host, "write", "t-1", ["data": Data("\r".utf8).base64EncodedString()])
        XCTAssertEqual(ran["status"] as? String, "WRITTEN")
        XCTAssertEqual(ran["leased"] as? Bool, true)
        XCTAssertEqual(execute(host, "op-1", cwd: "/dsh/workspace/p", "make")["status"] as? String, "COMPLETED", "a model command joins the running line")
        XCTAssertEqual(machine.executed.last?["join"] as? String, "t-1")
        let read = terminal(host, "read", "t-1", ["offset": 0, "waitMs": 99_000])
        XCTAssertEqual(read["data"] as? String, Data("$ ".utf8).base64EncodedString())
        XCTAssertEqual((read["activity"] as? [String: Any])?["revision"] as? Int, 3)
        XCTAssertEqual(read["released"] as? Bool, true, "the idle prompt ends the lease")
        XCTAssertEqual(read["leased"] as? Bool, false)
        XCTAssertEqual(terminal(host, "close")["closed"] as? Bool, true)
        XCTAssertEqual(terminal(host, "read", "t-1", ["offset": 2])["error"] as? String, "TERMINAL_NOT_FOUND")
    }

    func testAWorkerResetWaitsForAnOpeningTerminalAndLeavesNoOrphan() throws {
        let host = try host()
        _ = open(host, "p", plugin: true)
        XCTAssertEqual(execute(host, "ready", cwd: "/dsh/workspace/p")["status"] as? String, "COMPLETED")
        let opening = DispatchSemaphore(value: 0), proceed = DispatchSemaphore(value: 0)
        let closeCalled = DispatchSemaphore(value: 0), openDone = DispatchSemaphore(value: 0), resetDone = DispatchSemaphore(value: 0)
        machine.beforeTerminalOpen = {
            opening.signal()
            XCTAssertEqual(proceed.wait(timeout: .now() + 5), .success)
        }
        machine.beforeTerminalClose = { closeCalled.signal() }
        DispatchQueue.global().async {
            _ = self.terminal(host, "open", "t-1", ["cwd": "/dsh/workspace/p/src", "argv": ["/bin/bash", "-i"], "cols": 80, "rows": 24])
            openDone.signal()
        }
        XCTAssertEqual(opening.wait(timeout: .now() + 5), .success)
        DispatchQueue.global().async {
            _ = host.handle(["operation": "terminals-reset"])
            resetDone.signal()
        }
        XCTAssertEqual(closeCalled.wait(timeout: .now() + 0.2), .timedOut, "cannot confirm closing before open has answered")
        proceed.signal()
        XCTAssertEqual(openDone.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(resetDone.wait(timeout: .now() + 5), .success)
        XCTAssertTrue(machine.terminals.isEmpty)
        XCTAssertEqual(terminal(host, "read", "t-1")["error"] as? String, "TERMINAL_NOT_FOUND")
    }

    func testATerminalOpensOnlyInAProjectAndANewWorkerClosesTheOldOnes() throws {
        let host = try host()
        _ = open(host, "p", plugin: true)
        let spec: [String: Any] = ["cwd": "/dsh/workspace/p/src", "argv": ["/bin/bash", "-i"], "cols": 80, "rows": 24]
        XCTAssertEqual(terminal(host, "open", "t-1", spec.merging(["cwd": "/dsh/home"]) { $1 })["error"] as? String, "CWD_REFUSED")
        XCTAssertEqual(terminal(host, "open", "../t", spec)["error"] as? String, "TERMINAL_REFUSED")
        XCTAssertEqual(terminal(host, "open", "t-1", spec.merging(["cwd": "/dsh/workspace/p"]) { $1 })["error"] as? String, "CWD_REFUSED",
                       "a guest refusal comes back with its code and forgets the terminal")
        XCTAssertNotNil(terminal(host, "open", "t-1", spec)["pid"])
        XCTAssertEqual(terminal(host, "open", "t-1", spec)["error"] as? String, "DUPLICATE_TERMINAL")
        XCTAssertNotNil(terminal(host, "open", "t-2", spec)["pid"])
        let reset = host.handle(["operation": "terminals-reset"])
        XCTAssertEqual(reset["closed"] as? Int, 2)
        XCTAssertEqual(reset["remaining"] as? [String], [])
        XCTAssertEqual(machine.terminals, [])
    }

    func testNativeCommandsRunOnceInTheirProjectAndShareCancellationWithTheWorker() throws {
        let host = try host()
        defer { host.shutdown() }
        let first = id(open(host, "first", plugin: true))
        let second = id(open(host, "second", plugin: true))
        XCTAssertThrowsError(try host.command(in: second, text: "pwd")) {
            XCTAssertEqual(($0 as? AppError)?.code, "LINUX_BOUND_TO_OTHER_PROJECT")
        }
        XCTAssertThrowsError(try host.command(in: first, text: "  \n "))
        let command = try host.command(in: first, text: "printf '工作区'")
        let result = command.run()
        XCTAssertEqual(result.output, "ran printf '工作区'")
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(command.run().refusal, "DUPLICATE_OPERATION")
        let cancelled = try host.command(in: first, text: "never-dispatched")
        cancelled.cancel()
        XCTAssertTrue(cancelled.run().cancelled)
        XCTAssertFalse(machine.executed.contains { ($0["argv"] as? [String])?.last == "never-dispatched" })
    }

    func testOnlyTheFirstPluginProjectBindsLinux() throws {
        let host = try host()
        _ = open(host, "first", plugin: true)
        XCTAssertEqual(execute(host, "op-1", cwd: "/dsh/workspace/first")["status"] as? String, "COMPLETED")
        _ = open(host, "second", plugin: true)
        let answer = execute(host, "op-2", cwd: "/dsh/workspace/second")
        XCTAssertEqual(answer["reason"] as? String, LinuxPlugin.boundToOtherProjectCode)
        XCTAssertEqual(machine.boots, 1)
    }

    func testAFailedMountCheckFailsPreparationAndStopsTheVM() throws {
        machine.mountCheckAnswer = "someone-elses-share"
        let host = try host()
        let project = id(open(host, "p", plugin: true))
        let answer = execute(host, "op-1", cwd: "/dsh/workspace/p")
        XCTAssertEqual(answer["reason"] as? String, LinuxPlugin.prepareFailedCode)
        XCTAssertEqual(machine.stops, 1)
        XCTAssertEqual(projectEntry(host, project)?["phase"] as? String, "FAILED")
        let diagnostic = host.handle(["operation": "status"])["diagnostic"] as? [String: Any]
        XCTAssertEqual(diagnostic?["code"] as? String, LinuxPlugin.prepareFailedCode)
        XCTAssertEqual(diagnostic?["cause"] as? String, MountCheck.failure, "the stop's own exit does not replace the cause")
    }

    func testAVMExitAfterReadyFailsLinuxForTheRestOfTheProcess() throws {
        let host = try host()
        let project = id(open(host, "p", plugin: true))
        XCTAssertEqual(execute(host, "op-1", cwd: "/dsh/workspace/p")["status"] as? String, "COMPLETED")
        machine.exitOnStop = false
        machine.stop()
        machine.onExit?(1)
        XCTAssertEqual(execute(host, "op-2", cwd: "/dsh/workspace/p")["reason"] as? String, LinuxPlugin.vmExitedCode)
        XCTAssertEqual(projectEntry(host, project)?["phase"] as? String, "FAILED")
    }

    func testShutdownStopsTheVMWithoutRecordingAFailure() throws {
        let host = try host()
        _ = open(host, "p", plugin: true)
        XCTAssertEqual(execute(host, "op-1", cwd: "/dsh/workspace/p")["status"] as? String, "COMPLETED")
        host.shutdown()
        XCTAssertEqual(machine.stops, 1)
        XCTAssertNil(host.handle(["operation": "status"])["diagnostic"] as? [String: Any], "quitting is not a Linux failure")
    }

    func testACancelBeforeTheCommandArrivesStopsItBeforeDispatch() throws {
        let host = try host()
        _ = open(host, "p", plugin: true)
        XCTAssertEqual(host.handle(["operation": "cancel", "operationId": "op-1"])["status"] as? String, "CANCELLED_BEFORE_DISPATCH")
        XCTAssertEqual(execute(host, "op-1", cwd: "/dsh/workspace/p")["status"] as? String, "CANCELLED_BEFORE_DISPATCH")
        let duplicate = execute(host, "op-1", cwd: "/dsh/workspace/p")
        XCTAssertEqual(duplicate["status"] as? String, "REFUSED")
        XCTAssertEqual(duplicate["reason"] as? String, "DUPLICATE_OPERATION")
        XCTAssertEqual(host.handle(["operation": "cancel", "operationId": "op-1"])["status"] as? String, "FINISHED")
        XCTAssertFalse(machine.executed.contains { $0["id"] as? String == "op-1" })
    }

    func testCaptureBaselinePrecedesChangesAndClosedProjectsStayUnopened() throws {
        let host = try host()
        let project = id(open(host, "p", plugin: false))
        let closed = (host.handle(["operation": "project-create", "name": "closed", "pluginEnabled": true])["project"] as? [String: Any])?["id"] as? String ?? ""
        let restored = host.handle(["operation": "restore"])
        let worker = try XCTUnwrap(restored["worker"] as? String)
        let capture = host.handle(["operation": "checkpoint-begin", "worker": worker, "revision": 1])
        _ = host.handle(["operation": "fs", "method": "write", "args": ["path": "/dsh/workspace/p/a", "data": "eA=="]])
        let snapshot: [String: Any] = ["formatVersion": 1, "directories": [], "files": []]
        XCTAssertEqual(host.handle(["operation": "checkpoint", "worker": worker, "revision": 1,
                                    "capture": capture["capture"]!, "snapshot": snapshot])["durable"] as? Bool, true)
        _ = host.handle(["operation": "restore"])
        let facts = projectEntry(host, project)?["recovery"] as? [String: Any]
        XCTAssertEqual(facts?["comparison"] as? String, "CHANGED")
        XCTAssertEqual(projectEntry(host, closed)?["open"] as? Bool, false)
        XCTAssertEqual(machine.boots, 0)
        let later = id(open(host, "later", plugin: false))
        XCTAssertEqual((projectEntry(host, later)?["recovery"] as? [String: Any])?["comparison"] as? String, "UNAVAILABLE")
    }

    func testHomeSavingAndFreshStartPreserveUnknownLeaseCallsAndDraftBytes() throws {
        let host = try host()
        let project = id(open(host, "p", plugin: true))
        XCTAssertEqual(execute(host, "op-unknown", cwd: "/dsh/workspace/p", "detach sleep 9")["status"] as? String, "WRITER_UNKNOWN")
        _ = host.handle(["operation": "fs", "method": "write", "args": ["path": "/dsh/workspace/p/a", "data": "AP+A"]])
        let registry = try ProjectRegistry(root: root)
        let p = try XCTUnwrap(registry.project(project))
        let draftRoot = registry.state(p) + "/drafts"
        let draftNames = try FileManager.default.contentsOfDirectory(atPath: draftRoot)
        let draftBytes = try draftNames.map { try Data(contentsOf: URL(fileURLWithPath: draftRoot + "/" + $0)) }
        XCTAssertFalse(draftBytes.isEmpty)
        let facts = projectEntry(host, project)?["recovery"] as? [String: Any]
        XCTAssertEqual(facts?["unknownCalls"] as? Int, 1)
        XCTAssertEqual(facts?["drafts"] as? Int, 1)
        let snapshot: [String: Any] = ["formatVersion": 1, "directories": [], "files": []]
        XCTAssertEqual(checkpoint(host, snapshot)["durable"] as? Bool, true)
        try Data("broken".utf8).write(to: URL(fileURLWithPath: root + "/home-current.json"))
        try Data("broken".utf8).write(to: URL(fileURLWithPath: root + "/home-previous.json"))
        XCTAssertEqual(host.handle(["operation": "restore"])["error"] as? String, "RECOVERY_BLOCKED")
        XCTAssertEqual(host.handle(["operation": "session-fresh"])["fresh"] as? Bool, true)
        XCTAssertTrue(host.handle(["operation": "restore"])["snapshot"] is NSNull)
        XCTAssertEqual(projectEntry(host, project)?["writerUnknown"] as? Bool, true)
        let after = projectEntry(host, project)?["recovery"] as? [String: Any]
        XCTAssertEqual(after?["unknownCalls"] as? Int, 1)
        XCTAssertEqual(after?["drafts"] as? Int, 1)
        XCTAssertEqual(try draftNames.map { try Data(contentsOf: URL(fileURLWithPath: draftRoot + "/" + $0)) }, draftBytes)
        XCTAssertEqual(machine.executed.filter { $0["id"] as? String == "op-unknown" }.count, 1)
    }

    func checkpoint(_ host: AppHost, _ snapshot: [String: Any]) -> [String: Any] {
        let restored = host.handle(["operation": "restore"])
        let worker = restored["worker"] as? String ?? ""
        let began = host.handle(["operation": "checkpoint-begin", "worker": worker, "revision": 1])
        return host.handle(["operation": "checkpoint", "worker": worker, "revision": 1,
                            "capture": began["capture"] as? String ?? "", "snapshot": snapshot])
    }

    func testCorruptCurrentFallsBackWithoutLosingItsEvidence() throws {
        let host = try host()
        let snapshot: [String: Any] = ["formatVersion": 1, "directories": [], "files": []]
        _ = host.handle(["operation": "restore"])
        _ = checkpoint(host, snapshot)
        _ = checkpoint(host, snapshot)
        try Data("broken".utf8).write(to: URL(fileURLWithPath: root + "/home-current.json"))
        let restored = try self.host().handle(["operation": "restore"])
        XCTAssertNotNil(restored["snapshot"] as? [String: Any])
        XCTAssertEqual(restored["diagnosis"] as? String, "CHECKPOINT_FALLBACK")
        XCTAssertTrue((try FileManager.default.contentsOfDirectory(atPath: root + "/home-quarantine")).count > 0)
    }

    func testCheckpointRejectsMissingProductionBytesBeforeWriting() throws {
        let host = try host()
        let bad: [String: Any] = ["formatVersion": 1, "directories": [],
                                  "files": [["path": "/dsh/home/a", "mode": 33188, "mtimeMs": 1, "data": "eA=="]]]
        XCTAssertEqual(host.handle(["operation": "checkpoint", "snapshot": bad])["error"] as? String, "SNAPSHOT_REFUSED")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/home-current.json"))
    }

    func testTheCheckpointHoldsOnlyTheWorkerHome() throws {
        let host = try host()
        XCTAssertTrue(host.handle(["operation": "restore"])["snapshot"] is NSNull)
        let leaking: [String: Any] = ["formatVersion": 1, "files": [["path": "/dsh/workspace/p/a.txt", "data": ""]], "directories": []]
        XCTAssertEqual(host.handle(["operation": "checkpoint", "snapshot": leaking])["error"] as? String, "HOME_ONLY_CHECKPOINT")
        let home: [String: Any] = ["formatVersion": 1, "files": [["path": "/dsh/home/.config/a", "base64": "eA==", "mode": 33188, "mtimeMs": 1]],
                                   "directories": [["path": "/dsh/home/.config", "mode": 16877, "mtimeMs": 1]]]
        XCTAssertEqual(checkpoint(host, home)["durable"] as? Bool, true)
        let restored = try self.host().handle(["operation": "restore"])["snapshot"] as? [String: Any]
        XCTAssertEqual((restored?["files"] as? [[String: Any]])?.first?["path"] as? String, "/dsh/home/.config/a")
        let attributes = try FileManager.default.attributesOfItem(atPath: root + "/home-current.json")
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testTheCheckpointNeverHoldsTheWorkerCredentials() throws {
        let host = try host()
        for path in ["/dsh/home/.credentials.yaml", "/dsh/home/.credentials.yaml.tmp"] {
            let snapshot: [String: Any] = ["formatVersion": 1, "files": [["path": path, "base64": "eA==", "mode": 33188, "mtimeMs": 1]], "directories": []]
            XCTAssertEqual(checkpoint(host, snapshot)["error"] as? String, "CREDENTIALS_NOT_CHECKPOINTED")
        }
        XCTAssertTrue(host.handle(["operation": "restore"])["snapshot"] is NSNull)
    }

    func projectEntry(_ host: AppHost, _ id: String) -> [String: Any]? {
        (host.handle(["operation": "projects"])["projects"] as? [[String: Any]])?.first { $0["id"] as? String == id }
    }
}
