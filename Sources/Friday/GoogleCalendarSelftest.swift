import Foundation

/// Unit checks against a fake Google: nothing leaves the Mac.
extension GoogleCalendar {
    @MainActor
    static func selftest() async -> Bool {
        var ok = true
        func check(_ condition: Bool, _ label: String) {
            print("google-calendar: \(condition ? "ok" : "FAILED") \(label)")
            ok = ok && condition
        }
        let calendar = GoogleCalendar()
        let london = TimeZone(identifier: "Europe/London")!
        calendar.zone = london
        var clock = ISO8601DateFormatter().date(from: "2026-12-02T12:00:00Z")!
        var turn = Date.distantPast
        calendar.now = { clock }
        calendar.lastTurn = { turn }
        var keys = [scoped(clientIDKey, "example.com"): "client", domainsKey: "example.com", scoped(refreshKey, "ada@example.com"): "refresh", accountsKey: "ada@example.com"]
        calendar.secret = { keys[$0] }
        calendar.store = { keys[$1] = $0 }

        var events: [String: JSON] = [
            "gym": ["id": "gym", "summary": "Prepare for a meeting",
                     "start": ["dateTime": "2026-12-10T08:30:00Z", "timeZone": "Europe/London"], "end": ["dateTime": "2026-12-10T09:00:00Z", "timeZone": "Europe/London"],
                     "attendees": [["email": "ada@example.com", "self": true]]],
            "sam": ["id": "sam", "summary": "Coffee with Sam",
                      "start": ["dateTime": "2026-12-07T15:00:00Z"], "end": ["dateTime": "2026-12-07T15:30:00Z"],
                      "attendees": [["email": "ada@example.com", "self": true], ["email": "sam@example.net", "displayName": "Sam", "responseStatus": "tentative", "organizer": true]],
                      "organizer": ["email": "sam@example.net", "displayName": "Sam"], "location": "Monmouth, Borough",
                      "hangoutLink": "https://meet.google.com/abc-defg-hij", "description": "<p>Agenda:</p><ul><li>Q1 plan &amp; budget</li></ul>"],
            "sync": ["id": "sync", "summary": "Weekly sync",
                       "start": ["dateTime": "2026-12-07T15:00:00Z"], "end": ["dateTime": "2026-12-07T15:45:00Z"]],
        ]
        var calls: [(method: String, path: String, query: String, body: JSON?)] = []
        calendar.http = { request in
            let url = request.url!
            if url.host == "oauth2.googleapis.com" { return (encodeJSON(["access_token": "token", "expires_in": 3600]), 200) }
            let path = url.path.replacingOccurrences(of: "/calendar/v3/calendars/primary/", with: "")
            let body = request.httpBody.flatMap(decodeJSON)
            calls.append((request.httpMethod ?? "GET", path, url.query ?? "", body))
            if path == "events" {
                let query = url.query ?? ""
                let list = events.values.filter { event in
                    guard let q = URLComponents(string: "x?" + query)?.queryItems?.first(where: { $0.name == "q" })?.value else { return true }
                    return ((event["summary"] as? String) ?? "").lowercased().contains(q.lowercased())
                }.sorted { ($0["id"] as! String) < ($1["id"] as! String) }
                return (encodeJSON(["items": list]), 200)
            }
            let id = String(path.dropFirst("events/".count))
            guard var event = events[id] else { return (encodeJSON(["error": ["message": "Not Found"]]), 404) }
            switch request.httpMethod {
            case "PATCH":
                for (key, value) in body ?? [:] { event[key] = value }
                events[id] = event
                return (encodeJSON(event), 200)
            case "DELETE":
                events[id] = nil
                return (Data(), 204)
            default: return (encodeJSON(event), 200)
            }
        }
        func say() { turn = clock.addingTimeInterval(1); clock = clock.addingTimeInterval(2) }

        // 1. "No, call it Gym" after a booking: found as the last opened form, renamed at once.
        CalendarEvent.lastOpened = ("Prepare for a meeting", ISO8601DateFormatter().date(from: "2026-12-10T08:30:00Z")!, "ada@example.com")
        let last = await calendar.run("calendar_find", ["last": true])
        let lastID = ((last["events"] as? [JSON])?.first?["id"] as? String) ?? ""
        check(lastID == "gym", "\"change it\" finds the event the form made")
        let renamed = await calendar.run("calendar_change", ["id": "gym", "title": "Gym"])
        check(renamed["done"] != nil && (events["gym"]?["summary"] as? String) == "Gym", "a rename with no guests saves at once")
        check(calls.last?.query.contains("sendUpdates=none") == true, "a rename sends no email")
        check(calls.last?.body?["start"] == nil, "a rename leaves the time alone")

        // 2. Move: asks first, saves only after the user spoke, keeps the length.
        let move: JSON = ["id": "gym", "start": "2026-12-10T10:00"]
        let first = await calendar.run("calendar_change", move)
        check(first["ask"] != nil && first["done"] == nil, "a move asks first: \(first["ask"] ?? "")")
        check(((events["gym"]?["start"] as? JSON)?["dateTime"] as? String) == "2026-12-10T08:30:00Z", "nothing moved before the yes")
        let tooSoon = await calendar.run("calendar_change", move)
        check(tooSoon["done"] == nil, "calling again without the user speaking still doesn't move it")
        say()
        let moved = await calendar.run("calendar_change", move)
        let start = ((events["gym"]?["start"] as? JSON)?["dateTime"] as? String) ?? ""
        let end = ((events["gym"]?["end"] as? JSON)?["dateTime"] as? String) ?? ""
        check(moved["done"] != nil && start.hasPrefix("2026-12-10T10:00:00") && end.hasPrefix("2026-12-10T10:30:00"), "after a yes it moves to 10:00 and keeps 30 minutes (\(start) to \(end))")
        let other = await calendar.run("calendar_change", ["id": "gym", "start": "2026-12-10T11:00"])
        check(other["ask"] != nil, "a different move asks again")

        // 3. Find by person, then a move on an event with a guest needs the email answer.
        let byPerson = await calendar.run("calendar_find", ["guest": "sam", "day": "2026-12-07"])
        check(((byPerson["events"] as? [JSON]) ?? []).map { $0["id"] as? String } == ["sam"], "found by guest name")
        let details = (byPerson["events"] as? [JSON])?.first ?? [:]
        check((details["guests"] as? [String]) == ["Sam (sam@example.net), maybe, organizer"] && (details["organizer"] as? String) == "Sam (sam@example.net)", "guests carry name, email and reply: \(details["guests"] ?? "")")
        check((details["location"] as? String) == "Monmouth, Borough" && (details["call_link"] as? String) == "https://meet.google.com/abc-defg-hij", "location and call link")
        check((details["description"] as? String) == "Agenda:\nQ1 plan & budget", "description as plain text: \(details["description"] ?? "")")
        let push: JSON = ["id": "sam", "start": "2026-12-07T15:30"]
        let ask = await calendar.run("calendar_change", push)
        check(((ask["ask"] as? String) ?? "").contains("sam@example.net"), "the question names the guest: \(ask["ask"] ?? "")")
        say()
        let noAnswer = await calendar.run("calendar_change", push)
        check(noAnswer["done"] == nil && noAnswer["error"] != nil, "with a guest it needs notify before saving")
        var withNo = push
        withNo["notify"] = false
        let pushed = await calendar.run("calendar_change", withNo)
        check(pushed["done"] != nil && calls.last?.query.contains("sendUpdates=none") == true, "a no saves without emailing Sam")
        let rename = await calendar.run("calendar_change", ["id": "sam", "title": "Coffee"])
        check(rename["ask"] != nil, "even a rename asks when there are guests")

        // 4. Delete asks, then deletes after a yes.
        let del = await calendar.run("calendar_delete", ["id": "gym"])
        check(del["ask"] != nil && events["gym"] != nil, "delete asks first")
        say()
        let deleted = await calendar.run("calendar_delete", ["id": "gym"])
        check(deleted["done"] != nil && events["gym"] == nil, "deleted after a yes")

        // 5. Several matches are listed, not picked.
        let several = await calendar.run("calendar_find", ["day": "2026-12-07"])
        check(((several["events"] as? [JSON]) ?? []).count == 2 && several["note"] != nil, "two events that day: both listed with a note to ask")

        // The Connections page's Disconnect forgets the sign-in.
        check(calendar.connected && calendar.hasClient, "connected before disconnect")
        await calendar.disconnect("ada@example.com")
        check(!calendar.connected && (keys[scoped(refreshKey, "ada@example.com")] ?? "").isEmpty && calendar.accounts.isEmpty && calendar.hasClient, "disconnect clears the sign-in, keeps the client")

        // 6. Not connected: points at the screen route.
        let off = await calendar.run("calendar_find", ["last": true])
        check(((off["error"] as? String) ?? "").contains("calendar_day"), "not connected says to use calendar_day")

        let link = CalendarEvent.dayLink(day: "2026-12-10", account: "Ada@Example.com")
        check(link == "https://calendar.google.com/calendar/r/day/2026/12/10?authuser=ada%40example.com", "day link: \(link ?? "nil")")
        check(CalendarEvent.dayLink(day: "10 Dec", account: "a@b.com") == nil, "bad day refused")
        return ok
    }
}

extension GoogleCalendar {
    /// Live check against the first connected calendar, no guests, no model calls: makes "Friday test"
    /// tomorrow at 09:00, finds it, renames it, moves it (with a pretend yes), deletes it, checking each step.
    @MainActor
    static func liveSelftest() async -> Bool {
        let calendar = GoogleCalendar.shared
        guard !calendar.accounts.isEmpty else { print("google-calendar-live: not connected"); return false }
        var ok = true
        func check(_ condition: Bool, _ label: String) {
            print("google-calendar-live: \(condition ? "ok" : "FAILED") \(label)")
            ok = ok && condition
        }
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        let tomorrow = day.string(from: Date().addingTimeInterval(86_400))
        guard let start = calendar.parseLocal(tomorrow + "T09:00") else { return false }
        let created: JSON
        do {
            created = try await calendar.insertForTest(title: "Friday test", start: start, minutes: 30, on: calendar.accounts[0])
        } catch {
            print("google-calendar-live: could not create the test event: \(error.localizedDescription)")
            return false
        }
        let id = created["id"] as? String ?? ""
        check(!id.isEmpty, "test event created")
        let found = await calendar.run("calendar_find", ["query": "Friday test", "day": tomorrow])
        check(((found["events"] as? [JSON]) ?? []).contains { $0["id"] as? String == id }, "found by title and day")
        let renamed = await calendar.run("calendar_change", ["id": id, "title": "Friday test renamed"])
        check(renamed["done"] != nil, "renamed at once: \(renamed["done"] ?? renamed["error"] ?? "")")
        let move: JSON = ["id": id, "start": tomorrow + "T10:00"]
        let ask = await calendar.run("calendar_change", move)
        check(ask["ask"] != nil, "move asks first")
        UserTurns.heard()
        let moved = await calendar.run("calendar_change", move)
        check(((moved["event"] as? JSON)?["when"] as? String)?.contains("10:00 to 10:30") == true, "moved to 10:00, still 30 minutes: \(moved["event"] ?? moved["error"] ?? "")")
        let last = await calendar.run("calendar_find", ["last": true])
        check(((last["events"] as? [JSON])?.first?["id"] as? String) == id, "\"change it\" finds it")
        _ = await calendar.run("calendar_delete", ["id": id])
        UserTurns.heard()
        let deleted = await calendar.run("calendar_delete", ["id": id])
        check(deleted["done"] != nil, "deleted: \(deleted["done"] ?? deleted["error"] ?? "")")
        return ok
    }

    func parseLocal(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return formatter.date(from: value)
    }
}

extension GoogleCalendar {
    /// Unit checks against a fake Google: booking reads back first and saves only after the user spoke.
    @MainActor
    static func bookSelftest() async -> Bool {
        var ok = true
        func check(_ condition: Bool, _ label: String) {
            print("calendar-book: \(condition ? "ok" : "FAILED") \(label)")
            ok = ok && condition
        }
        let calendar = GoogleCalendar()
        let london = TimeZone(identifier: "Europe/London")!
        calendar.zone = london
        var clock = ISO8601DateFormatter().date(from: "2026-12-02T12:00:00Z")!
        var turn = Date.distantPast
        calendar.now = { clock }
        calendar.lastTurn = { turn }
        let keys = [scoped(clientIDKey, "example.com"): "client", domainsKey: "example.com", scoped(refreshKey, "ada@example.com"): "refresh", accountsKey: "ada@example.com"]
        calendar.secret = { keys[$0] }
        var made: [(query: String, body: JSON)] = []
        calendar.http = { request in
            let url = request.url!
            if url.host == "oauth2.googleapis.com" { return (encodeJSON(["access_token": "token", "expires_in": 3600]), 200) }
            if request.httpMethod == "POST" {
                var event = request.httpBody.flatMap(decodeJSON) ?? [:]
                made.append((url.query ?? "", event))
                event["id"] = "new\(made.count)"
                return (encodeJSON(event), 200)
            }
            return (encodeJSON(["summary": "ada@example.com", "items": []]), 200)
        }
        func say() { turn = clock.addingTimeInterval(1); clock = clock.addingTimeInterval(2) }
        let gym: JSON = ["title": "Gym", "start": "2026-12-10T08:30", "account": "ada@example.com"]

        // 1. Read back first, title first, nothing saved.
        let first = await calendar.book(gym)
        check((first["ask"] as? String) == "Gym, Thursday 10 December, 8:30 to 9:00. Save it?", "read-back: \(first["ask"] ?? first["error"] ?? "")")
        check(made.isEmpty, "nothing saved on the first call")
        // 2. No yes yet: calling again straight away still saves nothing.
        let tooSoon = await calendar.book(gym)
        check(tooSoon["done"] == nil && made.isEmpty, "no save without the user speaking")
        // After the user spoke: saved once, 30 minutes, no description, no email.
        say()
        let saved = await calendar.book(gym)
        let body = made.first?.body ?? [:]
        check(saved["done"] != nil && made.count == 1, "saved after a yes: \(saved["done"] ?? saved["error"] ?? "")")
        check((body["summary"] as? String) == "Gym" && body["description"] == nil && body["attendees"] == nil, "title Gym, no description, no guests")
        check(((body["start"] as? JSON)?["dateTime"] as? String) == "2026-12-10T08:30:00Z" && ((body["end"] as? JSON)?["dateTime"] as? String) == "2026-12-10T09:00:00Z", "8:30 to 9:00 London")
        check(made.first?.query.contains("sendUpdates=none") == true, "no email")
        check(calendar.lastEvent?.id == "new1", "remembered for \"change it\"")

        // 3. A correction is a new draft: read back again, the old one can't be saved by the yes.
        let lunch: JSON = ["title": "Lunch with Max", "start": "2026-12-03T13:00", "account": "ada@example.com"]
        _ = await calendar.book(lunch)
        var later = lunch
        later["start"] = "2026-12-03T13:30"
        say()
        let corrected = await calendar.book(later)
        check(((corrected["ask"] as? String) ?? "").contains("13:30") && made.count == 1, "a correction reads back the new time: \(corrected["ask"] ?? "")")
        say()
        _ = await calendar.book(later)
        check(made.count == 2 && (((made.last?.body["start"] as? JSON)?["dateTime"] as? String) ?? "").hasPrefix("2026-12-03T13:30"), "saved at 13:30 after a yes")

        // 5. Guests: asks about the invitation, needs notify, a no saves without email.
        let coffee: JSON = ["title": "Coffee with Sam", "start": "2026-12-07T15:00", "account": "ada@example.com", "guests": "sam@example.net"]
        let ask = await calendar.book(coffee)
        check(((ask["ask"] as? String) ?? "").contains("with sam@example.net") && ((ask["ask"] as? String) ?? "").contains("send them an email"), "asks about the invitation: \(ask["ask"] ?? "")")
        say()
        let noAnswer = await calendar.book(coffee)
        check(noAnswer["done"] == nil && made.count == 2, "with a guest it needs notify")
        var no = coffee
        no["notify"] = false
        let quiet = await calendar.book(no)
        check(quiet["done"] != nil && made.last?.query.contains("sendUpdates=none") == true && (made.last?.body["attendees"] as? [JSON])?.count == 1, "a no saves with Sam on it and no email")

        // 6. Location kept apart from the title.
        let dentist: JSON = ["title": "Dentist", "start": "2026-12-14T10:00", "account": "ada@example.com", "location": "Harley Street"]
        _ = await calendar.book(dentist)
        say()
        _ = await calendar.book(dentist)
        check((made.last?.body["summary"] as? String) == "Dentist" && (made.last?.body["location"] as? String) == "Harley Street", "title Dentist, location Harley Street")

        // Another time zone is said; another account falls back to the form (not opened here: checked by route text only).
        let ny = CalendarEvent.build(["title": "Call", "start": "2026-12-07T10:00", "account": "a@b.com", "time_zone": "America/New_York"], now: clock, zone: london)
        check((ny["say"] as? String) == "Call, Monday 7 December, 10:00 to 10:30 America/New_York time.", "zone said when not the Mac's: \(ny["say"] ?? "")")
        let past = await calendar.book(["title": "Old", "start": "2026-12-01T10:00", "account": "ada@example.com"])
        check(past["error"] != nil, "past start still refused")
        return ok
    }
}

extension GoogleCalendar {
    /// Unit checks against a fake Google with two Workspaces: each account uses its own client and token, search covers both, Disconnect touches only one.
    @MainActor
    static func accountsSelftest() async -> Bool {
        var ok = true
        func check(_ condition: Bool, _ label: String) {
            print("calendar-accounts: \(condition ? "ok" : "FAILED") \(label)")
            ok = ok && condition
        }
        let pp = "ada@example.com", mm = "ada@example.org"
        let calendar = GoogleCalendar()
        calendar.zone = TimeZone(identifier: "Europe/London")!
        var clock = ISO8601DateFormatter().date(from: "2026-12-02T12:00:00Z")!
        var turn = Date.distantPast
        calendar.now = { clock }
        calendar.lastTurn = { turn }
        func say() { turn = clock.addingTimeInterval(1); clock = clock.addingTimeInterval(2) }
        var keys = [scoped(clientIDKey, "example.com"): "client-pp", scoped(refreshKey, pp): "r-pp",
                    scoped(clientIDKey, "example.org"): "client-mm", domainsKey: "example.org,example.com",
                    scoped(refreshKey, mm): "r-mm", accountsKey: mm + "," + pp]
        calendar.secret = { keys[$0] }
        calendar.store = { keys[$1] = $0 }
        let owner = ["tok:r-pp": pp, "tok:r-mm": mm]
        var clients: [String: String] = [:]
        var events: [String: [String: JSON]] = [
            pp: ["pp1": ["id": "pp1", "summary": "Gym", "start": ["dateTime": "2026-12-10T08:30:00Z"], "end": ["dateTime": "2026-12-10T09:00:00Z"]]],
            mm: ["mm1": ["id": "mm1", "summary": "Team standup", "start": ["dateTime": "2026-12-10T08:00:00Z"], "end": ["dateTime": "2026-12-10T08:15:00Z"]]],
        ]
        var revoked: [String] = []
        var used: [(account: String, method: String)] = []
        calendar.http = { request in
            let url = request.url!
            let form = Dictionary(uniqueKeysWithValues: (String(data: request.httpBody ?? Data(), encoding: .utf8) ?? "")
                .split(separator: "&").compactMap { pair -> (String, String)? in
                    let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
                    return parts.count == 2 ? (parts[0], parts[1]) : nil
                })
            if url.path == "/revoke" { revoked.append(form["token"] ?? ""); return (Data(), 200) }
            if url.host == "oauth2.googleapis.com" {
                let refresh = form["refresh_token"] ?? ""
                clients[refresh] = form["client_id"]
                return (encodeJSON(["access_token": "tok:" + refresh, "expires_in": 3600]), 200)
            }
            let token = String((request.value(forHTTPHeaderField: "Authorization") ?? "").dropFirst("Bearer ".count))
            guard let account = owner[token] else { return (encodeJSON(["error": ["message": "Invalid token"]]), 401) }
            used.append((account, request.httpMethod ?? "GET"))
            let path = url.path.replacingOccurrences(of: "/calendar/v3/calendars/primary/", with: "")
            if path == "events" {
                if request.httpMethod == "POST" {
                    var event = request.httpBody.flatMap(decodeJSON) ?? [:]
                    event["id"] = "new"
                    events[account]?["new"] = event
                    return (encodeJSON(event), 200)
                }
                return (encodeJSON(["summary": account, "items": Array(events[account]!.values)]), 200)
            }
            let id = String(path.dropFirst("events/".count))
            guard var event = events[account]?[id] else { return (encodeJSON(["error": ["message": "Not Found"]]), 404) }
            if request.httpMethod == "PATCH" {
                for (key, value) in request.httpBody.flatMap(decodeJSON) ?? [:] { event[key] = value }
                events[account]?[id] = event
            }
            return (encodeJSON(event), 200)
        }

        // 1. Each account signs in with its own Workspace's client.
        let both = await calendar.run("calendar_find", ["day": "2026-12-10"])
        check(calendar.accounts == [mm, pp], "both accounts connected: \(calendar.accounts)")
        check(clients["r-pp"] == "client-pp" && clients["r-mm"] == "client-mm", "each account uses its Workspace's client: \(clients)")

        // 2. Search covers both calendars, earliest first, each event with its account.
        let found = (both["events"] as? [JSON]) ?? []
        check(found.map { $0["id"] as? String } == ["mm1", "pp1"] && found.map { $0["account"] as? String } == [mm, pp], "found on both, labelled: \(found)")
        check(both["note"] != nil, "two matches: asks which")
        let secondOnly = await calendar.run("calendar_find", ["day": "2026-12-10", "account": mm])
        check(((secondOnly["events"] as? [JSON]) ?? []).map { $0["id"] as? String } == ["mm1"], "a named calendar searches only that one")
        let unknown = await calendar.run("calendar_find", ["day": "2026-12-10", "account": "ada@elsewhere.net"])
        check(((unknown["error"] as? String) ?? "").contains("isn't connected"), "an account that isn't connected says so")

        // 3. A change goes to the event's own calendar, found without the account; the read-back names it.
        let renamed = await calendar.run("calendar_change", ["id": "pp1", "title": "Gym class"])
        check((events[pp]?["pp1"]?["summary"] as? String) == "Gym class" && used.last?.account == pp, "pp1 renamed on example.com")
        check(((renamed["done"] as? String) ?? "").contains("example.com calendar"), "read-back names the calendar: \(renamed["done"] ?? renamed["error"] ?? "")")
        let last = await calendar.run("calendar_find", ["last": true])
        check(((last["events"] as? [JSON])?.first?["account"] as? String) == pp, "\"change it\" remembers the account")
        let move: JSON = ["id": "mm1", "account": mm, "start": "2026-12-10T09:00"]
        _ = await calendar.run("calendar_change", move)
        say()
        _ = await calendar.run("calendar_change", move)
        check((((events[mm]?["mm1"]?["start"] as? JSON)?["dateTime"] as? String) ?? "").hasPrefix("2026-12-10T09:00") && used.last?.account == mm, "mm1 moved on example.org after a yes")

        // 4. Booking on a named connected account reads back the calendar and saves there.
        let booking: JSON = ["title": "Board prep", "start": "2026-12-11T10:00", "account": mm]
        let ask = await calendar.book(booking)
        check(((ask["ask"] as? String) ?? "").contains("on your example.org calendar"), "booking read-back names example.org: \(ask["ask"] ?? ask["error"] ?? "")")
        say()
        let saved = await calendar.book(booking)
        check(saved["done"] != nil && events[mm]?["new"] != nil && events[pp]?["new"] == nil, "saved on example.org only")

        // 5. Disconnect one: the other keeps working; the Connections page shows both states.
        await calendar.disconnect(mm)
        check(calendar.accounts == [pp] && revoked == ["r-mm"], "example.org disconnected and revoked, example.com kept")
        let after = await calendar.run("calendar_find", ["day": "2026-12-10"])
        check(((after["events"] as? [JSON]) ?? []).map { $0["account"] as? String } == [pp], "search now covers example.com only")
        let rows = await calendar.rows()
        check(rows == [Row(email: pp, domain: "example.com", connected: true), Row(email: nil, domain: "example.org", connected: false)], "rows: \(rows)")

        // 6. The command-line client setup writes the Workspace's client (selftest Keychain item only).
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("friday-google-client.json")
        try? encodeJSON(["installed": ["client_id": "id-example", "client_secret": "secret-example"]]).write(to: file)
        let status = setClient([file.path, "Example.org"])
        Secrets.reload()
        check(status == 0 && Secrets.read(scoped(clientIDKey, "example.org")) == "id-example"
              && (Secrets.read(domainsKey) ?? "").split(separator: ",").contains("example.org"), "set-google-client saves the client for example.org")
        Secrets.write("", scoped(clientIDKey, "example.org"))
        Secrets.write("", scoped(clientSecretKey, "example.org"))
        Secrets.write("", domainsKey)
        try? FileManager.default.removeItem(at: file)
        check(setClient([file.path]) == 2, "missing domain refused")
        return ok
    }
}
