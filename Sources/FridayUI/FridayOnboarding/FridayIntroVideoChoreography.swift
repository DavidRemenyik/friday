import AppKit
import Foundation
import SwiftUI

public enum FridayVideoCornerPose: String, CaseIterable, Identifiable, Sendable {
    case heroCenter
    case bottomRight
    case bottomLeft
    case topLeft
    case topRight

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .heroCenter: return "Center"
        case .bottomRight: return "Bottom Right"
        case .bottomLeft: return "Bottom Left"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        }
    }

    public var videoSize: CGSize {
        switch self {
        case .heroCenter: return CGSize(width: 460, height: 260)
        case .bottomRight, .bottomLeft, .topLeft, .topRight:
            return CGSize(width: 330, height: 186)
        }
    }

    public func panelOrigin(in screenArea: NSRect, panelSize: NSSize, edgeInset: CGFloat = 24) -> NSPoint {
        switch self {
        case .heroCenter:
            return NSPoint(
                x: screenArea.midX - panelSize.width / 2,
                y: screenArea.midY - panelSize.height / 2
            )
        case .bottomRight:
            return NSPoint(
                x: screenArea.maxX - panelSize.width - edgeInset,
                y: screenArea.minY + edgeInset
            )
        case .bottomLeft:
            return NSPoint(
                x: screenArea.minX + edgeInset,
                y: screenArea.minY + edgeInset
            )
        case .topLeft:
            return NSPoint(
                x: screenArea.minX + edgeInset,
                y: screenArea.maxY - panelSize.height - edgeInset
            )
        case .topRight:
            return NSPoint(
                x: screenArea.maxX - panelSize.width - edgeInset,
                y: screenArea.maxY - panelSize.height - edgeInset
            )
        }
    }
}

public enum FridayVideoDemoAction: Equatable, Sendable {
    case showSkipHint
    case typeTextAndPointAtSomethingInteresting(prompt: String, targetLabel: String, callout: String)
    case openURLInDefaultBrowser(url: String, label: String)
    case launchAgent(
        slug: String,
        agentName: String,
        agentRole: String,
        jobTitle: String,
        prompt: String,
        commentary: String,
        planSteps: [String],
        characterIndex: Int,
        buildsWelcomeSite: Bool
    )
    case showNotchDock
    case draw(program: String, label: String)
    case writer(text: String, targetLabel: String)
    case today(action: String)
}

public struct FridayVideoDemoCue: Identifiable, Equatable, Sendable {
    public let id: String
    public let triggerTimeSeconds: Double
    public let shortTag: String
    public let debugLabel: String
    public let destinationCorner: FridayVideoCornerPose
    public let action: FridayVideoDemoAction

    public init(
        id: String,
        triggerTimeSeconds: Double,
        shortTag: String,
        debugLabel: String,
        destinationCorner: FridayVideoCornerPose,
        action: FridayVideoDemoAction
    ) {
        self.id = id
        self.triggerTimeSeconds = triggerTimeSeconds
        self.shortTag = shortTag
        self.debugLabel = debugLabel
        self.destinationCorner = destinationCorner
        self.action = action
    }
}

public struct FridayLiveAgentJob: Identifiable, Equatable, Sendable {
    public let id: String
    public let agentName: String
    public let agentRole: String
    public let jobTitle: String
    public let commentary: String
    public let planSteps: [String]
    public var completedStepCount: Int
    public let characterIndex: Int
    public let accent: Color
    public var artifactURL: URL?
    public var isDone: Bool { completedStepCount >= planSteps.count }
}

public enum FridayIntroVideoSchedule {
    public static let totalDurationSeconds: Double = 117.76
    public static let floatingFilmSize = CGSize(width: 316, height: 180)
    public static let filmCursorOffset = CGPoint(x: 10, y: 18)
    public static let spacexURL = "https://www.spacex.com/vehicles/starship"
    public static let gmailComposeURL = "mailto:friday@vastveit.dev?subject=hi%20friday%20team&body=Just%20met%20Friday%20on%20my%20Mac."

    public static func filmOrigin(forCursor cursor: CGPoint) -> CGPoint {
        CGPoint(x: cursor.x + filmCursorOffset.x, y: cursor.y + filmCursorOffset.y)
    }

    public static func resolvedCues(
        variant: FridayOnboardingVariant = .default,
        repo: URL = FridayAssetLoader.repositoryRoot(),
        bundle: Bundle = .main,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [FridayVideoDemoCue] {
        guard let url = FridayAssetLoader.resolveOnboardingCuesURL(
            variant: variant,
            repo: repo,
            bundle: bundle,
            environment: environment
        ),
              let data = try? Data(contentsOf: url)
        else { return cues }
        let parsed = decodeCues(from: data)
        return parsed.isEmpty ? cues : parsed
    }

    public static func decodeCues(from data: Data) -> [FridayVideoDemoCue] {
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        var parsed: [FridayVideoDemoCue] = []
        for (idx, item) in raw.enumerated() {
            guard let t = item["t"] as? Double,
                  let kind = item["cue"] as? String else { continue }
            let detail = item["detail"] as? [String: Any] ?? [:]
            let cornerRaw = detail["playerCorner"] as? String ?? "heroCenter"
            let pose = FridayVideoCornerPose(rawValue: cornerRaw) ?? .heroCenter

            switch kind {
            case "skipHint":
                parsed.append(FridayVideoDemoCue(
                    id: "skip-hint",
                    triggerTimeSeconds: t,
                    shortTag: "\(Int(t))s Hint",
                    debugLabel: detail["hint"] as? String ?? "Fade in skip onboarding hint",
                    destinationCorner: pose,
                    action: .showSkipHint
                ))
            case "typeAndPoint":
                let prompt = detail["islandPrompt"] as? String ?? "look around my screen and point at something interesting"
                let targetLabel = detail["targetLabel"] as? String ?? "Active Mac window"
                let callout = detail["callout"] as? String ?? "I see what's on screen whenever you ask."
                parsed.append(FridayVideoDemoCue(
                    id: "point-screen-\(idx)",
                    triggerTimeSeconds: t,
                    shortTag: "\(Int(t))s Point",
                    debugLabel: "Point at \(targetLabel)",
                    destinationCorner: pose,
                    action: .typeTextAndPointAtSomethingInteresting(prompt: prompt, targetLabel: targetLabel, callout: callout)
                ))
            case "progress":
                let targetLabel = detail["targetLabel"] as? String ?? "Agent on top edge"
                let callout = detail["callout"] as? String ?? "Working up on the edge while your Mac stays free."
                parsed.append(FridayVideoDemoCue(
                    id: "progress-\(idx)",
                    triggerTimeSeconds: t,
                    shortTag: "\(Int(t))s Shift",
                    debugLabel: "Shift to \(pose.label) & highlight \(targetLabel)",
                    destinationCorner: pose,
                    action: .typeTextAndPointAtSomethingInteresting(
                        prompt: "look around my screen and find something interesting to point at",
                        targetLabel: targetLabel,
                        callout: callout
                    )
                ))
            case "openURL":
                let urlStr = detail["url"] as? String ?? spacexURL
                let label = detail["label"] as? String ?? urlStr
                parsed.append(FridayVideoDemoCue(
                    id: "open-url-\(idx)",
                    triggerTimeSeconds: t,
                    shortTag: "\(Int(t))s Link",
                    debugLabel: "Open \(label) in default browser",
                    destinationCorner: pose,
                    action: .openURLInDefaultBrowser(url: urlStr, label: label)
                ))
            case "launchAgent":
                let slug = detail["slug"] as? String ?? "agent-\(idx)"
                let name = detail["agentName"] as? String ?? "Helper"
                let role = detail["agentRole"] as? String ?? "Agent"
                let jobTitle = detail["jobTitle"] as? String ?? name
                let prompt = detail["prompt"] as? String ?? ""
                let commentary = detail["commentary"] as? String ?? ""
                let steps = detail["planSteps"] as? [String] ?? []
                let buildsSite = detail["buildsWelcomeSite"] as? Bool ?? false
                let charIdx = buildsSite ? 1 : 0
                parsed.append(FridayVideoDemoCue(
                    id: "launch-\(slug)",
                    triggerTimeSeconds: t,
                    shortTag: "\(Int(t))s \(name)",
                    debugLabel: "Launch \(name): \(jobTitle)",
                    destinationCorner: pose,
                    action: .launchAgent(
                        slug: slug,
                        agentName: name,
                        agentRole: role,
                        jobTitle: jobTitle,
                        prompt: prompt,
                        commentary: commentary,
                        planSteps: steps,
                        characterIndex: charIdx,
                        buildsWelcomeSite: buildsSite
                    )
                ))
            case "showDock":
                parsed.append(FridayVideoDemoCue(
                    id: "show-notch-dock",
                    triggerTimeSeconds: t,
                    shortTag: "\(Int(t))s Dock",
                    debugLabel: "Open Friday island & docked agents",
                    destinationCorner: pose,
                    action: .showNotchDock
                ))
            case "mailDraft":
                let mailto = (detail["mailto"] as? String) ?? gmailComposeURL
                let to = (detail["to"] as? String) ?? "friday@vastveit.dev"
                let label = "Mail draft -> \(to)"
                parsed.append(FridayVideoDemoCue(
                    id: "mail-draft",
                    triggerTimeSeconds: t,
                    shortTag: "\(Int(t))s Mail",
                    debugLabel: "Open mail draft to \(to)",
                    destinationCorner: pose,
                    action: .openURLInDefaultBrowser(url: mailto, label: label)
                ))
            case "draw":
                let program = (detail["program"] as? String) ?? ""
                let label = (detail["description"] as? String)
                    ?? (detail["label"] as? String)
                    ?? (program.isEmpty ? "Screen callout" : program)
                parsed.append(FridayVideoDemoCue(
                    id: "draw-\(idx)",
                    triggerTimeSeconds: t,
                    shortTag: "\(Int(t))s Draw",
                    debugLabel: "Draw: \(label)",
                    destinationCorner: pose,
                    action: .draw(program: program, label: label)
                ))
            case "writer":
                let text = (detail["text"] as? String) ?? (detail["demoText"] as? String) ?? ""
                let targetLabel = (detail["targetLabel"] as? String) ?? "Focused text field"
                parsed.append(FridayVideoDemoCue(
                    id: "writer-\(idx)",
                    triggerTimeSeconds: t,
                    shortTag: "\(Int(t))s Write",
                    debugLabel: "Write into \(targetLabel)",
                    destinationCorner: pose,
                    action: .writer(text: text, targetLabel: targetLabel)
                ))
            case "today":
                let actionName = (detail["action"] as? String) ?? "open"
                parsed.append(FridayVideoDemoCue(
                    id: "today-\(idx)",
                    triggerTimeSeconds: t,
                    shortTag: "\(Int(t))s Today",
                    debugLabel: "Today panel: \(actionName)",
                    destinationCorner: pose,
                    action: .today(action: actionName)
                ))
            default:
                continue
            }
        }
        return parsed
    }

    public static let cues: [FridayVideoDemoCue] = [
        FridayVideoDemoCue(
            id: "skip-hint",
            triggerTimeSeconds: 5.0,
            shortTag: "5s Hint",
            debugLabel: "Fade in skip onboarding hint",
            destinationCorner: .heroCenter,
            action: .showSkipHint
        ),
        FridayVideoDemoCue(
            id: "point-screen-1",
            triggerTimeSeconds: 36.0,
            shortTag: "36s Point",
            debugLabel: "Open notch text input & point at something interesting on screen",
            destinationCorner: .bottomRight,
            action: .typeTextAndPointAtSomethingInteresting(
                prompt: "look around my screen and find something interesting to point at",
                targetLabel: "Active Mac window",
                callout: "Spotted your workspace right here — I see what's on screen whenever you ask."
            )
        ),
        FridayVideoDemoCue(
            id: "feature-0-spacex",
            triggerTimeSeconds: 60.0,
            shortTag: "60s SpaceX",
            debugLabel: "Feature 0 — open spacex website in default browser",
            destinationCorner: .bottomLeft,
            action: .openURLInDefaultBrowser(
                url: spacexURL,
                label: "spacex.com/vehicles/starship"
            )
        ),
        FridayVideoDemoCue(
            id: "feature-1-research-buddy",
            triggerTimeSeconds: 67.0,
            shortTag: "67s Research",
            debugLabel: "Feature 1 — found Research Buddy + spawn spacex competitor research agent",
            destinationCorner: .bottomLeft,
            action: .launchAgent(
                slug: "research-buddy",
                agentName: "Research Buddy",
                agentRole: "Researcher",
                jobTitle: "SpaceX Competitor Report",
                prompt: "I'm the CEO of this rocket company you see on my screen. Can you research my competitors and save it as a PDF?",
                commentary: "Pulling launch vehicles, payload specs, and NASA Starship comparisons for your 2-page PDF.",
                planSteps: [
                    "Find SpaceX's competitors",
                    "Compare their rockets",
                    "Find a NASA rocket photo",
                    "Make the PDF",
                ],
                characterIndex: 0,
                buildsWelcomeSite: false
            )
        ),
        FridayVideoDemoCue(
            id: "point-screen-2",
            triggerTimeSeconds: 72.0,
            shortTag: "72s Shift",
            debugLabel: "Shift video to top-left corner & point at a new element on screen",
            destinationCorner: .topLeft,
            action: .typeTextAndPointAtSomethingInteresting(
                prompt: "look around my screen and find something interesting to point at",
                targetLabel: "Research Buddy live card",
                callout: "Research Buddy works on the right edge while you keep using your Mac."
            )
        ),
        FridayVideoDemoCue(
            id: "feature-2-shippy",
            triggerTimeSeconds: 85.0,
            shortTag: "85s Shippy",
            debugLabel: "Feature 2 — found Shippy + spawn hello-world website agent",
            destinationCorner: .topLeft,
            action: .launchAgent(
                slug: "shippy",
                agentName: "Shippy",
                agentRole: "Web builder",
                jobTitle: "Your Welcome Website",
                prompt: "Can you make me a website for the beautiful person watching this video right now, and open it in the browser when you're done?",
                commentary: "crafting a website for my new best friend (◠‿◠)",
                planSteps: [
                    "Learn your name",
                    "Find the apps on this Mac",
                    "Build your welcome page",
                    "Check it fits on one screen",
                ],
                characterIndex: 1,
                buildsWelcomeSite: true
            )
        ),
        FridayVideoDemoCue(
            id: "show-notch-dock",
            triggerTimeSeconds: 104.0,
            shortTag: "104s Dock",
            debugLabel: "Dock floating video bottom-right & reveal Notch Dock",
            destinationCorner: .bottomRight,
            action: .showNotchDock
        ),
        FridayVideoDemoCue(
            id: "feature-3-gmail",
            triggerTimeSeconds: 110.0,
            shortTag: "110s Mail",
            debugLabel: "Feature 3 — open mail draft to friday@vastveit.dev",
            destinationCorner: .bottomRight,
            action: .openURLInDefaultBrowser(
                url: gmailComposeURL,
                label: "Mail draft -> friday@vastveit.dev"
            )
        ),
    ]

    public static func pose(
        forTime seconds: Double,
        in schedule: [FridayVideoDemoCue] = FridayIntroVideoSchedule.cues
    ) -> FridayVideoCornerPose {
        var result: FridayVideoCornerPose = .heroCenter
        for cue in schedule where seconds >= cue.triggerTimeSeconds {
            result = cue.destinationCorner
        }
        return result
    }
}

public enum FridayWelcomeSiteBuilder {
    public struct DiscoveredApp: Equatable, Sendable {
        public let name: String
        public let bullets: [String]
    }

    public static func discoverInstalledApps(limit: Int = 5) -> [DiscoveredApp] {
        let fm = FileManager.default
        let appDirs = [URL(fileURLWithPath: "/Applications"), fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        var foundNames: [String] = []
        for dir in appDirs {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for item in items where item.pathExtension == "app" {
                let name = item.deletingPathExtension().lastPathComponent
                if !name.lowercased().contains("friday") && !foundNames.contains(name) {
                    foundNames.append(name)
                }
            }
        }
        let priority = ["Google Chrome", "Safari", "Slack", "Cursor", "Xcode", "Visual Studio Code", "Notion", "Linear", "Spotify", "Figma", "Terminal", "Warp", "Messages", "Notes"]
        let sorted = foundNames.sorted { lhs, rhs in
            let li = priority.firstIndex(of: lhs) ?? Int.max
            let ri = priority.firstIndex(of: rhs) ?? Int.max
            if li != ri { return li < ri }
            return lhs < rhs
        }
        let picked = Array(sorted.prefix(limit))
        let fallback = ["Safari", "Notes", "Messages", "Terminal", "Finder"]
        let finalNames = picked.isEmpty ? fallback : picked
        return finalNames.map { name in
            DiscoveredApp(name: name, bullets: bulletsForApp(name))
        }
    }

    private static func bulletsForApp(_ name: String) -> [String] {
        let low = name.lowercased()
        if low.contains("chrome") || low.contains("safari") || low.contains("arc") || low.contains("brave") {
            return ["Circle anything on a page and ask", "Draft replies right inside web forms", "Summarize long threads on screen"]
        }
        if low.contains("xcode") || low.contains("code") || low.contains("cursor") || low.contains("terminal") || low.contains("warp") {
            return ["Explain stack traces with on-screen arrows", "Dictate prompts straight into your CLI", "Walk through settings step by step"]
        }
        if low.contains("slack") || low.contains("messages") || low.contains("mail") || low.contains("discord") {
            return ["Write fast replies from the thread", "Hold Right Option to dictate cleanly", "Pull context without leaving chat"]
        }
        if low.contains("notion") || low.contains("obsidian") || low.contains("notes") || low.contains("linear") {
            return ["Turn screen snippets into tidy notes", "Think through an idea with drawings", "Dictate tasks straight into any box"]
        }
        return ["Hold Right Option to talk about it", "Circle any button for step-by-step help", "Dictate text directly into any field"]
    }

    @discardableResult
    public static func buildWelcomePage(firstName: String, accentHex: String = "#2563EB", outputDirectory: URL? = nil) -> URL? {
        let dir = outputDirectory ?? FileManager.default.temporaryDirectory.appendingPathComponent("friday-welcome-demo", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let htmlURL = dir.appendingPathComponent("welcome.html")
        let apps = discoverInstalledApps(limit: 5)
        let safeName = escapeHTML(firstName.isEmpty ? "friend" : firstName)
        let cardsHTML = apps.map { app in
            let items = app.bullets.map { "<li>\(escapeHTML($0))</li>" }.joined()
            return """
            <div class="card">
              <div class="app-title"><span class="dot"></span>\(escapeHTML(app.name))</div>
              <ul>\(items)</ul>
            </div>
            """
        }.joined(separator: "\n")

        let html = """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <title>hello \(safeName) — Friday</title>
        <style>
          * { box-sizing: border-box; margin: 0; padding: 0; }
          html, body { height: 100vh; width: 100vw; overflow: hidden; background: #09090d; color: #f6f7fb; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", sans-serif; }
          .wrap { height: 100vh; display: flex; flex-direction: column; justify-content: space-between; padding: 48px 56px 38px; background: radial-gradient(circle at 50% 24%, \(accentHex)30 0%, transparent 56%); }
          .hero { text-align: center; margin-top: 6vh; }
          .badge { display: inline-flex; align-items: center; gap: 8px; padding: 6px 14px; border-radius: 999px; background: rgba(255,255,255,0.06); border: 1px solid rgba(255,255,255,0.12); font-size: 12px; color: rgba(255,255,255,0.75); margin-bottom: 20px; }
          h1 { font-size: 64px; font-weight: 700; letter-spacing: -0.03em; line-height: 1.05; }
          .sub { margin-top: 14px; font-size: 18px; color: rgba(255,255,255,0.62); }
          .bottom-label { font-size: 12px; text-transform: uppercase; letter-spacing: 0.1em; color: rgba(255,255,255,0.45); margin-bottom: 14px; text-align: center; }
          .grid { display: grid; grid-template-columns: repeat(\(max(1, apps.count)), minmax(0, 1fr)); gap: 14px; }
          .card { background: rgba(255,255,255,0.05); border: 1px solid rgba(255,255,255,0.11); border-radius: 16px; padding: 16px; }
          .app-title { font-size: 14px; font-weight: 600; display: flex; align-items: center; gap: 8px; margin-bottom: 10px; }
          .dot { width: 8px; height: 8px; border-radius: 999px; background: \(accentHex); box-shadow: 0 0 10px \(accentHex); }
          ul { list-style: none; display: flex; flex-direction: column; gap: 6px; font-size: 12px; color: rgba(255,255,255,0.68); line-height: 1.35; }
        </style>
        </head>
        <body>
          <div class="wrap">
            <div class="hero">
              <div class="badge">Built locally by Shippy on your Mac</div>
              <h1>hello \(safeName)</h1>
              <p class="sub">Hold Right Option anywhere on your Mac to talk, circle, draw, or let Friday drive.</p>
            </div>
            <div>
              <div class="bottom-label">you can use Friday with any app</div>
              <div class="grid">
                \(cardsHTML)
              </div>
            </div>
          </div>
        </body>
        </html>
        """
        do {
            try html.write(to: htmlURL, atomically: true, encoding: .utf8)
            return htmlURL
        } catch {
            return nil
        }
    }

    @discardableResult
    public static func buildCompetitorReport(outputDirectory: URL? = nil) -> URL? {
        let dir = outputDirectory ?? FileManager.default.temporaryDirectory.appendingPathComponent("friday-welcome-demo", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("SpaceX-Competitor-Report.html")
        let html = """
        <!doctype html>
        <html lang="en"><head><meta charset="utf-8"><title>SpaceX Competitor Report — Research Buddy</title>
        <style>body{font-family:-apple-system,sans-serif;background:#0b0c10;color:#f5f6fa;padding:40px;max-width:760px;margin:auto}h1{margin-bottom:8px}p{color:#9ca3af}table{width:100%;border-collapse:collapse;margin-top:24px}th,td{padding:12px;border-bottom:1px solid rgba(255,255,255,.12);text-align:left;font-size:14px}</style>
        </head><body><h1>SpaceX Competitor Report</h1><p>Compiled locally by Research Buddy during the Friday onboarding demo reel.</p>
        <table><tr><th>Company</th><th>Heavy Vehicle</th><th>Reusability</th><th>Focus</th></tr>
        <tr><td>Blue Origin</td><td>New Glenn</td><td>First-stage booster</td><td>Orbital &amp; lunar logistics</td></tr>
        <tr><td>Rocket Lab</td><td>Neutron</td><td>Reusable first stage</td><td>Medium-lift constellations</td></tr>
        <tr><td>ULA</td><td>Vulcan Centaur</td><td>Planned SMART reuse</td><td>National security launches</td></tr>
        <tr><td>Arianespace</td><td>Ariane 6</td><td>Expendable</td><td>European institutional access</td></tr></table></body></html>
        """
        do {
            try html.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    private static func escapeHTML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
