import Foundation
import Testing
@testable import FridayChat

final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var captured: Data?
    nonisolated(unsafe) static var response: [String: Any] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if let body = request.httpBody {
            StubProtocol.captured = body
        } else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
            StubProtocol.captured = data
        }
        let payload = (try? JSONSerialization.data(withJSONObject: StubProtocol.response)) ?? Data()
        let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: payload)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

struct StubAccount: ChatAccount {
    let gatewayURL = URL(string: "https://stub.local")!
    let contextURL = URL(string: "https://stub.local")!
    func idToken() async throws -> String { "test-token" }
}

@MainActor
@Test func cloudToolStartsARepoTaskThroughTheGateway() async {
    StubProtocol.captured = nil
    StubProtocol.response = [
        "sessionId": "s1",
        "turn": ["threadId": "s1", "status": "awaiting", "reply": "", "error": "", "pendingRequests": [["requestId": "r1", "questions": [], "summary": "Which port?"]]],
    ]
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubProtocol.self]
    let client = ContextClient(account: StubAccount(), session: URLSession(configuration: config))
    let tools = ContextTools(context: client)

    let result = await tools.run("hand_off_task_cloud", ["goal": "fix the bug", "repo": "https://github.com/x/y", "branch": "main"])
    #expect(result["status"] as? String == "ok")
    #expect(result["message"] as? String == "Which port?")
    #expect(result["session_id"] as? String == "s1")

    guard let body = StubProtocol.captured, let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
        Issue.record("no request body captured")
        return
    }
    #expect(json["action"] as? String == "start")
    #expect(json["goal"] as? String == "fix the bug")
    #expect((json["repo"] as? [String: Any])?["url"] as? String == "https://github.com/x/y")
    #expect((json["repo"] as? [String: Any])?["branch"] as? String == "main")
}
