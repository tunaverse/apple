import Foundation

/// The environment a terminal would give Tuna. An app opened from the Dock gets none of what the user's shell sets, such as PATH.
enum ShellEnvironment {
    private static let mark = "--tuna-environment--"

    static func resolve(shell: String = loginShell, timeout: Duration = .seconds(10)) async -> [String: String] {
        let own = ProcessInfo.processInfo.environment
        let command = "printf '%s' '\(mark)'; /usr/bin/env -0; printf '%s' '\(mark)'"
        guard let output = await run(shell, ["-l", "-i", "-c", command], environment: own, timeout: timeout),
              let found = parse(output) else { return own }
        return found
    }

    static func parse(_ output: Data) -> [String: String]? {
        let mark = Data(mark.utf8)
        guard let start = output.range(of: mark), let end = output.range(of: mark, in: start.upperBound..<output.endIndex) else { return nil }
        var found: [String: String] = [:]
        for entry in output[start.upperBound..<end.lowerBound].split(separator: 0) {
            let text = String(decoding: entry, as: UTF8.self)
            guard let equals = text.firstIndex(of: "=") else { continue }
            found[String(text[..<equals])] = String(text[text.index(after: equals)...])
        }
        for name in ["SHLVL", "PWD", "OLDPWD", "_", "TUNA_SOCKET"] { found[name] = nil }
        return found
    }

    static var loginShell: String {
        guard let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell else { return "/bin/zsh" }
        return String(cString: shell)
    }
}

/// What a program wrote to standard output, or nil when it failed or did not end in time.
@concurrent
func run(_ program: String, _ arguments: [String], environment: [String: String], timeout: Duration) async -> Data? {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(filePath: program)
    process.arguments = arguments
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return nil }
    let limit = Task {
        try await Task.sleep(for: timeout)
        process.terminate()
        // A program the shell left behind can hold the pipe open.
        try output.fileHandleForReading.close()
    }
    defer { limit.cancel() }
    var data = Data()
    while let piece = try? output.fileHandleForReading.read(upToCount: 65536), !piece.isEmpty { data.append(piece) }
    process.waitUntilExit()
    return process.terminationStatus == 0 ? data : nil
}
