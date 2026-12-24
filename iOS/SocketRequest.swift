import Foundation

/// One HTTP request to Tuna over its socket file, on a connection of its own.
final class SocketRequest {
    /// What becomes of the answer, always on the main queue. After `failed` or `finished` there is nothing more.
    struct Receiver {
        var answered: (HTTPURLResponse) -> Void
        var received: (Data) -> Void
        var finished: () -> Void
        var failed: (URLError) -> Void
    }

    private let request: URLRequest, socketFile: String, receiver: Receiver
    private var file: Int32 = -1
    private var reading: DispatchSourceRead?
    private var parser = ResponseParser()
    private var isOver = false
    private var isEventStream = false
    /// The start of an event whose end has not come.
    private var held = Data()
    private var given = 0
    private var giveUp = ContinuousClock.now

    /// Tuna may still be starting, so for `patience` a socket nobody listens on is tried again.
    init(_ request: URLRequest, to socketFile: String, patience: Duration, _ receiver: Receiver) {
        (self.request, self.socketFile, self.receiver) = (request, socketFile, receiver)
        parser.isHead = request.httpMethod == "HEAD"
        giveUp = .now + patience
        connect()
    }

    func cancel() {
        isOver = true
        reading?.cancel()
    }

    private func connect() {
        guard !isOver else { return }
        guard let file = Self.connection(to: socketFile) else {
            guard .now < giveUp else { return fail("Tuna does not answer.") }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(20)) { self.connect() }
            return
        }
        self.file = file
        // The number may be another file's as soon as it is closed, so it is closed once neither side uses it.
        let users = DispatchGroup()
        users.enter()
        users.enter()
        users.notify(queue: .global()) { @Sendable in close(file) }
        let reading = DispatchSource.makeReadSource(fileDescriptor: file, queue: .main)
        self.reading = reading
        reading.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.read() } }
        reading.setCancelHandler {
            shutdown(file, SHUT_RDWR)
            users.leave()
        }
        reading.activate()
        let message = Self.message(request)
        DispatchQueue.global(qos: .userInitiated).async { @Sendable in
            Self.write(message, to: file)
            users.leave()
        }
    }

    private func read() {
        guard !isOver else { return }
        var bytes = [UInt8](repeating: 0, count: 256 * 1024)
        let count = Darwin.read(file, &bytes, bytes.count)
        if count < 0, errno == EINTR || errno == EAGAIN { return }
        do {
            for event in count > 0 ? try parser.take(bytes[..<count]) : try parser.end() {
                if isOver { return }
                switch event {
                case .head(let status, let fields):
                    isEventStream = fields["content-type"]?.hasPrefix("text/event-stream") == true
                    receiver.answered(HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields)!)
                case .body(let data): if isEventStream { giveEvents(data) } else { receiver.received(data) }
                case .end:
                    cancel()
                    receiver.finished()
                }
            }
        } catch { fail("Tuna's answer was cut short.") }
    }

    /// WebKit may keep data that comes just after other data from the page until more comes, and Tuna sends no more until the
    /// page has drawn what it sent. So an event is given whole, and an empty one a moment after the last brings out what was kept.
    private func giveEvents(_ data: Data) {
        held.append(data)
        guard let end = held.range(of: Data("\n\n".utf8), options: .backwards)?.upperBound else { return }
        let events = Data(held[..<end])
        held = Data(held[end...])
        receiver.received(events)
        given += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(20)) { [weak self, given] in
            guard let self, !isOver, given == self.given else { return }
            receiver.received(Data(":\n\n".utf8))
        }
    }

    private func fail(_ reason: String) {
        guard !isOver else { return }
        cancel()
        receiver.failed(URLError(.cannotConnectToHost, userInfo: [NSLocalizedDescriptionKey: reason, NSURLErrorFailingURLErrorKey: request.url!]))
    }

    static func connection(to path: String) -> Int32? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let file = socket(AF_UNIX, SOCK_STREAM, 0)
        guard file >= 0 else { return nil }
        // Without this, writing to a connection Tuna has closed would end the app.
        var on: Int32 = 1
        setsockopt(file, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(file, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else {
            close(file)
            return nil
        }
        return file
    }

    static func message(_ request: URLRequest) -> Data {
        let url = request.url!
        var target = url.path(percentEncoded: true)
        if target.isEmpty { target = "/" }
        if let query = url.query(percentEncoded: true) { target += "?" + query }
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var bytes = [UInt8](repeating: 0, count: 64 * 1024)
            while case let count = stream.read(&bytes, maxLength: bytes.count), count > 0 { body.append(contentsOf: bytes[..<count]) }
            stream.close()
        }
        var head = "\(request.httpMethod ?? "GET") \(target) HTTP/1.1\r\nHost: \(url.host() ?? "localhost")\r\nConnection: close\r\nContent-Length: \(body.count)\r\n"
        // Compressing would only cost time here, and WebKit does not undo it for a scheme of the app's own.
        for (name, value) in request.allHTTPHeaderFields ?? [:] where !["host", "connection", "content-length", "accept-encoding"].contains(name.lowercased()) {
            head += "\(name): \(value)\r\n"
        }
        return Data((head + "\r\n").utf8) + body
    }

    nonisolated private static func write(_ message: Data, to file: Int32) {
        message.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count {
                let count = Darwin.write(file, bytes.baseAddress! + done, bytes.count - done)
                if count < 0, errno == EINTR { continue }
                if count <= 0 { return }
                done += count
            }
        }
    }
}

/// Reads an HTTP/1.1 answer as it comes, in pieces of any size.
struct ResponseParser {
    enum Event: Equatable {
        case head(status: Int, fields: [String: String])
        case body(Data)
        case end
    }

    struct Malformed: Error {}

    private enum Expected {
        case head, bodyToEnd, body(left: Int), chunkSize, chunk(left: Int), chunkEnd, trailer, nothing
    }

    var isHead = false
    private var buffer = Data()
    private var expected = Expected.head

    mutating func take(_ bytes: some Sequence<UInt8>) throws -> [Event] {
        buffer.append(contentsOf: bytes)
        var events: [Event] = []
        while try step(&events) {}
        return events
    }

    /// The connection has ended.
    mutating func end() throws -> [Event] {
        guard case .bodyToEnd = expected else { throw Malformed() }
        expected = .nothing
        return [.end]
    }

    /// Takes one thing out of the buffer, or answers false when the rest has not come.
    private mutating func step(_ events: inout [Event]) throws -> Bool {
        switch expected {
        case .nothing: return false
        case .head:
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else { return false }
            let lines = String(decoding: buffer[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            buffer = Data(buffer[end.upperBound...])
            let words = lines[0].split(separator: " ")
            guard words.count > 1, words[0].hasPrefix("HTTP/1."), let status = Int(words[1]) else { throw Malformed() }
            if status < 200 { return true }
            var fields: [String: String] = [:]
            for line in lines.dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { throw Malformed() }
                fields[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            let isChunked = fields.removeValue(forKey: "transfer-encoding")?.lowercased() == "chunked"
            events.append(.head(status: status, fields: fields))
            if isHead || status == 204 || status == 304 {
                finish(&events)
            } else if isChunked {
                expected = .chunkSize
            } else if let length = fields["content-length"] {
                guard let length = Int(length), length >= 0 else { throw Malformed() }
                if length == 0 { finish(&events) } else { expected = .body(left: length) }
            } else {
                expected = .bodyToEnd
            }
        case .bodyToEnd: return takeBody(.max, &events) != nil
        case .body(let left):
            guard let count = takeBody(left, &events) else { return false }
            if count == left { finish(&events) } else { expected = .body(left: left - count) }
        case .chunk(let left):
            guard let count = takeBody(left, &events) else { return false }
            expected = count == left ? .chunkEnd : .chunk(left: left - count)
        case .chunkSize:
            guard let line = takeLine() else { return false }
            guard let size = Int(line.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces), radix: 16), size >= 0 else { throw Malformed() }
            expected = size == 0 ? .trailer : .chunk(left: size)
        case .chunkEnd:
            guard let line = takeLine() else { return false }
            guard line.isEmpty else { throw Malformed() }
            expected = .chunkSize
        case .trailer:
            guard let line = takeLine() else { return false }
            if line.isEmpty { finish(&events) }
        }
        return true
    }

    private mutating func finish(_ events: inout [Event]) {
        expected = .nothing
        events.append(.end)
    }

    private mutating func takeBody(_ most: Int, _ events: inout [Event]) -> Int? {
        guard !buffer.isEmpty else { return nil }
        let data = Data(buffer.prefix(most))
        buffer = Data(buffer.dropFirst(data.count))
        events.append(.body(data))
        return data.count
    }

    private mutating func takeLine() -> String? {
        guard let end = buffer.range(of: Data("\r\n".utf8)) else { return nil }
        defer { buffer = Data(buffer[end.upperBound...]) }
        return String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
    }
}
