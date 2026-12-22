import Foundation
import Observation

/// The Tuna of this Mac's user: found by its socket, whoever started it, and started when there is none.
@Observable
final class LocalTuna {
    enum State: Equatable {
        case unknown
        case missing
        case stopped
        case starting(String)
        case running(URL)
        case failed(String)
    }

    private(set) var state = State.unknown
    /// Open for as long as Tuna runs, so its end is seen at once. Tuna reports each connection that closes unused.
    private var link: Link?
    /// Called when Tuna has ended and has not come back.
    var onEnd: () -> Void = {}
    private var environment: [String: String]?
    private let defaults: UserDefaults

    init(environment: [String: String]? = nil, defaults: UserDefaults = .standard) {
        self.environment = environment
        self.defaults = defaults
    }

    static let log = URL.libraryDirectory.appending(path: "Logs/Tuna/tuna.log")

    /// Connects to the running Tuna, or starts one.
    func open() async {
        if case .starting = state { return }
        let environment = await shell()
        guard let program = Self.program(in: environment) else { state = .missing; return }
        let socket = Self.socket(in: environment)
        if !connect(socket) {
            state = .starting("")
            do {
                let pid = try Self.spawn(program, environment: environment)
                remember(pid)
                try await untilConnected(socket, pid: pid)
            } catch {
                state = .failed(Self.logEnd(20) ?? error.localizedDescription)
                return
            }
        }
        await findAddress(program, socket, environment)
    }

    /// Looks again without starting anything.
    func refresh() async {
        if case .starting = state { return }
        if !connect(Self.socket(in: await shell())) { state = .stopped }
    }

    /// What would be lost if Tuna ended now, as Tuna itself would ask.
    func questions() async -> [String] {
        let environment = await shell()
        guard let program = Self.program(in: environment) else { return [] }
        let code = "(for-each (lambda (ask) (let ([question (ask 'exit)]) (when question (printf \"~a\\n\" question)))) (hooks:entries ending:questions))"
        guard let output = await Self.evaluate(code, program, Self.socket(in: environment), environment) else { return [] }
        return output.split(separator: "\n").map(String.init)
    }

    var running: pid_t? { link?.pid }

    /// Whether the running Tuna is one the app, or its login agent, started.
    var isOurs: Bool {
        guard let pid = running, let started = Self.startTime(pid) else { return false }
        return defaults.integer(forKey: "tunaPID") == Int(pid) && defaults.double(forKey: "tunaStarted") == started
    }

    /// Ends Tuna as its own exit does, so it saves what it keeps.
    func stop() async {
        guard let pid = running else { state = .stopped; return }
        kill(pid, SIGTERM)
        for _ in 0..<100 where kill(pid, 0) == 0 { try? await Task.sleep(for: .milliseconds(100)) }
        state = kill(pid, 0) == 0 ? .failed("Tuna did not stop.") : .stopped
    }

    /// Becomes Tuna, for the login agent, so launchd watches Tuna itself.
    func replaceThisProcess() async -> Never {
        let environment = await shell()
        guard !connect(Self.socket(in: environment)), let program = Self.program(in: environment) else { exit(0) }
        remember(getpid())
        defaults.synchronize()
        FileManager.default.changeCurrentDirectoryPath(NSHomeDirectory())
        Self.withCStrings([program], environment.map { "\($0)=\($1)" }) { _ = execve(program, $0, $1) }
        exit(1)
    }

    private func shell() async -> [String: String] {
        if let environment { return environment }
        let found = await ShellEnvironment.resolve()
        environment = found
        return found
    }

    private func remember(_ pid: pid_t) {
        defaults.set(Int(pid), forKey: "tunaPID")
        defaults.set(Self.startTime(pid) ?? 0, forKey: "tunaStarted")
    }

    private func connect(_ socket: String) -> Bool {
        if link != nil { return true }
        link = Link(socket) { [weak self] in self?.lost(socket) }
        return link != nil
    }

    // Tuna closes its connections to restart, and is back within seconds.
    private func lost(_ socket: String) {
        link = nil
        guard case .running = state else { return }
        state = .stopped
        Task {
            for _ in 0..<50 where state == .stopped {
                if connect(socket), let environment, let program = Self.program(in: environment) { return await findAddress(program, socket, environment) }
                try? await Task.sleep(for: .milliseconds(200))
            }
            if state == .stopped { onEnd() }
        }
    }

    // The first start installs plugins, which takes minutes, so only the program's end is a failure.
    private func untilConnected(_ socket: String, pid: pid_t) async throws {
        while !connect(socket) {
            var status: Int32 = 0
            if waitpid(pid, &status, WNOHANG) != 0 { throw CocoaError(.executableLoad) }
            state = .starting(Self.logEnd(1) ?? "")
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    // The socket opens before the configuration has loaded web, and a configuration may not load it at all.
    private func findAddress(_ program: String, _ socket: String, _ environment: [String: String]) async {
        while let pid = running {
            if let output = await Self.evaluate("(web:url)", program, socket, environment),
               let url = URL(string: output.trimmingCharacters(in: CharacterSet(charactersIn: "\"\n"))), url.host() != nil {
                state = .running(url)
                return
            }
            if let started = Self.startTime(pid), Date.now.timeIntervalSince1970 - started > 600 { break }
            state = .starting(Self.logEnd(1) ?? "")
            try? await Task.sleep(for: .milliseconds(200))
        }
        state = .failed(running == nil ? Self.logEnd(20) ?? "Tuna ended." : "Tuna is running, but its web plugin gave no address.")
    }
}

/// A connection to a listening Tuna.
private final class Link {
    let pid: pid_t
    private let source: DispatchSourceRead

    init?(_ path: String, onEnd: @escaping () -> Void) {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(socket, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        // A socket file may be left from a Tuna that was killed, and then takes no connection.
        guard connected == 0, getsockopt(socket, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 else {
            close(socket)
            return nil
        }
        self.pid = pid
        source = DispatchSource.makeReadSource(fileDescriptor: socket, queue: .main)
        source.setEventHandler { [source] in
            var bytes = [UInt8](repeating: 0, count: 4096)
            if read(socket, &bytes, bytes.count) <= 0 {
                source.cancel()
                MainActor.assumeIsolated(onEnd)
            }
        }
        source.setCancelHandler { close(socket) }
        source.activate()
    }

    isolated deinit { source.cancel() }
}

extension LocalTuna {
    static func program(in environment: [String: String]) -> String? {
        let folders = (environment["PATH"] ?? "").split(separator: ":").map(String.init) + [home(environment) + "/.local/bin"]
        return folders.map { $0 + "/tuna" }.first(where: FileManager.default.isExecutableFile(atPath:))
    }

    /// Tuna names its socket by its data folder, so every start with the same data finds the same one.
    static func socket(in environment: [String: String]) -> String {
        let data = (value("XDG_DATA_HOME", environment) ?? home(environment) + "/.local/share") + "/tuna"
        let runtime = value("TUNA_TMPDIR", environment).map { $0 + "/tuna-\(getuid())" } ?? value("XDG_RUNTIME_DIR", environment) ?? "/tmp/tuna-\(getuid())"
        return "\(runtime)/tuna/server/\(key(data))"
    }

    static func key(_ path: String) -> String {
        let hash = path.utf8.reduce(0xcbf2_9ce4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        let digits = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - digits.count) + digits
    }

    private static func home(_ environment: [String: String]) -> String { value("HOME", environment) ?? NSHomeDirectory() }

    private static func value(_ name: String, _ environment: [String: String]) -> String? {
        environment[name].flatMap { $0.isEmpty ? nil : $0 }
    }

    static func startTime(_ pid: pid_t) -> Double? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let time = info.kp_proc.p_starttime
        return Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000
    }

    static func evaluate(_ code: String, _ program: String, _ socket: String, _ environment: [String: String]) async -> String? {
        await run(program, ["--remote", "--to=\(socket)", code], environment: environment, timeout: .seconds(5)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Starts Tuna in a session of its own, so it outlives the app.
    static func spawn(_ program: String, environment: [String: String]) throws -> pid_t {
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, log.path(percentEncoded: false), O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        posix_spawn_file_actions_adddup2(&actions, 1, 2)
        posix_spawn_file_actions_addchdir_np(&actions, home(environment))
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        var pid: pid_t = 0
        let error = withCStrings([program], environment.map { "\($0)=\($1)" }) { posix_spawn(&pid, program, &actions, &attributes, $0, $1) }
        guard error == 0 else { throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO) }
        return pid
    }

    private static func withCStrings<R>(_ arguments: [String], _ environment: [String],
                                        _ body: ([UnsafeMutablePointer<CChar>?], [UnsafeMutablePointer<CChar>?]) -> R) -> R {
        let arguments = arguments.map { strdup($0) } + [nil], environment = environment.map { strdup($0) } + [nil]
        defer { (arguments + environment).forEach { free($0) } }
        return body(arguments, environment)
    }

    static func logEnd(_ count: Int) -> String? {
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return nil }
        let lines = text.replacing(/\u{1b}\[[0-9;?]*[A-Za-z]/, with: "").split(whereSeparator: \.isNewline)
        return lines.isEmpty ? nil : lines.suffix(count).joined(separator: "\n").trimmingCharacters(in: .whitespaces)
    }
}
