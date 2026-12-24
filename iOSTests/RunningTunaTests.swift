import Foundation
import Testing
import UIKit

private let bundle = Bundle.main.bundlePath
private let home = NSHomeDirectory()

/// The Tuna of the app these tests run in, once it answers.
private func answer(_ method: String, _ path: String, body: Data? = nil, fields: [String: String] = [:]) async throws -> (Int, Data) {
    var request = URLRequest(url: URL(string: "tuna://localhost" + path)!)
    request.httpMethod = method
    request.httpBody = body
    fields.forEach { request.setValue($1, forHTTPHeaderField: $0) }
    var status = 0, data = Data(), socket: SocketRequest?
    defer { withExtendedLifetime(socket) {} }
    return try await withCheckedThrowingContinuation { done in
        socket = SocketRequest(request, to: "../tmp/run/web.sock", patience: .seconds(60), .init(
            answered: { status = $0.statusCode }, received: { data += $0 },
            finished: { done.resume(returning: (status, data)) }, failed: { done.resume(throwing: $0) }))
    }
}

@MainActor @Test func everyCNameOfTheAppIsItsOwn() throws {
    let names = try String(contentsOfFile: bundle + "/engine/names", encoding: .utf8).split(separator: "\n").map(String.init)
    #expect(names.count > 50)
    for name in names {
        var info = Dl_info()
        let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
        #expect(address != nil && dladdr(address, &info) != 0 && String(cString: info.dli_fname).hasSuffix("/Tuna.app/Tuna"), "\(name)")
    }
}

@MainActor @Test func tunaServesItsPageAndNoOther() async throws {
    let (status, page) = try await answer("GET", "/")
    #expect(status == 200)
    #expect(String(decoding: page, as: UTF8.self).contains("<main"))
    #expect(try await answer("GET", "/nothing").0 == 404)
    #expect(try await answer("POST", "/input", body: Data("{}".utf8), fields: ["Origin": "https://example.org"]).0 == 403)
}

@MainActor @Test func aStartWithTheFirstConfigurationCompilesNothing() async throws {
    _ = try await answer("GET", "/")
    let compiled = FileManager.default.enumerator(atPath: home + "/Library/Caches/tuna")?.compactMap { $0 as? String }.filter { $0.hasSuffix(".so") }
    #expect(compiled ?? [] == [])
}

@MainActor @Test func theAppListensOnNoPort() async throws {
    _ = try await answer("GET", "/")
    for file in 0..<getdtablesize() {
        var address = sockaddr_storage(), size = socklen_t(MemoryLayout<sockaddr_storage>.size), listens: Int32 = 0, length = socklen_t(4)
        let isSocket = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(file, $0, &size) == 0 }
        }
        guard isSocket, getsockopt(file, SOL_SOCKET, SO_ACCEPTCONN, &listens, &length) == 0, listens != 0 else { continue }
        #expect(address.ss_family == sa_family_t(AF_UNIX))
    }
}
