import Foundation
import Testing

/// The answer in one piece, and one byte at a time.
private func events(_ text: String, isHead: Bool = false, ended: Bool = false) throws -> [ResponseParser.Event] {
    func joined(_ pieces: [Data]) throws -> [ResponseParser.Event] {
        var parser = ResponseParser()
        parser.isHead = isHead
        var events: [ResponseParser.Event] = []
        for event in try pieces.flatMap({ try parser.take($0) }) + (ended ? parser.end() : []) {
            if case .body(let more) = event, case .body(let data) = events.last { events[events.count - 1] = .body(data + more) } else { events.append(event) }
        }
        return events
    }
    let bytes = Data(text.utf8), whole = try joined([bytes])
    #expect(try joined(bytes.map { Data([$0]) }) == whole)
    return whole
}

private func body(_ text: String) -> ResponseParser.Event { .body(Data(text.utf8)) }

@Test func anAnswerWithALength() throws {
    #expect(try events("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 5\r\n\r\nhello")
        == [.head(status: 200, fields: ["content-type": "text/plain", "content-length": "5"]), body("hello"), .end])
}

@Test func anAnswerInChunks() throws {
    #expect(try events("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhel\r\n\r\n1;name=value\r\n!\r\n0\r\nTrailer: x\r\n\r\n")
        == [.head(status: 200, fields: [:]), body("hel\r\n!"), .end])
}

@Test func anAnswerThatEndsWithItsConnection() throws {
    #expect(try events("HTTP/1.1 200 OK\r\n\r\nabc", ended: true) == [.head(status: 200, fields: [:]), body("abc"), .end])
}

@Test(arguments: ["204 No Content\r\n", "304 Not Modified\r\nContent-Length: 9\r\n", "200 OK\r\nContent-Length: 0\r\n"])
func anAnswerWithoutABody(_ head: String) throws {
    #expect(try events("HTTP/1.1 \(head)\r\n").last == .end)
}

@Test func anAnswerToHeadHasNoBody() throws {
    #expect(try events("HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\n", isHead: true).last == .end)
}

@Test func anEarlyAnswerIsPassedOver() throws {
    #expect(try events("HTTP/1.1 103 Early Hints\r\nLink: x\r\n\r\nHTTP/1.1 204 No Content\r\n\r\n") == [.head(status: 204, fields: [:]), .end])
}

@Test(arguments: ["", "HTTP/1.1 200", "HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhell", "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n",
                  "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n0\r\n"])
func anAnswerCutShortIsNoAnswer(_ text: String) throws {
    var parser = ResponseParser()
    _ = try parser.take(Data(text.utf8))
    #expect(throws: ResponseParser.Malformed.self) { try parser.end() }
}

@Test(arguments: ["hello\r\n\r\n", "HTTP/1.1 OK\r\n\r\n", "HTTP/1.1 200 OK\r\nno colon\r\n\r\n", "HTTP/1.1 200 OK\r\nContent-Length: -1\r\n\r\n",
                  "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nzz\r\n", "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n1\r\nab\r\n"])
func whatIsNoAnswerIsRefused(_ text: String) {
    var parser = ResponseParser()
    #expect(throws: ResponseParser.Malformed.self) { _ = try parser.take(Data(text.utf8)) }
}
