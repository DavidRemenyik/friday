import Foundation

/// Google Calendar opens a new-event form already filled in from a link: the fallback when the account isn't
/// connected through the API, so the user checks the form and clicks Save.
enum CalendarEvent {
    static let declaration: JSON = [
        "name": "calendar_event",
        "description": "Book a Google Calendar event. The title is the short name of the thing in the user's own words, never the whole sentence and never invented: \"I'm going to the gym at 8:30\" → Gym, \"coffee with Sam Monday at 3\" → Coffee with Sam, \"block out time to write the quarterly report\" → Write the quarterly report. If a name may be misheard, ask for the spelling first. details only if the user said more; \"at <place>\" goes in location. The first call saves nothing and returns ask: say it word for word and wait. Only after a clear yes (yes, yep, save it, go ahead, do it) call again with exactly the same arguments, adding notify with their answer if it asks about emailing guests. A correction: call with the changed arguments and read back again. No or cancel: don't call again; say \"Cancelled, nothing saved.\" If it opens a form in Chrome instead, read it back and ask the user to click Save.",
        "parameters": ["type": "OBJECT", "properties": [
            "title": ["type": "STRING", "description": "Short name in the user's words"],
            "start": ["type": "STRING", "description": "Local start time as YYYY-MM-DDTHH:MM, for example 2026-12-07T15:00"],
            "minutes": ["type": "INTEGER", "description": "Length in minutes, default 30"],
            "guests": ["type": "STRING", "description": "Guest email addresses, comma-separated; full addresses only"],
            "account": ["type": "STRING", "description": "Email of the Google account whose calendar gets the event"],
            "time_zone": ["type": "STRING", "description": "IANA zone the start time is in, for example Europe/London; default the Mac's"],
            "details": ["type": "STRING", "description": "Optional description"],
            "location": ["type": "STRING", "description": "Optional place or call link"],
            "notify": ["type": "BOOLEAN", "description": "Email the guests an invitation: only what the user answered"],
        ], "required": ["title", "start", "account"]],
    ]

    static func open(_ arguments: JSON) async -> JSON {
        let draft = build(arguments)
        guard draft["error"] == nil, let link = draft["url"] as? String, let account = draft["account"] as? String else { return draft }
        var result = Computer.shared.openInChrome(link, windowMentioning: account)
        guard result["error"] == nil else { return result }
        if let start = draft["start"] as? Date { lastOpened = (((arguments["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines), start, account) }
        try? await Task.sleep(for: .milliseconds(1500))
        for key in ["when", "account", "guests"] { result[key] = draft[key] }
        result["say"] = draft["say"]
        result["next"] = "Check the form on the screenshot: title, day, time, guests, and the account at the top right. Read it back in one line, title first. Don't click Save: ask the user to check it and click Save themselves."
        return result
    }

    /// The last form Friday opened, so "change it" can find the event once saved.
    nonisolated(unsafe) static var lastOpened: (title: String, start: Date, account: String)?

    static let dayDeclaration: JSON = [
        "name": "calendar_day",
        "description": "Open one day of Google Calendar in Chrome, in the right account, to change an event on screen when Google Calendar isn't connected. Defaults to the day and account of the event Friday last opened. Its result says how to edit on the page.",
        "parameters": ["type": "OBJECT", "properties": [
            "day": ["type": "STRING", "description": "YYYY-MM-DD; default the last event's day"],
            "account": ["type": "STRING", "description": "Google account email; default the last event's account"],
        ]],
    ]

    static func dayLink(day: String, account: String) -> String? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]), account.contains("@") else { return nil }
        return "https://calendar.google.com/calendar/r/day/\(parts[0])/\(parts[1])/\(parts[2])?authuser=\(encode(account.lowercased()))"
    }

    static func openDay(_ arguments: JSON) async -> JSON {
        var day = ((arguments["day"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        var account = ((arguments["account"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        if let last = lastOpened {
            if day.isEmpty {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyy-MM-dd"
                day = formatter.string(from: last.start)
            }
            if account.isEmpty { account = last.account }
        }
        guard let link = dayLink(day: day, account: account) else { return ["error": "Pass day as YYYY-MM-DD and the account email."] }
        var result = Computer.shared.openInChrome(link, windowMentioning: account)
        guard result["error"] == nil else { return result }
        try? await Task.sleep(for: .milliseconds(1500))
        result["next"] = "Read the change back and get a yes first. Then, if you have a tool that acts on the screen, hand it the event's title and the change; otherwise tell the user the steps: click the event, press e to edit (the pop-up's edit and delete buttons have no text), change the field, click Save; to delete, click the event and press delete."
        if let last = lastOpened { result["last_event"] = last.title }
        return result
    }

    /// Pure: turns the tool's arguments into the link and the read-back. Returns ["error": …] when something is off.
    static func build(_ arguments: JSON, now: Date = Date(), zone fallback: TimeZone = .current) -> JSON {
        let text = { (key: String) in ((arguments[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let title = text("title")
        guard !title.isEmpty else { return ["error": "Give the event a title."] }
        let account = text("account").lowercased()
        guard isEmail(account) else { return ["error": "account must be the full email of the Google account, for example name@example.com."] }
        var zone = fallback
        if !text("time_zone").isEmpty {
            guard let named = TimeZone(identifier: text("time_zone")) else { return ["error": "Unknown time_zone \(text("time_zone")). Use an IANA name such as Europe/London."] }
            zone = named
        }
        guard let start = parse(text("start"), zone) else { return ["error": "start must be a local time like 2026-12-07T15:00."] }
        guard start > now.addingTimeInterval(-300) else { return ["error": "That start time is in the past: \(spoken(start, start, zone)). Check the date."] }
        let minutes = (arguments["minutes"] as? NSNumber)?.intValue ?? Int(text("minutes")) ?? 30
        guard (5...1440).contains(minutes) else { return ["error": "minutes must be between 5 and 1440."] }
        let end = start.addingTimeInterval(Double(minutes) * 60)

        let rawGuests: [String] = (arguments["guests"] as? [String]) ?? text("guests").split(separator: ",").map(String.init)
        let guests = rawGuests.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty }
        if let bad = guests.first(where: { !isEmail($0) }) {
            return ["error": "“\(bad)” is not a full email address. Read the guest's address from the email thread or memory, or ask the user."]
        }

        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.timeZone = zone
        stamp.dateFormat = "yyyyMMdd'T'HHmmss"
        var query = [("authuser", account), ("text", title), ("dates", stamp.string(from: start) + "/" + stamp.string(from: end)), ("ctz", zone.identifier)]
        if !guests.isEmpty { query.append(("add", guests.map(encode).joined(separator: ","))) }
        if !text("details").isEmpty { query.append(("details", text("details"))) }
        if !text("location").isEmpty { query.append(("location", text("location"))) }
        let link = "https://calendar.google.com/calendar/r/eventedit?" + query.map { key, value in
            "\(key)=\(key == "add" ? value : encode(value))"
        }.joined(separator: "&")
        var draft: JSON = ["url": link, "when": spoken(start, end, zone), "account": account, "guests": guests, "start": start, "end": end,
                           "title": title, "zone": zone.identifier, "say": say(title, start, end, zone, sameAs: fallback, guests: guests)]
        if !text("details").isEmpty { draft["details"] = text("details") }
        if !text("location").isEmpty { draft["location"] = text("location") }
        return draft
    }

    /// Read-back, title first: "Gym, Thursday 10 December, 8:30 to 9:00". The zone only when it isn't the Mac's.
    static func say(_ title: String, _ start: Date, _ end: Date, _ zone: TimeZone, sameAs home: TimeZone, guests: [String]) -> String {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_GB")
        day.timeZone = zone
        day.dateFormat = "EEEE d MMMM, H:mm"
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_GB")
        time.timeZone = zone
        time.dateFormat = "H:mm"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var line = "\(title), \(day.string(from: start)) to \(calendar.isDate(start, inSameDayAs: end) ? time.string(from: end) : day.string(from: end))"
        if zone.identifier != home.identifier { line += " \(zone.identifier) time" }
        if !guests.isEmpty { line += ", with \(guests.joined(separator: ", "))" }
        return line + "."
    }

    static func spoken(_ start: Date, _ end: Date, _ zone: TimeZone) -> String {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_GB")
        day.timeZone = zone
        day.dateFormat = "EEEE d MMMM yyyy, HH:mm"
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_GB")
        time.timeZone = zone
        time.dateFormat = "HH:mm"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let finish = calendar.isDate(start, inSameDayAs: end) ? time.string(from: end) : day.string(from: end)
        return "\(day.string(from: start)) to \(finish), \(zone.identifier) time"
    }

    private static func parse(_ value: String, _ zone: TimeZone) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.isLenient = false
        for format in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    private static func isEmail(_ value: String) -> Bool {
        value.range(of: #"^[^@\s,<>"]+@[^@\s,<>"]+\.[^@\s,<>"]+$"#, options: .regularExpression) != nil
    }

    private static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? value
    }

    static func selftest() -> Bool {
        var ok = true
        func check(_ condition: Bool, _ label: String) {
            print("calendar: \(condition ? "ok" : "FAILED") \(label)")
            ok = ok && condition
        }
        let london = TimeZone(identifier: "Europe/London")!
        let now = ISO8601DateFormatter().date(from: "2026-12-02T10:30:00Z")!
        let base: JSON = ["title": "Intro: Ada + Sam", "start": "2026-12-07T15:00", "guests": "Sam@Example.com, second@example.org",
                          "account": "me@example.com"]

        let a = build(base, now: now, zone: london)
        let link = (a["url"] as? String) ?? ""
        check(link.hasPrefix("https://calendar.google.com/calendar/r/eventedit?authuser=me%40example.com&"), "account picked by authuser: \(link)")
        check(link.contains("dates=20261207T150000%2F20261207T153000"), "30 minutes by default, local time")
        check(link.contains("ctz=Europe%2FLondon"), "time zone passed")
        check(link.contains("text=Intro%3A%20Ada%20%2B%20Sam"), "title encoded, plus kept as plus")
        check(link.contains("add=sam%40example.com,second%40example.org"), "guests lowercased, comma separated")
        check((a["when"] as? String) == "Monday 7 December 2026, 15:00 to 15:30, Europe/London time", "read-back: \(a["when"] ?? "")")

        var summer = base
        summer["start"] = "2027-03-28T00:30"
        summer["minutes"] = 120
        let b = build(summer, now: now, zone: london)
        check(((b["url"] as? String) ?? "").contains("dates=20270328T003000%2F20270328T033000"), "across the clock change ends at 03:30 local")

        var ny = base
        ny["time_zone"] = "America/New_York"
        ny["start"] = "2026-12-07T10:00"
        check(((build(ny, now: now, zone: london)["url"] as? String) ?? "").contains("ctz=America%2FNew_York"), "named time zone wins")

        var past = base
        past["start"] = "2026-12-01T15:00"
        check(build(past, now: now, zone: london)["error"] != nil, "past start refused")
        var badGuest = base
        badGuest["guests"] = "Sam"
        check(((build(badGuest, now: now, zone: london)["error"] as? String) ?? "").lowercased().contains("sam"), "name without address refused")
        var noAccount = base
        noAccount["account"] = ""
        check(build(noAccount, now: now, zone: london)["error"] != nil, "account required")
        var badDate = base
        badDate["start"] = "Monday 3pm"
        check(build(badDate, now: now, zone: london)["error"] != nil, "spoken date refused")
        var badZone = base
        badZone["time_zone"] = "London"
        check(build(badZone, now: now, zone: london)["error"] != nil, "unknown zone refused")
        var noGuests = base
        noGuests["guests"] = ""
        check(!(((build(noGuests, now: now, zone: london)["url"] as? String) ?? "").contains("add=")), "no guests, no add")
        return ok
    }
}
