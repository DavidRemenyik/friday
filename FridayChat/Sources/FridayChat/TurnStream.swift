import Foundation

public protocol TurnTransport: Sendable {
    func events(model: String, body: Data) -> AsyncThrowingStream<Data, Error>
}

public struct TurnStream: TurnTransport {
    let account: ChatAccount
    let session: URLSession

    public init(account: ChatAccount, session: URLSession? = nil) {
        self.account = account
        self.session = session ?? account.session
    }

    public func events(model: String, body: Data) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var turn: String?
                var last = 0
                var attempts = 0
                while true {
                    do {
                        let request: URLRequest
                        if let turn {
                            var resume = try await account.request(account.gatewayURL, "turns/\(turn)")
                            resume.url = URL(string: resume.url!.absoluteString + "?after=\(last)")
                            request = resume
                        } else {
                            let encodedModel = try JSONEncoder().encode(model)
                            var start = Data("{\"model\":".utf8)
                            start.append(encodedModel)
                            start.append(Data(",\"body\":".utf8))
                            start.append(body)
                            start.append(UInt8(ascii: "}"))
                            request = try await account.request(account.gatewayURL, "turns", method: "POST", body: start)
                        }
                        let (bytes, response) = try await session.bytes(for: request)
                        if (response as? HTTPURLResponse)?.statusCode != 200 {
                            var data = Data()
                            for try await byte in bytes { data.append(byte) }
                            throw failure(data, response, "Friday") ?? ChatError("Friday did not answer")
                        }
                        var naming = false
                        for try await line in bytes.lines {
                            if line == "event: turn" {
                                naming = true
                            } else if line.hasPrefix("id: ") {
                                last = Int(line.dropFirst(4)) ?? last
                            } else if line.hasPrefix("data: ") {
                                let data = Data(line.dropFirst(6).utf8)
                                if naming {
                                    naming = false
                                    turn = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["id"] as? String
                                } else {
                                    attempts = 0
                                    continuation.yield(data)
                                }
                            }
                        }
                        continuation.finish()
                        return
                    } catch let error as URLError where error.code != .cancelled && turn != nil && attempts < 5 {
                        attempts += 1
                        try? await Task.sleep(nanoseconds: UInt64(attempts) * 400_000_000)
                        if Task.isCancelled {
                            continuation.finish(throwing: CancellationError())
                            return
                        }
                    } catch {
                        continuation.finish(throwing: error)
                        return
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
