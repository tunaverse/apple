import Foundation
import Testing

@Test(arguments: [
    ("tuna.example.org", "https://tuna.example.org/"), ("localhost:7339", "http://localhost:7339/"), (" 127.0.0.1:80/x ", "http://127.0.0.1:80/x"),
    ("localhost.example.org", "https://localhost.example.org/"), ("http://box:7339", "http://box:7339/"), ("", nil), ("ftp://box", nil), ("https://", nil),
])
func typedAddress(_ typed: String, _ address: String?) {
    #expect(Instances.url(typed: typed)?.absoluteString == address)
}

@Test func savedInstancesLast() {
    let name = "tests-\(UUID())", defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    let url = URL(string: "https://tuna.example.org/")!
    let first = Instances(defaults: defaults)
    first.open(url)
    first.open(url)
    #expect(Instances(defaults: defaults).saved == [url])
    #expect(Instances(defaults: defaults).current == .remote(url))
    first.remove(url)
    #expect(Instances(defaults: defaults).saved.isEmpty)
    #expect(Instances(defaults: defaults).current == nil)
}

@Test func socketIsNamedAsTunaNamesIt() {
    #expect(LocalTuna.key("/Users/jay/.local/share/tuna") == "95b4b50998c5f44a")
    #expect(LocalTuna.socket(in: ["HOME": "/h", "XDG_RUNTIME_DIR": "/r"]) == "/r/tuna/server/" + LocalTuna.key("/h/.local/share/tuna"))
    #expect(LocalTuna.socket(in: ["HOME": "/h", "XDG_RUNTIME_DIR": ""]).hasPrefix("/tmp/tuna-\(getuid())/tuna/server/"))
}

@Test func environmentIsReadPastWhatTheShellPrints() async {
    let output = Data("welcome\n--tuna-environment--A=1\0B=x=y\nz\0SHLVL=2\0--tuna-environment--bye".utf8)
    #expect(ShellEnvironment.parse(output) == ["A": "1", "B": "x=y\nz"])
    #expect(ShellEnvironment.parse(Data("no marks".utf8)) == nil)
    #expect(await ShellEnvironment.resolve(shell: "/bin/sh")["PATH"] != nil)
}

@Test func aShellThatHangsIsGivenUp() async {
    let began = ContinuousClock.now
    #expect(await run("/bin/sh", ["-c", "sleep 20 & sleep 20"], environment: [:], timeout: .milliseconds(300)) == nil)
    #expect(ContinuousClock.now - began < .seconds(5))
}
