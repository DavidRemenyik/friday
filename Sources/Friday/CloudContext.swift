import CryptoKit
import Foundation
import FridayChat
import FridayUI
import Security

@MainActor
final class CloudContext: ObservableObject {
    static let shared = CloudContext()

    struct AgentToken: Identifiable {
        let id: String
        let name: String
        let write: Bool
        let expires: Date?
    }

    struct AuditEvent: Identifiable {
        let id: Int
        let at: Date?
        let client: String
        let tool: String
    }

    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "cloudContext")
    @Published private(set) var syncing = false
    @Published private(set) var lastSync: Date?
    @Published private(set) var digest: String?
    @Published private(set) var failure: String?
    @Published private(set) var tokens: [AgentToken] = []
    @Published private(set) var audit: [AuditEvent] = []

    private struct State: Codable {
        let uid: String
        var digest: String?
        var synced: Double?
        var hashes: [String: String] = [:]
    }

    private struct Record: Sendable {
        let id: String
        let plain: Data
        let hash: String
        let deleteAfter: Int?
    }

    private struct Change {
        let id: String
        let sealed: String?
        let hash: String?
        let deleteAfter: Int?
    }

    private nonisolated static let issuer = "https://confidentialcomputing.googleapis.com"
    private nonisolated static let week = 7 * 86_400.0
    private let keyFile = Config.home.appendingPathComponent("vault.key")
    private let stateFile = Config.home.appendingPathComponent("cloud-sync.json")
    private let trust = TrustWatch()
    private lazy var session = URLSession(configuration: .ephemeral, delegate: trust, delegateQueue: nil)
    private var state: State?
    private var timer: Timer?
    private var inboxTimer: Timer?
    private var running: Task<Void, Never>?
    private var prefsPush: Task<Void, Never>?

    private init() {
        state = (try? Data(contentsOf: stateFile)).flatMap { try? JSONDecoder().decode(State.self, from: $0) }
        digest = state?.digest
        lastSync = state?.synced.map(Date.init(timeIntervalSince1970:))
    }

    var statusText: String {
        if let failure { return failure }
        if !enabled { return "Encrypted sync for the iPhone app, shared memory, phone-to-Mac tasks, and agents." }
        if syncing { return "Syncing…" }
        guard let digest, let lastSync else { return "Waiting to sync" }
        return "Verified \(digest.prefix(19)) · synced \(lastSync.formatted(.relative(presentation: .named)))"
    }

    var mcpURL: String { (Config.contextURL?.absoluteString ?? "") + "/mcp" }

    func setupCommand(_ token: String) -> String {
        "claude mcp add --transport http friday \(mcpURL) --header \"Authorization: Bearer \(token)\""
    }

    func start() { schedule() }

    func accountChanged() { schedule() }

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        failure = nil
        guard !on else {
            UserDefaults.standard.set(true, forKey: "cloudContext")
            enabled = true
            schedule()
            return
        }
        Task {
            do { try await erase() } catch { report(error) }
        }
    }

    func erase() async throws {
        running?.cancel()
        await running?.value
        _ = try await Account.shared.contextRequest("context", method: "DELETE", session: session)
        for file in [keyFile, stateFile] {
            do { try FileManager.default.removeItem(at: file) } catch CocoaError.fileNoSuchFile {}
        }
        state = nil
        digest = nil
        lastSync = nil
        tokens = []
        audit = []
        failure = nil
        UserDefaults.standard.set(false, forKey: "cloudContext")
        enabled = false
        schedule()
    }

    func loadAccess() async {
        do {
            let list = decodeJSON(try await Account.shared.contextRequest("context/tokens", session: session))?["tokens"] as? [JSON] ?? []
            tokens = list.compactMap { item in
                guard let id = item["id"] as? String, let name = item["name"] as? String else { return nil }
                return AgentToken(id: id, name: name, write: item["write"] as? Bool ?? false, expires: Self.date(item["expires"]))
            }
            let events = decodeJSON(try await Account.shared.contextRequest("context/audit", session: session))?["events"] as? [JSON] ?? []
            audit = events.prefix(10).enumerated().map { index, event in
                AuditEvent(id: index, at: Self.date(event["at"]), client: event["client"] as? String ?? "",
                           tool: event["tool"] as? String ?? "")
            }
        } catch {
            report(error)
        }
    }

    func createToken(name: String, write: Bool) async throws -> String {
        let body = encodeJSON(["name": name, "tools": [String](), "write": write, "days": 365])
        let reply = decodeJSON(try await Account.shared.contextRequest("context/tokens", method: "POST", body: body, session: session))
        guard let token = reply?["token"] as? String else { throw FridayError("Cloud context did not return a token") }
        await loadAccess()
        return token
    }

    func revoke(_ id: String) async {
        let path = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id
        do {
            _ = try await Account.shared.contextRequest("context/tokens/\(path)", method: "DELETE", session: session)
            await loadAccess()
        } catch {
            report(error)
        }
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        inboxTimer?.invalidate()
        inboxTimer = nil
        guard enabled, Account.shared.isSignedIn else { return }
        let inboxInterval: TimeInterval = AgentBridge.shared.hasPhonePendingEvents ? 3 : 20
        inboxTimer = Timer.scheduledTimer(withTimeInterval: inboxInterval, repeats: true) { _ in
            Task { @MainActor in CloudContext.shared.pullSoon() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
            Task { @MainActor in CloudContext.shared.syncSoon() }
        }
        syncSoon()
    }

    func refreshInboxCadence() {
        guard enabled, Account.shared.isSignedIn else { return }
        inboxTimer?.invalidate()
        let interval: TimeInterval = AgentBridge.shared.hasPhonePendingEvents ? 3 : 20
        inboxTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            Task { @MainActor in CloudContext.shared.pullSoon() }
        }
    }

    private func pullSoon() {
        guard running == nil, enabled, Account.shared.isSignedIn, state?.digest != nil else { return }
        running = Task {
            do {
                try await pullInbox(vaultKey(), uid())
                try? await syncPreferences()
            } catch is CancellationError {} catch {
                Log.write("cloud context: inbox: \(error.localizedDescription)")
            }
            running = nil
        }
    }

    func pushPreferencesSoon() {
        guard enabled, Account.shared.isSignedIn, state?.digest != nil else { return }
        prefsPush?.cancel()
        prefsPush = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            do {
                try await pushPreferences(FaceSettings.current())
            } catch is CancellationError {} catch {
                Log.write("cloud context: preferences: \(error.localizedDescription)")
            }
        }
    }

    func syncPreferences() async throws {
        let local = FaceSettings.current()
        do {
            let data = try await Account.shared.contextRequest("context/preferences", session: session)
            let remote = try JSONDecoder().decode(FacePreferences.self, from: data)
            if remote.updated > local.updated {
                FaceSettings.applyRemote(remote)
            } else if local.updated > remote.updated {
                try await pushPreferences(local)
            }
        } catch let error as FridayError where error.status == 404 {
            var seed = local
            if seed.updated == 0 {
                seed.updated = Date().timeIntervalSince1970
                FaceSettings.save(seed)
            }
            try await pushPreferences(seed)
        }
    }

    private func pushPreferences(_ prefs: FacePreferences) async throws {
        struct Reply: Decodable { let preferences: FacePreferences }
        let body = try JSONEncoder().encode(prefs)
        let data = try await Account.shared.contextRequest("context/preferences", method: "PUT", body: body, session: session)
        if let reply = try? JSONDecoder().decode(Reply.self, from: data) {
            FaceSettings.applyRemote(reply.preferences)
        }
    }

    private func syncSoon() {
        guard running == nil, enabled, Account.shared.isSignedIn else { return }
        running = Task {
            do { try await sync() } catch is CancellationError {} catch { report(error) }
            running = nil
        }
    }

    private func report(_ error: Error) {
        failure = error.localizedDescription
        Log.write("cloud context: \(error.localizedDescription)")
    }

    func sync() async throws {
        syncing = true
        defer { syncing = false }
        let key = try vaultKey()
        let uid = try await uid()
        if state?.uid != uid { state = nil }
        do {
            try await push(key, uid)
        } catch let error as FridayError where error.status == 409 {
            state?.digest = nil
            try await push(key, uid)
        }
        failure = nil
    }

    private func push(_ key: SymmetricKey, _ uid: String) async throws {
        var current = state ?? State(uid: uid)
        if current.digest == nil {
            current.digest = try await releaseKey(key)
            digest = current.digest
        }
        if state == nil {
            let ids = decodeJSON(try await Account.shared.contextRequest("context/ids", session: session))?["ids"] as? [String] ?? []
            current.hashes = Dictionary(ids.filter { !$0.hasPrefix("chat:") && $0 != "preferences" }.map { ($0, "") }, uniquingKeysWith: { first, _ in first })
        }
        state = current
        try save()
        try await pullInbox(key, uid)
        do {
            try await syncPreferences()
        } catch let error as FridayError where error.status == 404 {
            Log.write("cloud context: preferences route not available on server yet")
        }

        let records = await Task.detached { await Self.records() }.value
        let present = Set(records.map(\.id))
        let known = state?.hashes ?? [:]
        var changes = try records.filter { known[$0.id] != $0.hash }.map { record in
            Change(id: record.id, sealed: try Self.seal(record.plain, key, "\(uid)|\(record.id)"), hash: record.hash,
                   deleteAfter: record.deleteAfter)
        }
        changes += known.keys.filter { !present.contains($0) }.sorted().map { Change(id: $0, sealed: nil, hash: nil, deleteAfter: nil) }
        var batch: [Change] = []
        var size = 0
        for change in changes {
            let cost = change.id.utf8.count + (change.sealed?.utf8.count ?? 0) + 48
            if !batch.isEmpty, batch.count == 500 || size + cost > 3_900_000 {
                try await send(batch)
                batch = []
                size = 0
            }
            batch.append(change)
            size += cost
        }
        if !batch.isEmpty { try await send(batch) }
        let now = Date()
        state?.synced = now.timeIntervalSince1970
        try save()
        lastSync = now
    }

    private func send(_ batch: [Change]) async throws {
        let upserts: [JSON] = batch.compactMap { change in
            guard let sealed = change.sealed else { return nil }
            var item: JSON = ["id": change.id, "data": sealed]
            if let deleteAfter = change.deleteAfter { item["deleteAfter"] = deleteAfter }
            return item
        }
        let deletes = batch.filter { $0.sealed == nil }.map(\.id)
        _ = try await Account.shared.contextRequest("context/sync", method: "POST",
                                                    body: encodeJSON(["upserts": upserts, "deletes": deletes]), session: session)
        for change in batch { state?.hashes[change.id] = change.hash }
        try save()
    }

    private func pullInbox(_ key: SymmetricKey, _ uid: String) async throws {
        let items = decodeJSON(try await Account.shared.contextRequest("context/inbox", session: session))?["items"] as? [JSON] ?? []
        var handled: [String] = []
        for item in items {
            guard let id = item["id"] as? String else { continue }
            handled.append(id)
            guard let sealed = item["data"] as? String,
                  let entry = (try? Self.open(sealed, key, "\(uid)|\(id)")).flatMap(decodeJSON) else {
                Log.write("cloud context: could not open inbox item \(id)")
                continue
            }
            let tool = entry["tool"] as? String ?? ""
            if tool == "agent_reply" {
                let eventID = (entry["eventId"] as? String) ?? ""
                let mode = (entry["mode"] as? String) ?? "direct"
                let replyText = (entry["text"] as? String) ?? ""
                let sessionID = entry["sessionId"] as? String
                var parsedAnswers: [String: PromptAnswer] = [:]
                if let rawAnswers = entry["answers"] as? JSON {
                    for (k, v) in rawAnswers {
                        if let obj = v as? JSON {
                            let selected = obj["selected"] as? [String] ?? []
                            let ansText = obj["text"] as? String ?? ""
                            parsedAnswers[k] = PromptAnswer(selected: selected, text: ansText)
                        }
                    }
                }
                AgentBridge.shared.handleRemoteReply(
                    eventID: eventID,
                    mode: mode,
                    answers: parsedAnswers,
                    text: replyText,
                    sessionID: sessionID
                )
                continue
            }
            guard let text = entry["text"] as? String else { continue }
            if tool == "friday_task" {
                Subagents.shared.direct(text, casual: true, folder: AppState.shared.dropProjectPath, fromPhone: true)
                continue
            }
            guard tool == "friday_remember" else { continue }
            let kind = (entry["kind"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let title = (entry["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if Memory.shared.add(kind: kind.isEmpty ? "fact" : kind, text: text, title: title.isEmpty ? nil : title) {
                Log.write("cloud context: remembered a note from \(entry["client"] as? String ?? "an agent")")
            }
        }
        guard !handled.isEmpty else { return }
        _ = try await Account.shared.contextRequest("context/inbox/ack", method: "POST", body: encodeJSON(["ids": handled]),
                                                    session: session)
    }

    private func save() throws {
        guard let state else { return }
        try JSONEncoder().encode(state).write(to: stateFile, options: .atomic)
    }

    private func vaultKey() throws -> SymmetricKey {
        if let data = try? Data(contentsOf: keyFile), data.count == 32 { return SymmetricKey(data: data) }
        let key = SymmetricKey(size: .bits256)
        guard FileManager.default.createFile(atPath: keyFile.path, contents: key.withUnsafeBytes { Data($0) },
                                             attributes: [.posixPermissions: 0o600]) else {
            throw FridayError("Could not write vault.key")
        }
        state = nil
        try? FileManager.default.removeItem(at: stateFile)
        return key
    }

    private func uid() async throws -> String {
        let token = try await Account.shared.idToken()
        let test = token.split(separator: ":")
        if test.first == "test", test.count >= 2 { return String(test[1]) }
        guard let claims = Self.jwtPart(token, 1), let uid = claims["user_id"] as? String ?? claims["sub"] as? String,
              !uid.isEmpty else { throw FridayError("Could not read the Friday account id") }
        return uid
    }

    private func releaseKey(_ key: SymmetricKey) async throws -> String {
        let nonce = Self.base64URL(try Self.random(32))
        trust.pin(nil)
        guard let reply = decodeJSON(try await Account.shared.contextRequest("context/attest?nonce=\(nonce)", signed: false,
                                                                             session: session)),
              let token = reply["token"] as? String, let spki = (reply["publicKey"] as? String).flatMap(Self.pemBody) else {
            throw FridayError("Cloud context sent an unreadable attestation")
        }
        let leaf = trust.leaf
        if Config.contextURL?.scheme == "https", leaf == nil { throw FridayError("Cloud context TLS certificate was not seen") }
        let digest = try await Self.verify(token, nonce: nonce, publicKey: spki, leaf: leaf, digests: Config.contextDigests)
        trust.pin(leaf)
        defer { trust.pin(nil) }
        var error: Unmanaged<CFError>?
        guard let pkcs1 = Self.rsaKey(fromSPKI: spki), let kms = Self.rsaPublicKey(pkcs1),
              let wrapped = SecKeyCreateEncryptedData(kms, .rsaEncryptionOAEPSHA256, key.withUnsafeBytes { Data($0) } as CFData,
                                                      &error) as Data? else {
            throw FridayError("Could not wrap the vault key for the attested service")
        }
        _ = try await Account.shared.contextRequest("context/key", method: "PUT",
                                                    body: encodeJSON(["wrapped": wrapped.base64EncodedString()]), session: session)
        Log.write("cloud context: released the vault key to \(digest)")
        return digest
    }

    private nonisolated static func records() async -> [Record] {
        let now = Date().timeIntervalSince1970
        var items: [(String, JSON, Int?)] = [
            ("meta", ["timeZone": TimeZone.current.identifier, "weekStart": Chronicle.firstWeekday, "synced": Int(now)], nil),
            ("core", ["text": Memory.shared.core], nil),
        ]
        for note in Memory.shared.allNotes() {
            let opaque = SHA256.hash(data: Data(note.id.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
            items.append(("note:\(opaque)", ["id": note.id, "kind": note.kind, "title": note.title,
                                             "text": note.text, "updated": Int(note.updated)], nil))
        }
        for row in ActivityStore.shared.rows("SELECT level,period_key,summary_text FROM chronicle WHERE level='day' AND is_dirty=0") {
            guard let key = row["period_key"] as? Double else { continue }
            items.append(("chronicle:day:\(Int(key))",
                          ["level": "day", "period_key": Int(key), "summary_text": row["summary_text"] ?? ""], nil))
        }
        for row in ActivityStore.shared.rows("""
            SELECT snapshot_id AS id,app,window_title AS title,url,focused_role,focused_name,captured_at,last_seen_at,content
            FROM snapshots WHERE last_seen_at>=? ORDER BY snapshot_id
            """, [now - week]) {
            guard let id = row["id"] as? Int, let seen = row["last_seen_at"] as? Double else { continue }
            items.append(("snapshot:\(id)", row, Int(seen + week)))
        }
        return items.map { id, value, deleteAfter in
            let plain = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data("{}".utf8)
            return Record(id: id, plain: plain, hash: SHA256.hash(data: plain).map { String(format: "%02x", $0) }.joined(),
                          deleteAfter: deleteAfter)
        }
    }

    private nonisolated static func seal(_ plain: Data, _ key: SymmetricKey, _ aad: String) throws -> String {
        guard let combined = try AES.GCM.seal(plain, using: key, authenticating: Data(aad.utf8)).combined else {
            throw FridayError("Could not seal a cloud record")
        }
        return combined.base64EncodedString()
    }

    private nonisolated static func open(_ text: String, _ key: SymmetricKey, _ aad: String) throws -> Data {
        guard let data = Data(base64Encoded: text) else { throw FridayError("Cloud record is not base64") }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: Data(aad.utf8))
    }

    private nonisolated static func verify(_ token: String, nonce: String, publicKey: Data, leaf: String?,
                                           digests: Set<String>) async throws -> String {
        func reject(_ reason: String) -> FridayError { FridayError("Cloud context attestation rejected: \(reason)") }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let header = jwtPart(token, 0), let claims = jwtPart(token, 1),
              let signature = base64URLDecode(parts[2]), header["alg"] as? String == "RS256" else { throw reject("malformed token") }
        let kid = header["kid"] as? String
        let keys = try await attestationKeys().filter { $0["kty"] as? String == "RSA" && (kid == nil || $0["kid"] as? String == kid) }
        let signed = Data("\(parts[0]).\(parts[1])".utf8)
        guard keys.contains(where: { jwk in
            guard let n = (jwk["n"] as? String).flatMap(base64URLDecode), let e = (jwk["e"] as? String).flatMap(base64URLDecode),
                  let key = rsaPublicKey(der(0x30, integer(n) + integer(e))) else { return false }
            return SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, signed as CFData, signature as CFData, nil)
        }) else { throw reject("signature does not match the attestation keys") }
        let now = Date().timeIntervalSince1970
        guard let expires = claims["exp"] as? Double, expires > now else { throw reject("token expired") }
        if let notBefore = claims["nbf"] as? Double, notBefore > now + 60 { throw reject("token not yet valid") }
        guard claims["iss"] as? String == issuer else { throw reject("wrong issuer") }
        func trimmed(_ text: String) -> String { text.hasSuffix("/") ? String(text.dropLast()) : text }
        let base = trimmed(Config.contextURL?.absoluteString ?? "")
        let audience = claims["aud"] as? [String] ?? [claims["aud"] as? String].compactMap { $0 }
        guard !base.isEmpty, audience.contains(where: { trimmed($0) == base }) else { throw reject("wrong audience") }
        guard claims["swname"] as? String == "CONFIDENTIAL_SPACE" else { throw reject("not Confidential Space") }
        guard claims["dbgstat"] as? String == "disabled-since-boot" else { throw reject("debugging is enabled") }
        guard let digest = ((claims["submods"] as? JSON)?["container"] as? JSON)?["image_digest"] as? String,
              digests.contains(digest) else { throw reject("image digest is not a released build") }
        let nonces = claims["eat_nonce"] as? [String] ?? [claims["eat_nonce"] as? String].compactMap { $0 }
        let expected = [nonce, base64URL(SHA256.hash(data: publicKey))] + (leaf.map { [$0] } ?? [])
        guard nonces.count <= 3, Array(nonces.prefix(expected.count)) == expected else { throw reject("nonce does not match") }
        return digest
    }

    private nonisolated static func attestationKeys() async throws -> [JSON] {
        var source = Config.contextAttestationJWKS
        if source == nil, let discovery = URL(string: issuer + "/.well-known/openid-configuration") {
            source = (try await fetchJSON(discovery)["jwks_uri"] as? String).flatMap(URL.init(string:))
        }
        guard let source, source.scheme == "https" || Config.contextTestOverrides else {
            throw FridayError("Cloud context attestation keys are unavailable")
        }
        return try await fetchJSON(source)["keys"] as? [JSON] ?? []
    }

    private nonisolated static func fetchJSON(_ url: URL) async throws -> JSON {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let json = decodeJSON(data) else {
            throw FridayError("Could not read \(url.host ?? "the attestation keys")")
        }
        return json
    }

    private nonisolated static func rsaPublicKey(_ pkcs1: [UInt8]) -> SecKey? {
        SecKeyCreateWithData(Data(pkcs1) as CFData,
                             [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil)
    }

    private nonisolated static func der(_ tag: UInt8, _ body: [UInt8]) -> [UInt8] {
        guard body.count >= 0x80 else { return [tag, UInt8(body.count)] + body }
        let length = withUnsafeBytes(of: UInt32(body.count).bigEndian, Array.init).drop { $0 == 0 }
        return [tag, 0x80 | UInt8(length.count)] + length + body
    }

    private nonisolated static func integer(_ bytes: Data) -> [UInt8] {
        let value = Array(bytes.drop { $0 == 0 })
        return der(0x02, (value.first ?? 0x80) >= 0x80 ? [0] + value : value)
    }

    private nonisolated static func elements(_ bytes: ArraySlice<UInt8>) -> [(tag: UInt8, whole: ArraySlice<UInt8>, body: ArraySlice<UInt8>)]? {
        var result: [(tag: UInt8, whole: ArraySlice<UInt8>, body: ArraySlice<UInt8>)] = []
        var index = bytes.startIndex
        while index < bytes.endIndex {
            guard bytes.endIndex - index >= 2 else { return nil }
            var length = Int(bytes[index + 1]), header = 2
            if length >= 0x80 {
                let count = length - 0x80
                guard (1...4).contains(count), bytes.endIndex - index >= 2 + count else { return nil }
                length = bytes[(index + 2)..<(index + 2 + count)].reduce(0) { $0 << 8 | Int($1) }
                header += count
            }
            let end = index + header + length
            guard end <= bytes.endIndex else { return nil }
            result.append((bytes[index], bytes[index..<end], bytes[(index + header)..<end]))
            index = end
        }
        return result
    }

    private nonisolated static func rsaKey(fromSPKI spki: Data) -> [UInt8]? {
        guard let outer = elements(ArraySlice([UInt8](spki)))?.first, outer.tag == 0x30,
              let parts = elements(outer.body), parts.count == 2, parts[1].tag == 0x03 else { return nil }
        return Array(parts[1].body.dropFirst())
    }

    nonisolated static func spkiHash(_ certificate: SecCertificate) -> String? {
        let bytes = ArraySlice([UInt8](SecCertificateCopyData(certificate) as Data))
        guard let outer = elements(bytes)?.first, let tbs = elements(outer.body)?.first, let fields = elements(tbs.body) else { return nil }
        let offset = fields.first?.tag == 0xA0 ? 1 : 0
        guard fields.count > offset + 5 else { return nil }
        return base64URL(SHA256.hash(data: Data(fields[offset + 5].whole)))
    }

    private nonisolated static func pemBody(_ pem: String) -> Data? {
        Data(base64Encoded: pem.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("-----") }.joined())
    }

    private nonisolated static func jwtPart(_ token: String, _ index: Int) -> JSON? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        return base64URLDecode(String(parts[index])).flatMap(decodeJSON)
    }

    private nonisolated static func base64URL<Bytes: Sequence>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private nonisolated static func base64URLDecode(_ text: String) -> Data? {
        var value = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        value += String(repeating: "=", count: (4 - value.count % 4) % 4)
        return Data(base64Encoded: value)
    }

    private nonisolated static func random(_ count: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else { throw FridayError("No secure random bytes") }
        return bytes
    }

    private static func date(_ value: Any?) -> Date? {
        if let number = value as? Double { return Date(timeIntervalSince1970: number > 1e11 ? number / 1000 : number) }
        guard let text = value as? String else { return nil }
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return precise.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    static func selftest() async -> Bool {
        func fail(_ reason: String) -> Bool {
            print("Cloud context selftest: \(reason)")
            return false
        }
        guard Config.contextTestOverrides, let base = Config.contextURL else {
            return fail("needs a debug build and -contextURL")
        }
        guard Account.shared.isSignedIn else { return fail("needs -contextTestIdentity test:<uid>:<email>, or account.json for https") }
        if base.scheme == "http" {
            UserDefaults.standard.register(defaults: ["contextAttestationJWKS": base.absoluteString + "/test/jwks"])
        }
        let cloud = shared
        do {
            let nonce = base64URL(try random(32))
            guard let reply = decodeJSON(try await Account.shared.contextRequest("context/attest?nonce=\(nonce)", signed: false,
                                                                                 session: cloud.session)),
                  let token = reply["token"] as? String, let spki = (reply["publicKey"] as? String).flatMap(pemBody),
                  let served = reply["imageDigest"] as? String else { return fail("unreadable attestation reply") }
            let unknown: Set<String> = [String(served.dropLast()) + (served.hasSuffix("0") ? "1" : "0")]
            if (try? await verify(token, nonce: nonce, publicKey: spki, leaf: nil, digests: unknown)) != nil {
                return fail("accepted an unknown image digest")
            }
            let other = base64URL(try random(32))
            if (try? await verify(token, nonce: other, publicKey: spki, leaf: nil, digests: [served])) != nil {
                return fail("accepted a token for another nonce")
            }
            guard try await verify(token, nonce: nonce, publicKey: spki, leaf: nil, digests: [served]) == served else {
                return fail("rejected a good token")
            }
            print("Cloud context selftest: bad digest and bad nonce rejected, \(served) accepted")
            UserDefaults.standard.register(defaults: ["contextDigests": [served]])

            let marker = "cloudcheck\(UUID().uuidString.prefix(8).lowercased())"
            Memory.shared.add(kind: "fact", text: "The \(marker) record reached the cloud.")
            try await cloud.sync()
            let reader = try await cloud.createToken(name: "selftest read", write: false)
            guard try await mcp(base, reader, "friday_recall", ["query": marker]).contains(marker) else {
                return fail("friday_recall over /mcp did not return the synced memory")
            }
            print("Cloud context selftest: friday_recall returned the synced memory")
            let note = "Remote \(marker) note from an agent."
            let writer = try await cloud.createToken(name: "selftest write", write: true)
            _ = try await mcp(base, writer, "friday_remember", ["text": note])
            try await cloud.sync()
            guard Memory.shared.search(marker, limit: 20).contains(where: { $0.text == note }) else {
                return fail("the friday_remember note was not merged into memory")
            }
            print("Cloud context selftest: friday_remember merged into memory")
            let chat = UUID().uuidString.lowercased()
            _ = try await Account.shared.contextRequest("context/chats/\(chat)", method: "PUT",
                                                        body: encodeJSON(["title": marker, "updated": 1, "messages": [JSON]()]),
                                                        session: cloud.session)
            cloud.state = nil
            try await cloud.sync()
            let kept = decodeJSON(try await Account.shared.contextRequest("context/chats", session: cloud.session))?["chats"] as? [JSON] ?? []
            guard kept.contains(where: { $0["id"] as? String == chat }) else {
                return fail("a sync from a fresh state deleted a chat written by another device")
            }
            print("Cloud context selftest: a chat from another device survived a fresh sync")
            let previousFace = FaceSettings.current()
            defer { FaceSettings.save(previousFace) }
            let remoteFace = FacePreferences(avatar: .glow, color: .sky, mood: .calm, updated: Date().timeIntervalSince1970 + 60)
            _ = try await Account.shared.contextRequest("context/preferences", method: "PUT",
                                                        body: try JSONEncoder().encode(remoteFace), session: cloud.session)
            cloud.state = nil
            try await cloud.sync()
            guard FaceSettings.current() == remoteFace else {
                return fail("preferences written by another device did not survive fresh sync or apply locally")
            }
            print("Cloud context selftest: face preferences synced across devices and survived fresh sync")
            let errand = "Open the \(marker) report"
            Config.relayAutomatic = false
            let consent = Subagents.shared.consent
            var asked = ""
            Subagents.shared.consent = { question, _ in
                asked = question
                return false
            }
            _ = try await Account.shared.contextRequest("context/task", method: "POST", body: encodeJSON(["text": errand]),
                                                        session: cloud.session)
            try await cloud.sync()
            await Subagents.shared.idle()
            Subagents.shared.consent = consent
            guard asked.contains(errand), Subagents.shared.jobs.isEmpty else { return fail("a task from another device did not wait for approval") }
            print("Cloud context selftest: a task from another device waits for approval")
            try await cloud.erase()
            return !FileManager.default.fileExists(atPath: cloud.keyFile.path)
                && !FileManager.default.fileExists(atPath: cloud.stateFile.path)
        } catch {
            return fail(error.localizedDescription)
        }
    }

    private static func mcp(_ base: URL, _ token: String, _ tool: String, _ arguments: JSON) async throws -> String {
        var request = URLRequest(url: base.appendingPathComponent("mcp"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = encodeJSON(["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                       "params": ["name": tool, "arguments": arguments,
                                                  "_meta": [MCPWire.prefix + "protocolVersion": MCPWire.current]] as JSON])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let result = decodeJSON(data)?["result"] as? JSON,
              result["isError"] as? Bool != true else {
            throw FridayError("\(tool) over /mcp failed: \(String(decoding: data.prefix(300), as: UTF8.self))")
        }
        return String(decoding: encodeJSON(result), as: UTF8.self)
    }
}

private final class TrustWatch: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: String?
    private var pinned: String?

    var leaf: String? { lock.withLock { seen } }

    func pin(_ hash: String?) { lock.withLock { pinned = hash } }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else { return completionHandler(.performDefaultHandling, nil) }
        guard SecTrustEvaluateWithError(trust, nil),
              let certificate = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              let hash = CloudContext.spkiHash(certificate) else { return completionHandler(.cancelAuthenticationChallenge, nil) }
        let allowed = lock.withLock { () -> Bool in
            if let pinned, pinned != hash { return false }
            seen = hash
            return true
        }
        completionHandler(allowed ? .useCredential : .cancelAuthenticationChallenge, allowed ? URLCredential(trust: trust) : nil)
    }
}
