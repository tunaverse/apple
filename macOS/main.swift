import AppKit

if CommandLine.arguments.contains("--become-tuna") {
    Task { await LocalTuna().replaceThisProcess() }
    dispatchMain()
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
