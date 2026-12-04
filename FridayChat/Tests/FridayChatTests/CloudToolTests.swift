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
    let session = URLSession.shared
    func idToken() async throws -> String { "test-token" }
}

@MainActor
@Suite(.serialized)
struct CloudToolTests {
    private func call(_ name: String, _ arguments: [String: Any], _ response: [String: Any]) async -> ([String: Any], [String: Any]?) {
        StubProtocol.captured = nil
        StubProtocol.response = response
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let tools = ContextTools(context: ContextClient(account: StubAccount(), session: URLSession(configuration: config)))
        let result = await tools.run(name, arguments)
        let body = StubProtocol.captured.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        return (result, body)
    }

    @Test func startsARepoTaskThroughTheGateway() async {
        let response: [String: Any] = [
            "sessionId": "s1",
            "turn": ["threadId": "s1", "status": "awaiting", "reply": "", "error": "", "pendingRequests": [["requestId": "r1", "questions": [], "summary": "Which port?"]]],
        ]
        let (result, body) = await call("hand_off_task_cloud", ["goal": "fix the bug", "repo": "https://github.com/x/y", "branch": "main"], response)
        #expect(result["status"] as? String == "ok")
        #expect(result["message"] as? String == "Which port?")
        #expect(result["session_id"] as? String == "s1")
        #expect(body?["action"] as? String == "start")
        #expect(body?["goal"] as? String == "fix the bug")
        #expect((body?["repo"] as? [String: Any])?["url"] as? String == "https://github.com/x/y")
        #expect((body?["repo"] as? [String: Any])?["branch"] as? String == "main")
    }

    @Test func repliesSendAndAnswerToARunningSession() async {
        let done: [String: Any] = ["sessionId": "s1", "turn": ["threadId": "s1", "status": "completed", "reply": "done", "error": "", "pendingRequests": []]]

        let (sendResult, sendBody) = await call("cloud_task_reply", ["session_id": "s1", "text": "keep going"], done)
        #expect(sendResult["status"] as? String == "ok")
        #expect(sendBody?["action"] as? String == "send")
        #expect(sendBody?["sessionId"] as? String == "s1")
        #expect(sendBody?["message"] as? String == "keep going")

        let (answerResult, answerBody) = await call("cloud_task_reply", ["session_id": "s1", "request_id": "r1", "answers_json": "{\"q1\":\"Cache\"}"], done)
        #expect(answerResult["status"] as? String == "ok")
        #expect(answerBody?["action"] as? String == "answer")
        #expect(answerBody?["requestId"] as? String == "r1")
        #expect((answerBody?["answers"] as? [String: Any])?["q1"] as? String == "Cache")

        let (missing, _) = await call("cloud_task_reply", ["text": "x"], done)
        #expect(missing["status"] as? String == "error")
    }
}
