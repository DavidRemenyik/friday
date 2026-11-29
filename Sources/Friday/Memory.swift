import Foundation
import SQLite3

final class Memory: @unchecked Sendable {
    static let shared = Memory()

    struct Item {
        let id: Int
        let kind: String
        let text: String
    }

    private var database: OpaquePointer?
    private let queue = DispatchQueue(label: "friday.memory")
    private let coreFile = Config.home.appendingPathComponent("core.md")
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static let coreLimit = 2000

    private init() {
        sqlite3_open(Config.home.appendingPathComponent("memory.sqlite").path, &database)
        sqlite3_exec(database, """
            CREATE TABLE IF NOT EXISTS memories(id INTEGER PRIMARY KEY, kind TEXT NOT NULL, text TEXT NOT NULL, created REAL NOT NULL);
            CREATE VIRTUAL TABLE IF NOT EXISTS memories_fts USING fts5(text, content='memories', content_rowid='id');
            CREATE TRIGGER IF NOT EXISTS memories_insert AFTER INSERT ON memories BEGIN
                INSERT INTO memories_fts(rowid, text) VALUES (new.id, new.text);
            END;
            CREATE TRIGGER IF NOT EXISTS memories_delete AFTER DELETE ON memories BEGIN
                INSERT INTO memories_fts(memories_fts, rowid, text) VALUES ('delete', old.id, old.text);
            END;
            CREATE TRIGGER IF NOT EXISTS memories_update AFTER UPDATE ON memories BEGIN
                INSERT INTO memories_fts(memories_fts, rowid, text) VALUES ('delete', old.id, old.text);
                INSERT INTO memories_fts(rowid, text) VALUES (new.id, new.text);
            END;
            CREATE TABLE IF NOT EXISTS sessions(id INTEGER PRIMARY KEY, ended REAL NOT NULL, summary TEXT NOT NULL);
            """, nil, nil, nil)
    }

    var core: String {
        get { (try? String(contentsOf: coreFile, encoding: .utf8)) ?? "" }
        set { try? String(newValue.prefix(Memory.coreLimit)).write(to: coreFile, atomically: true, encoding: .utf8) }
    }

    @discardableResult
    func add(kind: String, text: String) -> Bool {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }
        guard query("SELECT id FROM memories WHERE lower(text) = lower(?) LIMIT 1", [cleaned]).isEmpty else { return false }
        query("INSERT INTO memories(kind, text, created) VALUES (?, ?, ?)", [kind, cleaned, Date().timeIntervalSince1970])
        return true
    }

    @discardableResult
    func update(id: Int, text: String) -> Bool {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }
        query("UPDATE memories SET text = ? WHERE id = ?", [cleaned, id])
        return true
    }

    func delete(id: Int) {
        query("DELETE FROM memories WHERE id = ?", [id])
    }

    func search(_ text: String, limit: Int = 8) -> [Item] {
        let terms = text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 1 }
            .map { "\"\($0)\"*" }
        guard !terms.isEmpty else { return recent(limit: limit) }
        return items(query("""
            SELECT m.id, m.kind, m.text FROM memories_fts f JOIN memories m ON m.id = f.rowid
            WHERE memories_fts MATCH ? ORDER BY bm25(memories_fts) LIMIT ?
            """, [terms.joined(separator: " OR "), limit]))
    }

    func recent(limit: Int) -> [Item] {
        items(query("SELECT id, kind, text FROM memories ORDER BY id DESC LIMIT ?", [limit]))
    }

    func all() -> [[String: Any]] {
        query("SELECT id, kind, text, created FROM memories ORDER BY id", [])
    }

    func procedures(limit: Int) -> [Item] {
        items(query("SELECT id, kind, text FROM memories WHERE kind = 'procedure' ORDER BY id DESC LIMIT ?", [limit]))
    }

    func recentSessions(limit: Int) -> [String] {
        query("SELECT summary FROM sessions ORDER BY id DESC LIMIT ?", [limit]).compactMap { $0["summary"] as? String }
    }

    func learn(user: String, assistant: String, actions: [String]) async {
        guard user.count + assistant.count > 12 else { return }
        let known = recent(limit: 40).map { "- \($0.text)" }.joined(separator: "\n")
        let prompt = """
            Core memory:
            \(core)

            Already stored:
            \(known)

            Exchange:
            User: \(user)
            Actions taken: \(actions.joined(separator: "; "))
            Friday: \(assistant)
            """
        do {
            let reply = try await Vertex.structured(model: Config.memoryModel, instruction: Memory.learnInstruction, prompt: prompt)
            for entry in (reply["memories"] as? [JSON]) ?? [] {
                guard let text = entry["text"] as? String else { continue }
                if add(kind: (entry["kind"] as? String) ?? "fact", text: text) { Log.write("memory: learned \(text)") }
            }
        } catch {
            Log.write("memory: learning failed: \(error.localizedDescription)")
        }
    }

    func consolidate(transcript: String) async {
        let existing = recent(limit: 200)
        let stored = existing.map { "\($0.id) [\($0.kind)] \($0.text)" }.joined(separator: "\n")
        let prompt = """
            Core memory:
            \(core)

            Stored memories (id [kind] text):
            \(stored)

            Conversation transcript:
            \(transcript.suffix(12000))
            """
        do {
            let reply = try await Vertex.structured(model: Config.memoryModel, instruction: Memory.consolidateInstruction, prompt: prompt)
            if let summary = reply["summary"] as? String, !summary.isEmpty {
                query("INSERT INTO sessions(ended, summary) VALUES (?, ?)", [Date().timeIntervalSince1970, summary])
            }
            if let updated = reply["core"] as? String, !updated.isEmpty { core = updated }
            let known = Set(existing.map(\.id))
            let removals = ((reply["delete"] as? [JSON]) ?? []).compactMap { entry -> (id: Int, keeps: Int)? in
                guard let id = entry["id"] as? Int, let keeps = entry["duplicate_of"] as? Int else { return nil }
                return (id, keeps)
            }
            let removed = Set(removals.map(\.id))
            for removal in removals where known.contains(removal.id) && known.contains(removal.keeps)
                && removal.id != removal.keeps && !removed.contains(removal.keeps) {
                query("DELETE FROM memories WHERE id = ?", [removal.id])
            }
            for change in (reply["rewrite"] as? [JSON]) ?? [] {
                guard let id = change["id"] as? Int, let text = change["text"] as? String, !text.isEmpty else { continue }
                query("UPDATE memories SET text = ? WHERE id = ?", [text, id])
            }
            Log.write("memory: consolidated session")
        } catch {
            Log.write("memory: consolidation failed: \(error.localizedDescription)")
        }
    }

    private func items(_ rows: [[String: Any]]) -> [Item] {
        rows.compactMap { row in
            guard let id = row["id"] as? Int, let kind = row["kind"] as? String, let text = row["text"] as? String else { return nil }
            return Item(id: id, kind: kind, text: text)
        }
    }

    @discardableResult
    private func query(_ sql: String, _ values: [Any]) -> [[String: Any]] {
        queue.sync {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
                Log.write("memory: \(String(cString: sqlite3_errmsg(database)))")
                return []
            }
            defer { sqlite3_finalize(statement) }
            for (offset, value) in values.enumerated() {
                let position = Int32(offset + 1)
                switch value {
                case let number as Int: sqlite3_bind_int64(statement, position, Int64(number))
                case let number as Double: sqlite3_bind_double(statement, position, number)
                default: sqlite3_bind_text(statement, position, "\(value)", -1, Memory.transient)
                }
            }
            var rows: [[String: Any]] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                var row: [String: Any] = [:]
                for column in 0..<sqlite3_column_count(statement) {
                    let name = String(cString: sqlite3_column_name(statement, column))
                    switch sqlite3_column_type(statement, column) {
                    case SQLITE_INTEGER: row[name] = Int(sqlite3_column_int64(statement, column))
                    case SQLITE_FLOAT: row[name] = sqlite3_column_double(statement, column)
                    case SQLITE_NULL: break
                    default: row[name] = String(cString: sqlite3_column_text(statement, column))
                    }
                }
                rows.append(row)
            }
            return rows
        }
    }

    private static let learnInstruction = """
        You maintain long-term memory for Friday, a voice assistant that lives on the user's Mac.
        From one exchange, extract only what would change how Friday acts in a future conversation:
        facts about the user, their preferences, and procedures (how a task was accomplished on this Mac: which app, which steps).
        Ignore small talk, one-off requests, and anything already in core memory or already stored.
        Return JSON: {"memories":[{"kind":"fact|preference|procedure","text":"one self-contained sentence"}]}.
        Return an empty list when nothing is worth keeping. Most exchanges contain nothing worth keeping.
        """

    private static let consolidateInstruction = """
        You run the between-conversations memory pass for Friday, a voice assistant that lives on the user's Mac.
        Return JSON: {"summary": string, "core": string, "delete": [{"id": int, "duplicate_of": int}], "rewrite": [{"id": int, "text": string}]}.
        summary: one to three sentences on what happened in this conversation, written so Friday can pick up next time.
        core: the updated core memory, at most 1500 characters, short bullet lines with the most important stable facts and preferences about the user. Keep existing lines that are still true; add what this conversation and the stored memories show to be important.
        The stored memories are the source of truth and core memory is only a short summary of them. Never delete a stored memory because core memory says the same thing.
        delete: a stored memory that says the same as another stored memory, with the id of the one that stays in duplicate_of. Usually empty.
        rewrite: stored memories that should be merged or corrected, with their new text. When a fact changed, rewrite it; do not delete it.
        """
}
