import Darwin
import Foundation
import HarnessHost

/// The iPad VM: the QEMU library loaded into this process and run once on its own thread with
/// `GuestArguments`. The serial console and a QMP control channel are socket pairs, so nothing listens
/// on a path or port besides the agent's forward. `stop` asks QMP to quit, which ends QEMU's main loop;
/// a library-loaded QEMU cannot be restarted, so the machine never boots twice.
public final class EmbeddedMachine: GuestMachine, @unchecked Sendable {
    /// Runs QEMU with these arguments (`argv[0]` first) and returns its status once it has ended. A
    /// negative status means QEMU never ran and never took the socket descriptors it was given.
    public typealias Engine = ([String]) -> Int32

    public struct Configuration {
        /// Kernel, prepared initramfs and read-only system disk.
        public let inputs: String
        /// QEMU's data directory (`-L`).
        public let firmware: String
        public let token: String
        public let logs: String
        public init(inputs: String, firmware: String, token: String, logs: String) {
            self.inputs = inputs; self.firmware = firmware; self.token = token; self.logs = logs
        }
    }

    public let rpc: GuestRPC
    public var onExit: ((Int32?) -> Void)?
    private let configuration: Configuration
    private let engine: Engine
    private let port: UInt16
    public let previewPort: UInt16?
    private let lock = NSLock()
    private var started = false
    private var ended = false
    private var quitting = false
    /// This side of the QMP socket pair, while QEMU runs.
    private var control: Int32 = -1

    public init(_ configuration: Configuration, engine: @escaping Engine) throws {
        self.configuration = configuration; self.engine = engine
        port = try GuestArguments.freePort()
        previewPort = try GuestArguments.freePort(besides: port)
        rpc = GatedGuestRPC(port: port, token: configuration.token)
    }

    public var exited: Bool { lock.lock(); defer { lock.unlock() }; return ended }

    public func discardBootArchive() { GuestBootArchive.discard(configuration.logs) }

    public func boot(workspace: String) throws {
        lock.lock(); defer { lock.unlock() }
        guard !started else { throw AppError("VM_ALREADY_STARTED") }
        try FileManager.default.createDirectory(atPath: configuration.logs, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let initrd = try GuestBootArchive.prepare(inputs: configuration.inputs, directory: configuration.logs, token: configuration.token)
        guard let serial = Self.socketPair() else { throw AppError("VM_START_FAILED") }
        guard let qmp = Self.socketPair() else {
            close(serial.0); close(serial.1)
            throw AppError("VM_START_FAILED")
        }
        started = true
        control = qmp.0
        let drains = DispatchGroup()
        let serialLog = Self.drain(serial.0, to: configuration.logs + "/serial-private.log", drains)
        let qmpLog = Self.drain(qmp.0, to: configuration.logs + "/qmp-private.log", drains)
        let arguments = ["qemu-aarch64-softmmu", "-L", configuration.firmware]
            + GuestArguments.machine(inputs: configuration.inputs, initrd: initrd, workspace: workspace, port: port, preview: previewPort ?? 0,
                                     serial: "socket,id=serial,fd=\(serial.1)")
            + ["-chardev", "socket,id=qmp,fd=\(qmp.1)", "-mon", "chardev=qmp,mode=control"]
        let thread = Thread { [self] in
            let status = engine(arguments)
            lock.lock(); ended = true; control = -1; lock.unlock()
            // QEMU owns its ends once it runs; one that never ran leaves them here.
            if status < 0 { close(serial.1); close(qmp.1) }
            // Finish queued output before closing our sockets, without waiting for peer EOF.
            serialLog.cancel(); qmpLog.cancel()
            drains.wait()
            close(serial.0); close(qmp.0)
            onExit?(status)
        }
        thread.name = "app.qemu"
        thread.stackSize = 8 << 20
        thread.start()
    }

    public func stop() {
        lock.lock(); defer { lock.unlock() }
        guard started, !ended, !quitting else { return }
        quitting = true
        let request = #"{"execute":"qmp_capabilities"}"# + "\n" + #"{"execute":"quit"}"# + "\n"
        _ = request.withCString { write(control, $0, strlen($0)) }
    }

    private static func drain(_ fd: Int32, to path: String, _ group: DispatchGroup) -> DispatchSourceRead {
        FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
        let log = FileHandle(forWritingAtPath: path)
        let reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .utility))
        group.enter()
        reader.setEventHandler {
            if !copyPending(fd, to: log) { reader.cancel() }
        }
        reader.setCancelHandler {
            // Runs after any in-flight handler, even if the engine returned before the first event.
            _ = copyPending(fd, to: log)
            try? log?.close()
            group.leave()
        }
        reader.activate()
        return reader
    }

    /// Read one snapshot so a lingering writer cannot prolong shutdown. Probe an empty socket for EOF.
    private static func copyPending(_ fd: Int32, to log: FileHandle?) -> Bool {
        var pending: Int32 = 0
        var size = socklen_t(MemoryLayout.size(ofValue: pending))
        while getsockopt(fd, SOL_SOCKET, SO_NREAD, &pending, &size) < 0 {
            if errno != EINTR { return false }
        }
        var remaining = max(1, Int(pending))
        var buffer = [UInt8](repeating: 0, count: 8192)
        while remaining > 0 {
            let count = recv(fd, &buffer, min(buffer.count, remaining), MSG_DONTWAIT)
            if count < 0 {
                if errno == EINTR { continue }
                return errno == EAGAIN || errno == EWOULDBLOCK
            }
            if count == 0 { return false }
            try? log?.write(contentsOf: Data(buffer[..<count]))
            remaining -= count
        }
        return true
    }

    private static func socketPair() -> (Int32, Int32)? {
        var descriptors: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) == 0 else { return nil }
        var enabled: Int32 = 1
        for fd in descriptors { setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) }
        return (descriptors[0], descriptors[1])
    }

    // MARK: The QEMU library

    private static let loading = NSLock()
    private static var loaded = false

    // QEMU 10's entry points: `void qemu_init(int, char **)`, `int qemu_main_loop(void)`, `void qemu_cleanup(int)`.
    private typealias Initialize = @convention(c) (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Void
    private typealias MainLoop = @convention(c) () -> Int32
    private typealias Cleanup = @convention(c) (Int32) -> Void

    /// The engine for the bundled `qemu-aarch64-softmmu` framework. Its global state cannot be reset, so
    /// only the first call in a process runs QEMU; later calls return -3. -1: the library did not load;
    /// -2: a symbol is missing. `qemu_init` ends the whole process on arguments it rejects, as the QEMU
    /// command line does, so the arguments come only from `GuestArguments`.
    public static func library(at path: String) -> Engine {
        { arguments in
            loading.lock()
            let first = !loaded
            loaded = true
            loading.unlock()
            guard first else { return -3 }
            guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else { return -1 }
            guard let initialize = dlsym(handle, "qemu_init"), let mainLoop = dlsym(handle, "qemu_main_loop"),
                  let cleanup = dlsym(handle, "qemu_cleanup") else { dlclose(handle); return -2 }
            var argv = arguments.map { strdup($0) } + [nil]
            defer { argv.forEach { free($0) } }
            unsafeBitCast(initialize, to: Initialize.self)(Int32(arguments.count), &argv)
            let status = unsafeBitCast(mainLoop, to: MainLoop.self)()
            unsafeBitCast(cleanup, to: Cleanup.self)(status)
            // The library stays loaded: cleanup does not make its global state restartable.
            return status
        }
    }
}
