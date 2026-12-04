import AppKit
import Foundation

/// GitHub through the REST API. The token is a personal access token saved in the Keychain (`github-token` via
/// `Secrets`), or else the GitHub CLI's sign-in (`gh auth token`), read once per launch. Reads go straight through;
/// a comment is a two-call write like the calendar's: the first call returns the read-back, the second identical
/// call after the user spoke posts it.
@MainActor
final class GitHub {
    static let shared = GitHub()

    static let tokenKey = "github-token"
    static let api = URL(string: "https://api.github.com")!

    var http: (URLRequest) async throws -> (Data, Int) = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
    var secret: (String) -> String? = { Secrets.read($0) }
    var store: (String, String) -> Void = { Secrets.write($0, $1) }
    var cliToken: () async -> String? = { await GitHub.readCLIToken() }
    var now: () -> Date = { Date() }
    var lastTurn: () -> Date = { UserTurns.last }

    private var cli: String??
    private var login: String?
    private var pending: (fingerprint: String, at: Date)?

    enum Source: Equatable { case keychain, cli }

    func token() async -> (value: String, source: Source)? {
        if let saved = secret(Self.tokenKey), !saved.isEmpty { return (saved, .keychain) }
        if cli == nil { cli = .some(await cliToken()) }
        if let value = cli ?? nil, !value.isEmpty { return (value, .cli) }
        return nil
    }

    struct Status: Equatable { let login: String?; let source: Source?; let error: String? }

    func status() async -> Status {
        Secrets.reload()
        cli = nil
        login = nil
        guard let token = await token() else { return Status(login: nil, source: nil, error: nil) }
        do {
            let user = try await user()
            return Status(login: user, source: token.source, error: nil)
        } catch {
            return Status(login: nil, source: token.source, error: error.localizedDescription)
        }
    }

    func save(_ token: String) async -> String? {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.isEmpty { store("", Self.tokenKey); login = nil; return nil }
        let previous = secret(Self.tokenKey) ?? ""
        store(token, Self.tokenKey)
        login = nil
        do {
            let user = try await user()
            Log.write("github: connected as \(user)")
            return nil
        } catch {
            store(previous, Self.tokenKey)
            login = nil
            return "GitHub refused the token: \(error.localizedDescription)"
        }
    }

    func disconnect() async {
        store("", Self.tokenKey)
        login = nil
        Log.write("github: disconnected")
    }

    nonisolated private static func prop(_ description: String, _ type: String = "STRING") -> JSON { ["type": type, "description": description] }

    nonisolated static let toolDeclarations: [JSON] = [
        ["name": "github_inbox", "description": "The user's unread GitHub notifications, newest first: repo, title, kind (PullRequest, Issue, Release, ...), reason (review_requested, mention, assign, ...), when, and a ref like owner/repo#12 to pass to github_read.",
         "parameters": ["type": "OBJECT", "properties": [
            "all": prop("Include notifications already read", "BOOLEAN"),
         ]]],
        ["name": "github_my_work", "description": "What is waiting on the user on GitHub: open pull requests asking for their review, their own open pull requests (with draft state), and open issues assigned to them. Each item has a ref like owner/repo#12 for github_read."],
        ["name": "github_search", "description": "Search GitHub with its search syntax, for example 'repo:owner/name is:open label:bug' or 'is:pr author:@me merged:>2026-11-01'. kind issues (issues and pull requests, the default) or repos. Returns up to 10 results.",
         "parameters": ["type": "OBJECT", "properties": [
            "query": prop("GitHub search query"),
            "kind": prop("issues (default) or repos"),
         ], "required": ["query"]]],
        ["name": "github_read", "description": "Read one issue or pull request: title, state, author, labels, body, the latest comments, and for a pull request its draft and merge state, size, and CI status.",
         "parameters": ["type": "OBJECT", "properties": [
            "ref": prop("owner/repo#number or a github.com issue or pull request URL"),
         ], "required": ["ref"]]],
        ["name": "github_comment", "description": "Post a comment on an issue or pull request. The first call returns the read-back to say; call again with exactly the same arguments only after the user says yes. Write the exact final comment yourself.",
         "parameters": ["type": "OBJECT", "properties": [
            "ref": prop("owner/repo#number or a github.com issue or pull request URL"),
            "text": prop("The exact comment, Markdown"),
         ], "required": ["ref", "text"]]],
        ["name": "github_connect", "description": "Connect GitHub to Friday. Uses the GitHub CLI sign-in when there is one; otherwise opens GitHub's token page and Friday's Connections page so the user can paste a token."],
    ]

    nonisolated static func runTool(_ name: String, _ arguments: JSON) async -> JSON? {
        guard toolDeclarations.contains(where: { $0["name"] as? String == name }) else { return nil }
        return await shared.run(name, arguments)
    }

    func run(_ name: String, _ arguments: JSON) async -> JSON {
        if name == "github_connect" { return await connect() }
        guard await token() != nil else {
            return ["error": "GitHub isn't connected. Offer to connect it (github_connect)."]
        }
        let text = { (key: String) in ((arguments[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        do {
            switch name {
            case "github_inbox": return try await inbox(all: arguments["all"] as? Bool ?? false)
            case "github_my_work": return try await myWork()
            case "github_search": return try await search(text("query"), kind: text("kind"))
            case "github_read": return try await read(text("ref"))
            default: return try await comment(text("ref"), text("text"))
            }
        } catch {
            return ["error": "GitHub: \(error.localizedDescription)"]
        }
    }

    func connect() async -> JSON {
        cli = nil
        if let found = await token() {
            do {
                let user = try await user()
                return ["done": "GitHub is connected as \(user)\(found.source == .cli ? " through the GitHub CLI sign-in" : "")."]
            } catch {
                return ["error": "A GitHub token is there but GitHub refused it: \(error.localizedDescription). Ask the user to paste a new token in Dashboard → Connections."]
            }
        }
        NSWorkspace.shared.open(URL(string: "https://github.com/settings/personal-access-tokens/new")!)
        return ["done": "Opened GitHub's token page.",
                "next": "Tell the user to make a token (read access to notifications, issues and pull requests; write to issues and pull requests only if they want Friday to comment) and paste it in Dashboard → Connections → GitHub. Running gh auth login in Terminal works too."]
    }

    func inbox(all: Bool) async throws -> JSON {
        let list = try await getList("notifications", query: [("all", all ? "true" : "false"), ("per_page", "20")])
        let items: [JSON] = list.map { item in
            let subject = item["subject"] as? JSON ?? [:]
            let repo = (item["repository"] as? JSON)?["full_name"] as? String ?? ""
            var row: JSON = ["repo": repo, "title": subject["title"] ?? "", "kind": subject["type"] ?? "",
                             "reason": item["reason"] ?? "", "when": item["updated_at"] ?? "", "unread": item["unread"] ?? false]
            if let url = subject["url"] as? String, let number = url.split(separator: "/").last, Int(number) != nil {
                row["ref"] = "\(repo)#\(number)"
            }
            return row
        }
        return items.isEmpty ? ["notifications": items, "note": "No \(all ? "" : "unread ")notifications."] : ["notifications": items]
    }

    func myWork() async throws -> JSON {
        async let review = issueSearch("is:open is:pr review-requested:@me archived:false")
        async let mine = issueSearch("is:open is:pr author:@me archived:false")
        async let assigned = issueSearch("is:open is:issue assignee:@me archived:false")
        return ["review_requested": try await review, "my_pull_requests": try await mine, "assigned_issues": try await assigned]
    }

    func search(_ query: String, kind: String) async throws -> JSON {
        guard !query.isEmpty else { return ["error": "Pass a search query."] }
        if kind.lowercased().hasPrefix("repo") {
            let found = try await get("search/repositories", query: [("q", query), ("per_page", "10")])
            let repos: [JSON] = (found["items"] as? [JSON] ?? []).map {
                ["repo": $0["full_name"] ?? "", "description": $0["description"] ?? "", "stars": $0["stargazers_count"] ?? 0,
                 "language": $0["language"] ?? "", "updated": $0["pushed_at"] ?? "", "url": $0["html_url"] ?? ""]
            }
            return ["total": found["total_count"] ?? 0, "repos": repos]
        }
        return ["results": try await issueSearch(query, limit: 10)]
    }

    func read(_ ref: String) async throws -> JSON {
        guard let (repo, number) = Self.parse(ref) else { return ["error": "Use owner/repo#number or a github.com issue or pull request URL."] }
        let issue = try await get("repos/\(repo)/issues/\(number)")
        let comments = try await getList("repos/\(repo)/issues/\(number)/comments", query: [("per_page", "100")])
        var result: JSON = ["ref": "\(repo)#\(number)", "title": issue["title"] ?? "", "state": issue["state"] ?? "",
                            "author": (issue["user"] as? JSON)?["login"] ?? "", "labels": Self.labels(issue),
                            "created": issue["created_at"] ?? "", "updated": issue["updated_at"] ?? "",
                            "body": Self.trim(issue["body"] as? String ?? "", 4000), "comment_count": issue["comments"] ?? 0,
                            "url": issue["html_url"] ?? ""]
        result["latest_comments"] = comments.suffix(8).map {
            ["author": ($0["user"] as? JSON)?["login"] ?? "", "when": $0["created_at"] ?? "", "text": Self.trim($0["body"] as? String ?? "", 1200)]
        }
        if issue["pull_request"] != nil {
            let pull = try await get("repos/\(repo)/pulls/\(number)")
            result["kind"] = "pull request"
            result["draft"] = pull["draft"] ?? false
            result["merged"] = pull["merged"] ?? false
            result["mergeable_state"] = pull["mergeable_state"] ?? "unknown"
            result["size"] = "+\(pull["additions"] ?? 0) −\(pull["deletions"] ?? 0) in \(pull["changed_files"] ?? 0) files"
            result["branches"] = "\((pull["head"] as? JSON)?["ref"] ?? "") → \((pull["base"] as? JSON)?["ref"] ?? "")"
            if let sha = (pull["head"] as? JSON)?["sha"] as? String {
                result["ci"] = (try? await checks(repo, sha)) ?? "unknown"
            }
        } else {
            result["kind"] = "issue"
        }
        return result
    }

    func comment(_ ref: String, _ text: String) async throws -> JSON {
        guard let (repo, number) = Self.parse(ref) else { return ["error": "Use owner/repo#number or a github.com issue or pull request URL."] }
        guard !text.isEmpty else { return ["error": "Pass the comment text."] }
        let fingerprint = "comment \(repo)#\(number) \(text)"
        if let pending, pending.fingerprint == fingerprint, lastTurn() > pending.at {
            self.pending = nil
            let made = try await send("POST", "repos/\(repo)/issues/\(number)/comments", body: ["body": text])
            return ["done": "Commented on \(repo)#\(number).", "url": made["html_url"] ?? "", "next": "Tell the user in one short line it's posted."]
        }
        pending = (fingerprint, now())
        return ["status_note": "Not done yet.", "ask": "Post this on \(repo)#\(number): \"\(Self.trim(text, 300))\"?",
                "next": "Say the question, wait for the user's answer, and only if they say yes call again with exactly the same arguments."]
    }

    private func issueSearch(_ query: String, limit: Int = 15) async throws -> [JSON] {
        let found = try await get("search/issues", query: [("q", query), ("per_page", String(limit)), ("sort", "updated")])
        return (found["items"] as? [JSON] ?? []).map { item in
            let repo = (item["repository_url"] as? String)?.components(separatedBy: "/repos/").last ?? ""
            var row: JSON = ["ref": "\(repo)#\(item["number"] ?? "")", "title": item["title"] ?? "", "state": item["state"] ?? "",
                             "author": (item["user"] as? JSON)?["login"] ?? "", "updated": item["updated_at"] ?? "",
                             "comments": item["comments"] ?? 0, "labels": Self.labels(item)]
            if item["pull_request"] != nil { row["kind"] = "pull request"; row["draft"] = item["draft"] ?? false } else { row["kind"] = "issue" }
            return row
        }
    }

    private func checks(_ repo: String, _ sha: String) async throws -> String {
        let runs = (try await get("repos/\(repo)/commits/\(sha)/check-runs", query: [("per_page", "100")]))["check_runs"] as? [JSON] ?? []
        let combined = try await get("repos/\(repo)/commits/\(sha)/status")
        let statuses = (combined["statuses"] as? [JSON] ?? []).compactMap { $0["state"] as? String }
        let failed = Set(["failure", "timed_out", "cancelled", "action_required", "startup_failure", "error"])
        let conclusions = runs.map { ($0["status"] as? String == "completed") ? (($0["conclusion"] as? String) ?? "") : "pending" }
        let all = conclusions + statuses
        if all.isEmpty { return "none" }
        if all.contains(where: failed.contains) { return "failing" }
        if all.contains("pending") || all.contains("queued") || all.contains("in_progress") { return "pending" }
        return "passing"
    }

    private func user() async throws -> String {
        if let login { return login }
        let me = try await get("user")
        guard let name = me["login"] as? String else { throw FridayError("GitHub didn't say who the token belongs to") }
        login = name
        return name
    }

    private func get(_ path: String, query: [(String, String)] = []) async throws -> JSON {
        guard let object = try await request("GET", path, query: query, body: nil) as? JSON else { throw FridayError("unexpected reply") }
        return object
    }

    private func getList(_ path: String, query: [(String, String)] = []) async throws -> [JSON] {
        guard let list = try await request("GET", path, query: query, body: nil) as? [JSON] else { throw FridayError("unexpected reply") }
        return list
    }

    private func send(_ method: String, _ path: String, body: JSON) async throws -> JSON {
        (try await request(method, path, query: [], body: body) as? JSON) ?? [:]
    }

    private func request(_ method: String, _ path: String, query: [(String, String)], body: JSON?) async throws -> Any {
        guard let token = await token() else { throw FridayError("GitHub isn't connected") }
        var components = URLComponents(url: Self.api.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("Bearer \(token.value)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Friday", forHTTPHeaderField: "User-Agent")
        if let body {
            request.httpBody = encodeJSON(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, code) = try await http(request)
        guard (200..<300).contains(code) else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? JSON)?["message"] as? String ?? "HTTP \(code)"
            switch code {
            case 401: throw FridayError("the token was refused (\(message)); reconnect GitHub")
            case 403 where message.lowercased().contains("rate limit"): throw FridayError("rate limited, try again in a few minutes")
            case 403, 404: throw FridayError("\(message): it doesn't exist or the token can't see it")
            default: throw FridayError(message)
            }
        }
        if data.isEmpty { return JSON() }
        return try JSONSerialization.jsonObject(with: data)
    }

    nonisolated static func parse(_ ref: String) -> (repo: String, number: Int)? {
        var text = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://", "www.", "github.com/"] where text.lowercased().hasPrefix(prefix) { text = String(text.dropFirst(prefix.count)) }
        if let hash = text.firstIndex(of: "#") {
            let repo = String(text[..<hash])
            guard let number = Int(text[text.index(after: hash)...]), repo.split(separator: "/").count == 2 else { return nil }
            return (repo, number)
        }
        let parts = text.split(separator: "/").map(String.init)
        guard parts.count >= 4, ["issues", "pull", "pulls"].contains(parts[2]), let number = Int(parts[3]) else { return nil }
        return ("\(parts[0])/\(parts[1])", number)
    }

    private static func labels(_ item: JSON) -> [String] {
        (item["labels"] as? [JSON] ?? []).compactMap { $0["name"] as? String }
    }

    private static func trim(_ text: String, _ limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit)) + "…" : text
    }

    /// Apps don't get the shell's PATH, so the usual gh install places are tried directly.
    nonisolated static func readCLIToken() async -> String? {
        let paths = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
        guard let gh = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: gh)
                process.arguments = ["auth", "token", "--hostname", "github.com"]
                let out = Pipe()
                process.standardOutput = out
                process.standardError = Pipe()
                do { try process.run() } catch { continuation.resume(returning: nil); return }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let token = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: process.terminationStatus == 0 && !token.isEmpty ? token : nil)
            }
        }
    }
}

extension GitHub {
    static func selftest() async -> Bool {
        var ok = true
        func check(_ condition: Bool, _ label: String) {
            print("github: \(condition ? "ok" : "FAILED") \(label)")
            ok = ok && condition
        }
        let github = GitHub()
        var keys: [String: String] = [:]
        var cliToken: String?
        var clock = Date(timeIntervalSince1970: 1_000_000)
        var turn = Date.distantPast
        github.secret = { keys[$0] }
        github.store = { keys[$1] = $0.isEmpty ? nil : $0 }
        github.cliToken = { cliToken }
        github.now = { clock }
        github.lastTurn = { turn }

        var calls: [(method: String, path: String, auth: String, body: JSON?)] = []
        github.http = { request in
            let url = request.url!
            let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
            calls.append((request.httpMethod ?? "GET", url.path, auth, request.httpBody.flatMap(decodeJSON)))
            guard auth == "Bearer good" || auth == "Bearer cli" else { return (encodeJSON(["message": "Bad credentials"]), 401) }
            let query = url.query ?? ""
            switch url.path {
            case "/user": return (encodeJSON(["login": "ada"]), 200)
            case "/notifications":
                return (try! JSONSerialization.data(withJSONObject: [[
                    "reason": "review_requested", "unread": true, "updated_at": "2026-12-04T09:00:00Z",
                    "repository": ["full_name": "acme/app"],
                    "subject": ["title": "Fix login", "type": "PullRequest", "url": "https://api.github.com/repos/acme/app/pulls/42"]]]), 200)
            case "/search/issues":
                let pr = query.contains("is%3Apr") || query.contains("is:pr")
                return (encodeJSON(["total_count": 1, "items": [[
                    "number": pr ? 42 : 7, "title": pr ? "Fix login" : "Crash on start", "state": "open",
                    "repository_url": "https://api.github.com/repos/acme/app", "user": ["login": "sam"],
                    "labels": [["name": "bug"]], "updated_at": "2026-12-04T09:00:00Z", "comments": 2]
                    .merging(pr ? ["pull_request": ["url": "x"], "draft": false] : [:]) { $1 }]]), 200)
            case "/repos/acme/app/issues/42":
                return (encodeJSON(["title": "Fix login", "state": "open", "user": ["login": "sam"], "labels": [["name": "bug"]],
                                    "body": "Login loops.", "comments": 1, "pull_request": ["url": "x"], "html_url": "https://github.com/acme/app/pull/42"]), 200)
            case "/repos/acme/app/issues/42/comments":
                if request.httpMethod == "POST" { return (encodeJSON(["html_url": "https://github.com/acme/app/pull/42#c1"]), 201) }
                return (try! JSONSerialization.data(withJSONObject: [["user": ["login": "ada"], "created_at": "2026-12-04T10:00:00Z", "body": "Looks good"]]), 200)
            case "/repos/acme/app/pulls/42":
                return (encodeJSON(["draft": false, "merged": false, "mergeable_state": "clean", "additions": 10, "deletions": 2,
                                    "changed_files": 3, "head": ["ref": "fix-login", "sha": "abc"], "base": ["ref": "main"]]), 200)
            case "/repos/acme/app/commits/abc/check-runs":
                return (encodeJSON(["check_runs": [["status": "completed", "conclusion": "success"], ["status": "completed", "conclusion": "failure"]]]), 200)
            case "/repos/acme/app/commits/abc/status":
                return (encodeJSON(["statuses": [["state": "success"]]]), 200)
            default: return (encodeJSON(["message": "Not Found"]), 404)
            }
        }

        check(parse("acme/app#42")! == ("acme/app", 42), "parse short ref")
        check(parse("https://github.com/acme/app/pull/42/files")! == ("acme/app", 42), "parse pull URL")
        check(parse("github.com/acme/app/issues/7")! == ("acme/app", 7), "parse issue URL")
        check(parse("acme#4") == nil && parse("nonsense") == nil, "parse rejects junk")

        let offline = await github.run("github_inbox", [:])
        check((offline["error"] as? String)?.contains("isn't connected") == true && calls.isEmpty, "not connected: no request")

        cliToken = "cli"
        let viaCLI = await github.connect()
        check((viaCLI["done"] as? String)?.contains("GitHub CLI") == true, "falls back to the gh sign-in")

        check(await github.save("bad") != nil && keys[tokenKey] == nil, "refused token is not kept")
        check(await github.save("good") == nil && keys[tokenKey] == "good", "good token is saved")
        calls.removeAll()

        let inbox = await github.run("github_inbox", [:])
        let first = (inbox["notifications"] as? [JSON])?.first
        check(first?["ref"] as? String == "acme/app#42" && first?["reason"] as? String == "review_requested", "inbox")
        check(calls.first?.auth == "Bearer good", "saved token wins over the CLI")

        let work = await github.run("github_my_work", [:])
        check((work["review_requested"] as? [JSON])?.first?["kind"] as? String == "pull request"
              && (work["assigned_issues"] as? [JSON])?.first?["ref"] as? String == "acme/app#7", "my work")

        let read = await github.run("github_read", ["ref": "acme/app#42"])
        check(read["kind"] as? String == "pull request" && read["ci"] as? String == "failing"
              && (read["latest_comments"] as? [JSON])?.count == 1 && read["branches"] as? String == "fix-login → main", "read pull request")

        calls.removeAll()
        let ask = await github.run("github_comment", ["ref": "acme/app#42", "text": "Thanks!"])
        check(ask["ask"] != nil && calls.allSatisfy { $0.method != "POST" }, "comment asks first")
        let early = await github.run("github_comment", ["ref": "acme/app#42", "text": "Thanks!"])
        check(early["ask"] != nil && calls.allSatisfy { $0.method != "POST" }, "no post without the user answering")
        clock += 5
        turn = clock + 1
        let posted = await github.run("github_comment", ["ref": "acme/app#42", "text": "Thanks!"])
        check(posted["done"] != nil && calls.last?.method == "POST" && calls.last?.body?["body"] as? String == "Thanks!", "comment posts after yes")
        let changed = await github.run("github_comment", ["ref": "acme/app#42", "text": "Other"])
        check(changed["ask"] != nil, "different text asks again")

        let missing = await github.run("github_read", ["ref": "acme/app#999"])
        check((missing["error"] as? String)?.contains("can't see it") == true, "404 explained")

        await github.disconnect()
        check(keys[tokenKey] == nil, "disconnect clears the token")
        print("github selftest: \(ok ? "passed" : "failed")")
        return ok
    }
}
