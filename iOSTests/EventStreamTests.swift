import Foundation
import Testing
@testable import Tuna

/// Answers one request with an event stream, each piece written some milliseconds after the last, and keeps it open.
private func serve(_ pieces: [String], at path: String) throws -> Int32 {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
    unlink(path)
    let listener = socket(AF_UNIX, SOCK_STREAM, 0)
    let bound = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    try #require(bound == 0 && listen(listener, 1) == 0)
    Thread.detachNewThread {
        let file = accept(listener, nil, nil)
        for piece in ["HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n\r\n"] + pieces {
            _ = piece.withCString { write(file, $0, strlen($0)) }
            usleep(5000)
        }
    }
    return listener
}

@MainActor @Test func anEventIsGivenWholeAndAnEmptyOneAfterIt() async throws {
    let path = "../tmp/events.sock"
    let listener = try serve(["data: a", "b\n", "\ndata: c", "d\n\n"], at: path)
    defer { close(listener) }
    var given: [String] = []
    let request = SocketRequest(URLRequest(url: TunaScheme.address), to: path, patience: .zero, .init(
        answered: { _ in }, received: { given.append(String(decoding: $0, as: UTF8.self)) }, finished: {}, failed: { _ in }))
    try await Task.sleep(for: .milliseconds(500))
    #expect(given.filter { $0 != ":\n\n" } == ["data: ab\n\n", "data: cd\n\n"])
    #expect(given.last == ":\n\n")
    let count = given.count
    request.cancel()
    try await Task.sleep(for: .milliseconds(100))
    #expect(given.count == count)
}
