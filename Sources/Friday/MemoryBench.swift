import Foundation

extension Memory {
    private struct BenchTurn: Decodable {
        let content: String
        let has_answer: Bool?
    }

    private struct BenchQuestion: Decodable {
        let question_id: String
        let question: String
        let haystack_session_ids: [String]
        let haystack_sessions: [[BenchTurn]]
        let answer_session_ids: [String]
    }

    static func benchSelftest() async -> Bool {
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Friday", isDirectory: true)
        let file = cache.appendingPathComponent("longmemeval_s_cleaned.json")
        if !FileManager.default.fileExists(atPath: file.path) {
            print("memory-bench: downloading LongMemEval-S (277 MB) to \(file.path)")
            do {
                try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
                let source = URL(string: "https://huggingface.co/datasets/xiaowu0162/longmemeval-cleaned/resolve/main/longmemeval_s_cleaned.json")!
                let (download, response) = try await URLSession.shared.download(from: source)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    print("memory-bench: download returned \((response as? HTTPURLResponse)?.statusCode ?? 0)")
                    return false
                }
                try FileManager.default.moveItem(at: download, to: file)
            } catch {
                print("memory-bench: download failed: \(error.localizedDescription)")
                return false
            }
        }
        let questions: [BenchQuestion]
        do {
            questions = try JSONDecoder().decode([BenchQuestion].self, from: Data(contentsOf: file, options: .mappedIfSafe))
                .filter { !$0.question_id.hasSuffix("_abs") }
        } catch {
            print("memory-bench: could not read the dataset: \(error)")
            return false
        }
        let ks = [10, 15]
        var turnRecall = Dictionary(uniqueKeysWithValues: ks.map { ($0, 0.0) })
        var sessionRecall = turnRecall
        var withGoldTurns = 0
        for question in questions {
            var turns: [IndexedDoc] = []
            var sessions: [IndexedDoc] = []
            var goldTurns = Set<String>()
            for (index, session) in question.haystack_sessions.enumerated() {
                let sessionID = question.haystack_session_ids[index]
                for (turnIndex, turn) in session.enumerated() {
                    let id = "\(sessionID)#\(turnIndex)"
                    if turn.has_answer == true { goldTurns.insert(id) }
                    turns.append(indexed(Item(id: id, kind: "fact", title: "", text: turn.content, updated: 0)))
                }
                sessions.append(indexed(Item(id: sessionID, kind: "fact", title: "", text: session.map(\.content).joined(separator: "\n"), updated: 0)))
            }
            let goldSessions = Set(question.answer_session_ids)
            let topTurns = rank(turns, query: question.question, limit: ks.max()!).map(\.item.id)
            let topSessions = rank(sessions, query: question.question, limit: ks.max()!).map(\.item.id)
            if !goldTurns.isEmpty { withGoldTurns += 1 }
            for k in ks {
                if !goldTurns.isEmpty {
                    turnRecall[k, default: 0] += Double(goldTurns.intersection(topTurns.prefix(k)).count) / Double(goldTurns.count)
                }
                if !goldSessions.isEmpty {
                    sessionRecall[k, default: 0] += Double(goldSessions.intersection(topSessions.prefix(k)).count) / Double(goldSessions.count)
                }
            }
        }
        let percent = { (sum: Double, count: Int) in String(format: "%.1f%%", count == 0 ? 0 : 100 * sum / Double(count)) }
        print("memory-bench: LongMemEval-S, \(questions.count) questions (\(withGoldTurns) with gold turns), BM25 only")
        for k in ks {
            print("memory-bench: recall@\(k) turn \(percent(turnRecall[k]!, withGoldTurns)), session \(percent(sessionRecall[k]!, questions.count))")
        }
        print("memory-bench: SuperLazy publishes turn 96.6% / 97.7% and session 99.6% / 99.7% at @10 / @15")
        return questions.count >= 400 && withGoldTurns > 0
    }
}
