import AppKit
import AVFoundation
import FridayUI
import ServiceManagement
import SwiftUI


private func openPrivacySettings(_ pane: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
        NSWorkspace.shared.open(url)
    }
}


struct ConnectionsPage: View {
    let preview: (servers: [Connections.Server], statuses: [String: Connections.Status])?
    @ObservedObject private var connections = Connections.shared
    @State private var showingAdd = false
    @State private var registeredApps: [(name: String, path: String)] = []
    @State private var skillCount = 0
    @State private var errorText: String?

    private var servers: [Connections.Server] { preview?.servers ?? connections.servers }
    private var statuses: [String: Connections.Status] { preview?.statuses ?? connections.statuses }

    var body: some View {
        Form {
            if let errorText {
                Section {
                    HStack(spacing: FridayStyle.Space.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(FridayStyle.statusError)
                        Text(errorText)
                            .font(.callout)
                        Spacer()
                        Button("Dismiss") { self.errorText = nil }
                            .buttonStyle(.borderless)
                            .font(.caption)
                    }
                }
            }

            Section {
                if servers.isEmpty {
                    Text("No MCP servers configured. Add a stdio server or Friday will also discover servers from Claude configs.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, FridayStyle.Space.xs)
                } else {
                    ForEach(servers, id: \.name) { server in
                        serverRow(server)
                    }
                }
            } header: {
                HStack {
                    Text("MCP Servers")
                    Spacer()
                    Button {
                        showingAdd = true
                    } label: {
                        Label("Add Server", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            Section("Friday in other apps") {
                if registeredApps.isEmpty {
                    Text("Friday is not registered in any MCP clients yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(registeredApps, id: \.name) { entry in
                        HStack(spacing: FridayStyle.Space.md) {
                            StatusDot(color: FridayStyle.statusOK)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.name)
                                    .font(.body.weight(.medium))
                                Text(entry.path)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    if skillCount > 0 {
                        Text("Also installed Friday’s SKILL.md in \(skillCount) agent skill \(skillCount == 1 ? "folder" : "folders").")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: FridayStyle.Space.sm) {
                    Button("Re-register") {
                        do {
                            try MCPRegistration.registerAll()
                            errorText = nil
                            loadRegistrations()
                        } catch {
                            errorText = error.localizedDescription
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Remove") {
                        do {
                            try MCPRegistration.unregisterAll()
                            errorText = nil
                            loadRegistrations()
                        } catch {
                            errorText = error.localizedDescription
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(registeredApps.isEmpty && skillCount == 0)

                    Spacer()
                }
                .padding(.top, 2)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: loadRegistrations)
        .sheet(isPresented: $showingAdd) {
            AddMCPServerSheet { server in
                try Connections.shared.add(server)
                errorText = nil
            }
        }
    }

    private func serverRow(_ server: Connections.Server) -> some View {
        let status = statuses[server.name] ?? Connections.Status(phase: server.enabled ? .connecting : .disabled)
        return HStack(spacing: FridayStyle.Space.md) {
            StatusDot(color: dotColor(for: status.phase))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: FridayStyle.Space.sm) {
                    Text(server.name)
                        .font(.body.weight(.medium))
                    Text(statusLabel(status))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(([server.command] + server.args).joined(separator: " "))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { server.enabled },
                set: { enabled in
                    do {
                        try Connections.shared.setEnabled(server.name, enabled)
                        errorText = nil
                    } catch {
                        errorText = error.localizedDescription
                    }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)

            Button {
                do {
                    try Connections.shared.remove(server.name)
                    errorText = nil
                } catch {
                    errorText = error.localizedDescription
                }
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Remove \(server.name)")
        }
        .padding(.vertical, 1)
    }

    private func dotColor(for phase: Connections.Phase) -> Color {
        switch phase {
        case .ready: return FridayStyle.statusOK
        case .connecting: return FridayStyle.statusWarn
        case .failed: return FridayStyle.statusError
        case .disabled: return FridayStyle.statusMuted
        }
    }

    private func statusLabel(_ status: Connections.Status) -> String {
        switch status.phase {
        case .ready: return "Ready · \(status.toolCount) \(status.toolCount == 1 ? "tool" : "tools")"
        case .connecting: return "Connecting…"
        case .failed: return status.reason ?? "Failed"
        case .disabled: return "Disabled"
        }
    }

    private func loadRegistrations() {
        let url = Config.home.appendingPathComponent("mcp-registration.json")
        guard let data = try? Data(contentsOf: url),
              let ledger = decodeJSON(data),
              let records = ledger[MCPRegistration.userHome.path] as? [String: JSON] else {
            registeredApps = []
            skillCount = 0
            return
        }
        var apps: [(name: String, path: String)] = []
        var skills = 0
        for (name, details) in records {
            if name.hasSuffix("SKILL.md") {
                skills += 1
            } else {
                apps.append((name, details["path"] as? String ?? ""))
            }
        }
        registeredApps = apps.sorted { $0.name < $1.name }
        skillCount = skills
    }
}

private struct AddMCPServerSheet: View {
    let onAdd: (Connections.Server) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var command = ""
    @State private var argsText = ""
    @State private var envText = ""
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: FridayStyle.Space.lg) {
            Text("Add MCP Server")
                .font(.title3.weight(.semibold))

            Form {
                TextField("Name", text: $name, prompt: Text("e.g. filesystem"))
                TextField("Command", text: $command, prompt: Text("e.g. npx or /usr/local/bin/server"))
                TextField("Arguments", text: $argsText, prompt: Text("Space-separated, e.g. -y @modelcontextprotocol/server-github"))
                VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                    Text("Environment (KEY=VALUE, one per line)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $envText)
                        .font(.system(.callout, design: .monospaced))
                        .frame(height: 84)
                        .overlay(
                            RoundedRectangle(cornerRadius: FridayStyle.Radius.sm, style: .continuous)
                                .strokeBorder(FridayStyle.border, lineWidth: 1)
                        )
                }
            }
            .formStyle(.grouped)
            .frame(minHeight: 230)

            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(FridayStyle.statusError)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add Server") { submit() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || command.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(FridayStyle.Space.xl)
        .frame(width: 460)
        .tint(FridayStyle.accent)
    }

    private func submit() {
        let args = argsText.split(whereSeparator: \.isWhitespace).map(String.init)
        var env: [String: String] = [:]
        for line in envText.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, let eq = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            let value = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { env[key] = value }
        }
        let server = Connections.Server(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            command: command.trimmingCharacters(in: .whitespacesAndNewlines),
            args: args,
            env: env,
            enabled: true
        )
        do {
            try onAdd(server)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

struct PrivacyPage: View {
    @State private var micGranted = false
    @State private var screenGranted = false
    @State private var axGranted = false
    @State private var mailEnabled = Today.shared.isMailEnabled
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                permissionRow(
                    title: "Microphone",
                    detail: "Lets Friday hear you when you hold or tap the talk key.",
                    granted: micGranted,
                    pane: "Privacy_Microphone"
                )
                permissionRow(
                    title: "Screen Recording",
                    detail: "Lets Friday see the active screen while a voice conversation is open.",
                    granted: screenGranted,
                    pane: "Privacy_ScreenCapture"
                )
                permissionRow(
                    title: "Accessibility",
                    detail: "Lets Friday read controls, switch tabs, and act on your desktop when asked.",
                    granted: axGranted,
                    pane: "Privacy_Accessibility"
                )
            } header: {
                HStack {
                    Text("macOS Permissions")
                    Spacer()
                    Button("Refresh", action: refresh)
                        .buttonStyle(.plain)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(FridayStyle.accent)
                }
            }

            Section("Mail To-Dos") {
                Toggle(isOn: Binding(
                    get: { mailEnabled },
                    set: { enabled in
                        mailEnabled = enabled
                        Today.shared.setMailEnabled(enabled)
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Extract to-dos from Apple Mail")
                        Text("Recent unread mail excerpts are sent to the configured AI service to find actionable to-dos.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Startup") {
                Toggle(isOn: Binding(
                    get: { launchAtLogin },
                    set: { setLaunchAtLogin($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Launch at Login")
                        Text("Starts Friday quietly in the menu bar without opening the microphone.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let loginError {
                    Text(loginError)
                        .font(.caption)
                        .foregroundStyle(FridayStyle.statusError)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private func permissionRow(title: String, detail: String, granted: Bool, pane: String) -> some View {
        HStack(spacing: FridayStyle.Space.md) {
            StatusDot(color: granted ? FridayStyle.statusOK : FridayStyle.statusWarn)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: FridayStyle.Space.sm) {
                    Text(title)
                        .font(.body.weight(.medium))
                    Text(granted ? "Allowed" : "Not allowed")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(granted ? FridayStyle.statusOK : FridayStyle.statusWarn)
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open Settings") { openPrivacySettings(pane) }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.vertical, 1)
    }

    private func refresh() {
        micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        screenGranted = Onboarding.screenGranted
        axGranted = Computer.isTrusted
        mailEnabled = Today.shared.isMailEnabled
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLogin = SMAppService.mainApp.status == .enabled
            loginError = nil
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            loginError = error.localizedDescription
        }
    }
}

struct HelpPage: View {
    private let preferredOrder = ["talk", "setup", "desktop", "tasks", "today", "memory", "settings"]

    private let whatsNew: [(symbol: String, title: String, detail: String)] = [
        ("drop.fill", "Screen-edge drop", "Move Friday to any edge or the notch for quick Talk, Chat, Dashboard, and Today."),
        ("sidebar.left", "Dashboard", "Manage voice, memory, MCP connections, permissions, and account in one window."),
        ("bubble.left.and.bubble.right.fill", "Floating Chat", "Text-chat with Friday above any app with full tool access and markdown replies."),
        ("checklist", "Today to-dos", "Automatic to-dos captured from conversations and optional Apple Mail scanning."),
        ("point.3.connected.trianglepath.dotted", "Two-way MCP", "Use external MCP servers and register Friday in Claude Code, Codex, VS Code, and Cursor."),
        ("person.crop.circle.badge.checkmark", "Friday Accounts", "Sign in for free with the Friday gateway or keep using your Google Cloud project."),
    ]

    private var guideSections: [(topic: String, title: String, symbol: String, body: String)] {
        let available = (Guide.run([:])["topics"] as? [String]) ?? []
        let ordered = preferredOrder.filter { available.contains($0) }
            + available.filter { !preferredOrder.contains($0) }.sorted()
        return ordered.compactMap { topic in
            guard let text = Guide.run(["topic": topic])["guide"] as? String else { return nil }
            return (topic, titleFor(topic), symbolFor(topic), text)
        }
    }

    var body: some View {
        Form {
            Section("What’s New — Friday 0.2") {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: FridayStyle.Space.sm), GridItem(.flexible(), spacing: FridayStyle.Space.sm)],
                    spacing: FridayStyle.Space.sm
                ) {
                    ForEach(whatsNew, id: \.title) { item in
                        HStack(alignment: .top, spacing: FridayStyle.Space.sm) {
                            Image(systemName: item.symbol)
                                .foregroundStyle(FridayStyle.accent)
                                .frame(width: 16)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.callout.weight(.semibold))
                                Text(item.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(FridayStyle.Space.sm + 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: FridayStyle.Radius.md, style: .continuous)
                                .fill(FridayStyle.subtleFill)
                        )
                    }
                }
                .padding(.vertical, 2)
            }

            Section("Manual") {
                ForEach(guideSections, id: \.topic) { section in
                    VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                        Label(section.title, systemImage: section.symbol)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(section.body)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                }
            }

            Section("Actions") {
                HStack(spacing: FridayStyle.Space.md) {
                    Button {
                        Onboarding.shared.replay()
                    } label: {
                        Label("Replay Onboarding", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(.bordered)

                    Spacer()

                    Button(role: .destructive) {
                        NSApp.terminate(nil)
                    } label: {
                        Label("Quit Friday", systemImage: "power")
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 2)
            }
        }
        .formStyle(.grouped)
    }

    private func titleFor(_ topic: String) -> String {
        switch topic {
        case "talk": return "Talking to Friday"
        case "setup": return "Setup & Permissions"
        case "desktop": return "Controlling Your Mac"
        case "tasks": return "Background Tasks"
        case "today": return "Today To-Dos"
        case "memory": return "Memory"
        case "settings": return "Settings"
        default: return topic.capitalized
        }
    }

    private func symbolFor(_ topic: String) -> String {
        switch topic {
        case "talk": return "waveform"
        case "setup": return "checklist"
        case "desktop": return "macwindow"
        case "tasks": return "square.stack.3d.up"
        case "today": return "checkmark.circle"
        case "memory": return "brain.head.profile"
        case "settings": return "gearshape"
        default: return "book"
        }
    }
}
