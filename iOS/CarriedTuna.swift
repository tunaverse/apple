import Engine
import Foundation
import Observation

/// The Tuna inside the app: where its files are, and its one run on a thread of this process.
@Observable
final class CarriedTuna {
    /// Folders by which Tuna finds everything it reads and writes. The home folder itself cannot be written on a phone.
    struct Folders {
        // The Files app gives the paths of files with their links resolved, and Tuna must see each file under one name.
        let home = URL(filePath: NSHomeDirectory()).resolvingSymlinksInPath().path(percentEncoded: false).trimmingSuffix("/")
        var documents: String { home + "/Documents" }
        var configuration: String { documents + "/tuna" }
        var initFile: String { configuration + "/init.ss" }
        var data: String { home + "/Library/Application Support" }
        var cache: String { home + "/Library/Caches" }
        var log: String { home + "/Library/Logs/Tuna/tuna.log" }
        var run: String { home + "/tmp/run" }
    }

    let folders = Folders()
    private static let engine = Bundle.main.resourcePath! + "/engine"
    // A socket's path may take 103 bytes, which the path of an app's folder can pass, so it is named from the folder Tuna runs in.
    static let socketFile = "../tmp/run/web.sock"

    /// Set once Tuna has ended, which nothing in the app can undo: it starts once in a process.
    private(set) var ended = false
    private var started = Date.now

    func start() throws {
        started = .now
        try prepare()
        FileManager.default.changeCurrentDirectoryPath(folders.documents)
        for (name, value) in ["HOME": folders.home, "XDG_CONFIG_HOME": folders.documents, "XDG_DATA_HOME": folders.data, "XDG_CACHE_HOME": folders.cache, "XDG_STATE_HOME": folders.data + "/state",
                              "XDG_RUNTIME_DIR": folders.run, "TUNA_WEB_SOCKET": Self.socketFile] {
            setenv(name, value, 1)
        }
        let log = open(folders.log, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        dup2(log, 1)
        dup2(log, 2)
        close(log)
        let program = Self.engine + "/tuna"
        let thread = Thread { [weak self] in
            tuna_register_converted()
            var arguments: [UnsafePointer<CChar>?] = [UnsafePointer(strdup("tuna")), nil]
            _ = tuna_run(program, 1, &arguments)
            DispatchQueue.main.async { self?.ended = true }
        }
        thread.name = "Tuna"
        thread.stackSize = 16 << 20
        // Without it the system runs Tuna's main loop on its slow cores.
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func prepare() throws {
        let files = FileManager.default
        for folder in [folders.configuration, folders.data, folders.cache, (folders.log as NSString).deletingLastPathComponent] {
            try files.createDirectory(atPath: folder, withIntermediateDirectories: true)
        }
        try files.createDirectory(atPath: folders.run, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !files.fileExists(atPath: folders.initFile) {
            try files.copyItem(at: Bundle.main.url(forResource: "init", withExtension: "ss")!, to: URL(filePath: folders.initFile))
        }
    }

    /// What Tuna itself has reported as wrong since it started: lines that begin with "! ", with the indented ones after each.
    var reports: String? {
        guard let text = try? String(contentsOfFile: folders.log, encoding: .utf8) else { return nil }
        var isReport = false
        let lines = text.split(separator: "\n").filter {
            isReport = $0.hasPrefix("! ") || isReport && $0.hasPrefix(" ")
            return isReport
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// How many files Tuna has compiled in this run.
    func compiledFiles() async -> Int {
        let folder = folders.cache + "/tuna", started = started
        return await Task.detached {
            let files = FileManager.default.enumerator(at: URL(filePath: folder), includingPropertiesForKeys: [.contentModificationDateKey])
            var count = 0
            while let file = files?.nextObject() as? URL {
                guard file.pathExtension == "so", let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { continue }
                if date >= started { count += 1 }
            }
            return count
        }.value
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String { hasSuffix(suffix) ? String(dropLast(suffix.count)) : self }
}
