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

struct AppearancePage: View {
    @AppStorage(GlassSettings.styleKey) private var styleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var clarity = GlassSettings.defaultClarity
    @AppStorage(FaceSettings.avatarKey) private var avatarRaw = EyeAvatar.classic.rawValue
    @AppStorage(FaceSettings.colorKey) private var eyeColorRaw = EyeColor.white.rawValue
    @AppStorage(FaceSettings.moodKey) private var moodRaw = FaceMood.happy.rawValue
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    private var eyeColor: EyeColor {
        EyeColor(rawValue: eyeColorRaw) ?? .white
    }

    private var moodBinding: Binding<FaceMood> {
        Binding(
            get: { FaceMood(rawValue: moodRaw) ?? .happy },
            set: { moodRaw = $0.rawValue }
        )
    }

    private var selectedStyle: GlassStyle {
        GlassStyle(rawValue: styleRaw) ?? GlassSettings.defaultStyle
    }

    private var reduceTransparencyOn: Bool {
        reduceTransparency || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    private var effectiveStyle: GlassStyle {
        GlassSettings.effectiveStyle(selectedStyle, reduceTransparency: reduceTransparency)
    }

    private var styleBinding: Binding<GlassStyle> {
        Binding(
            get: { selectedStyle },
            set: { styleRaw = $0.rawValue }
        )
    }

    var body: some View {
        DashboardScroll {
            DashboardSection("Face") {
                HStack(spacing: FridayStyle.Space.sm) {
                    ForEach(EyeAvatar.allCases) { avatar in
                        avatarTile(avatar)
                    }
                }

                DashboardDivider()

                HStack {
                    Text("Eye color")
                        .font(.body)
                    Spacer()
                    HStack(spacing: 10) {
                        ForEach(EyeColor.allCases) { color in
                            colorSwatch(color)
                        }
                    }
                }

                DashboardDivider()

                HStack {
                    Text("Mood")
                        .font(.body)
                    Spacer()
                    Picker("Mood", selection: moodBinding) {
                        ForEach(FaceMood.allCases) { mood in
                            Text(mood.label).tag(mood)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 320)
                }
            }

            DashboardSection("Glass") {
                GlassPreviewSwatch(style: effectiveStyle, clarity: clarity, reduceTransparencyOn: reduceTransparencyOn)

                DashboardDivider()

                VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                    HStack {
                        Text("Style")
                            .font(.body)
                        Spacer()
                        Picker("Style", selection: styleBinding) {
                            ForEach(GlassStyle.allCases) { style in
                                Text(style.label).tag(style)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 260)
                    }

                    Text(selectedStyle.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                DashboardDivider()

                VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                    HStack {
                        Text("See-through")
                            .font(.body)
                        Spacer()
                        Text("\(Int(round(clarity * 100)))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: FridayStyle.Space.sm) {
                        Text("Opaque")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Slider(value: $clarity, in: 0...1)
                            .disabled(effectiveStyle == .solid)
                        Text("Clear")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .opacity(effectiveStyle == .solid ? 0.5 : 1)

                if reduceTransparencyOn {
                    DashboardDivider()
                    HStack(spacing: FridayStyle.Space.sm) {
                        Image(systemName: "accessibility")
                            .foregroundStyle(FridayStyle.statusWarn)
                        Text("Reduce Transparency is enabled in System Settings, so Friday uses Solid surfaces.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private extension AppearancePage {
    func avatarTile(_ avatar: EyeAvatar) -> some View {
        let selected = avatar.rawValue == avatarRaw
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            avatarRaw = avatar.rawValue
        } label: {
            VStack(spacing: 6) {
                FridayFacePreview(avatar: avatar, color: eyeColor)
                    .frame(width: 64, height: 48)
                    .background(shape.fill(Color.black.opacity(0.88)))
                    .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.white.opacity(0.12), lineWidth: selected ? 2 : 1))
                Text(avatar.label)
                    .font(.caption)
                    .foregroundStyle(selected ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    func colorSwatch(_ color: EyeColor) -> some View {
        let selected = color == eyeColor
        return Button {
            eyeColorRaw = color.rawValue
        } label: {
            Circle()
                .fill(color.color)
                .frame(width: 20, height: 20)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
                .padding(3)
                .overlay(Circle().strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .help(color.label)
    }
}

private struct GlassPreviewSwatch: View {
    let style: GlassStyle
    let clarity: Double
    let reduceTransparencyOn: Bool
    @AppStorage(FaceSettings.avatarKey) private var avatarRaw = EyeAvatar.classic.rawValue
    @AppStorage(FaceSettings.colorKey) private var eyeColorRaw = EyeColor.white.rawValue
    @Environment(\.colorScheme) private var colorScheme

    private var isGlassActive: Bool {
        GlassSettings.isGlassActive(style, reduceTransparency: reduceTransparencyOn)
    }

    private var isLightGlass: Bool {
        isGlassActive && colorScheme == .light
    }

    private var primaryInk: Color {
        isLightGlass ? Color.black.opacity(0.90) : Color.white.opacity(0.95)
    }

    private var secondaryInk: Color {
        isLightGlass ? Color.black.opacity(0.62) : Color.white.opacity(0.68)
    }

    private var chipFill: Color {
        isLightGlass ? Color.black.opacity(0.08) : Color.white.opacity(0.11)
    }

    private var modeLabel: String {
        if reduceTransparencyOn {
            return "Solid · Reduce Transparency"
        }
        if style == .solid {
            return "Solid"
        }
        return "\(style.label) · \(Int(round(clarity * 100)))%"
    }

    var body: some View {
        ZStack {
            swatchBackdrop

            HStack(spacing: FridayStyle.Space.lg) {
                VStack(alignment: .leading, spacing: FridayStyle.Space.md) {
                    previewDrop
                    previewHoverBar
                }

                previewCard
            }
            .padding(FridayStyle.Space.lg)

            VStack {
                HStack {
                    Spacer()
                    Text(modeLabel)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.black.opacity(0.45)))
                }
                Spacer()
            }
            .padding(FridayStyle.Space.sm)
        }
        .frame(height: 174)
        .clipShape(RoundedRectangle(cornerRadius: FridayStyle.Radius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FridayStyle.Radius.lg, style: .continuous)
                .strokeBorder(FridayStyle.border, lineWidth: 1)
        )
    }

    private var swatchBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.14, green: 0.38, blue: 0.88),
                    Color(red: 0.62, green: 0.24, blue: 0.78),
                    Color(red: 0.96, green: 0.44, blue: 0.22),
                    Color(red: 0.98, green: 0.76, blue: 0.20),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(Color(red: 0.12, green: 0.84, blue: 0.66).opacity(0.75))
                .frame(width: 150, height: 150)
                .blur(radius: 16)
                .offset(x: -140, y: 55)

            Circle()
                .fill(Color(red: 1.0, green: 0.28, blue: 0.56).opacity(0.72))
                .frame(width: 140, height: 140)
                .blur(radius: 14)
                .offset(x: 130, y: -45)

            VStack(spacing: 14) {
                HStack(spacing: 18) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.white.opacity(0.28))
                        .frame(width: 96, height: 18)
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.yellow.opacity(0.42))
                        .frame(width: 68, height: 18)
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.cyan.opacity(0.45))
                        .frame(width: 112, height: 18)
                }
                HStack(spacing: 16) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.black.opacity(0.24))
                        .frame(width: 130, height: 16)
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.white.opacity(0.36))
                        .frame(width: 84, height: 16)
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.orange.opacity(0.48))
                        .frame(width: 72, height: 16)
                }
            }
            .rotationEffect(.degrees(-8))
        }
    }

    private var previewDrop: some View {
        let shape = Circle()
        return ZStack {
            FridayGlassSurface(
                shape: shape,
                style: style,
                clarity: clarity,
                fallbackFill: Color.black,
                fallbackBorder: Color.white.opacity(0.18),
                fallbackBorderWidth: 0.8
            )
            FridayFacePreview(
                avatar: EyeAvatar(rawValue: avatarRaw) ?? .classic,
                color: EyeColor(rawValue: eyeColorRaw) ?? .white
            )
        }
        .frame(width: 34, height: 34)
    }

    private var previewHoverBar: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let symbols = ["mic.fill", "bubble.left.fill", "square.grid.2x2.fill", "checklist"]
        return VStack(spacing: 3) {
            HStack(spacing: 5) {
                ForEach(symbols, id: \.self) { symbol in
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(chipFill)
                        .frame(width: 30, height: 26)
                        .overlay(
                            Image(systemName: symbol)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(symbol == "mic.fill" ? FridayStyle.accent : primaryInk)
                        )
                }
            }
            Text("Talk")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(secondaryInk)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            FridayGlassSurface(
                shape: shape,
                style: style,
                clarity: clarity,
                fallbackFill: Color.black,
                fallbackBorder: Color.white.opacity(0.16),
                fallbackBorderWidth: 0.8
            )
        )
        .clipShape(shape)
    }

    private var previewCard: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(FridayStyle.accent)
                    .frame(width: 7, height: 7)
                Text("Friday")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryInk)
                Spacer()
                Text("2 left")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(secondaryInk)
            }

            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(chipFill)
                .frame(height: 24)
                .overlay(alignment: .leading) {
                    Text("Send the signed lease")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(primaryInk)
                        .padding(.horizontal, 8)
                        .lineLimit(1)
                }

            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(chipFill)
                .frame(height: 24)
                .overlay(alignment: .leading) {
                    Text("Review launch notes")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(secondaryInk)
                        .padding(.horizontal, 8)
                        .lineLimit(1)
                }
        }
        .padding(11)
        .frame(width: 196)
        .background(
            FridayGlassSurface(
                shape: shape,
                style: style,
                clarity: clarity,
                fallbackFill: Color(red: 0.06, green: 0.06, blue: 0.07),
                fallbackBorder: Color.white.opacity(0.16),
                fallbackBorderWidth: 0.85
            )
        )
        .clipShape(shape)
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
        DashboardScroll {
            if let errorText {
                DashboardSection {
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

            DashboardSection {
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
            } content: {
                if servers.isEmpty {
                    Text("No MCP servers configured. Add a stdio server or Friday will also discover servers from Claude configs.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(servers.enumerated()), id: \.element.name) { idx, server in
                        if idx > 0 { DashboardDivider() }
                        serverRow(server)
                    }
                }
            }

            DashboardSection("Friday in other apps") {
                if registeredApps.isEmpty {
                    Text("Friday is not registered in any MCP clients yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(registeredApps.enumerated()), id: \.element.name) { idx, entry in
                        if idx > 0 { DashboardDivider() }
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
                    }
                    if skillCount > 0 {
                        DashboardDivider()
                        Text("Also installed Friday’s SKILL.md in \(skillCount) agent skill \(skillCount == 1 ? "folder" : "folders").")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                DashboardDivider()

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
            }
        }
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
    @State private var capturePaused = Capture.shared.paused
    @State private var ignoreList = Capture.shared.ignoreList
    @State private var newIgnored = ""
    @State private var extensiveEnabled = Extensive.shared.enabled
    @State private var transcribeMicrophone = Extensive.shared.transcribeMicrophone
    @State private var transcribeSystemAudio = Extensive.shared.transcribeSystemAudio
    @State private var mailEnabled = Today.shared.isMailEnabled
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        DashboardScroll {
            DashboardSection {
                HStack {
                    Text("macOS Permissions")
                    Spacer()
                    Button("Refresh", action: refresh)
                        .buttonStyle(.plain)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(FridayStyle.accent)
                }
            } content: {
                permissionRow(
                    title: "Microphone",
                    detail: "Lets Friday hear you when you hold or tap the talk key, and listen for her wake word.",
                    granted: micGranted,
                    pane: "Privacy_Microphone"
                )
                DashboardDivider()
                permissionRow(
                    title: "Screen Recording",
                    detail: "Lets Friday see the active screen while a voice conversation is open.",
                    granted: screenGranted,
                    pane: "Privacy_ScreenCapture"
                )
                DashboardDivider()
                permissionRow(
                    title: "Accessibility",
                    detail: "Lets Friday read controls, switch tabs, and act on your desktop when asked.",
                    granted: axGranted,
                    pane: "Privacy_Accessibility"
                )
            }

            DashboardSection("Memory capture") {
                HStack(spacing: FridayStyle.Space.md) {
                    StatusDot(color: capturePaused ? FridayStyle.statusWarn : FridayStyle.statusOK)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(capturePaused ? "Capture is paused" : "Capturing active window text")
                            .font(.body.weight(.medium))
                        Text("Stored locally on this Mac in activity.sqlite.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if capturePaused {
                        Button("Resume") {
                            Capture.shared.pause(minutes: 0)
                            capturePaused = Capture.shared.paused
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else {
                        HStack(spacing: FridayStyle.Space.xs) {
                            Text("Pause")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("15 min") { pauseCapture(15) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            Button("1 hour") { pauseCapture(60) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            Button("Until I resume") { pauseCapture(nil) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }

                DashboardDivider()

                VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                    Text("Ignore list")
                        .font(.body.weight(.medium))
                    HStack(spacing: FridayStyle.Space.sm) {
                        TextField("App name or website (e.g. Slack, mail.google.com)", text: $newIgnored)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(addIgnored)
                        Button("Add", action: addIgnored)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(newIgnored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if !ignoreList.isEmpty {
                        VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                            ForEach(ignoreList, id: \.self) { entry in
                                HStack(spacing: FridayStyle.Space.sm) {
                                    Text(entry)
                                        .font(.callout)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Button {
                                        removeIgnored(entry)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Remove \(entry)")
                                }
                                .padding(.horizontal, FridayStyle.Space.sm)
                                .padding(.vertical, 5)
                                .background(DashboardTileBackground(selected: false))
                            }
                        }
                    }
                }

                DashboardDivider()

                Text("Never captured: password managers, private windows, sign-in pages, and banking or payment sites; secrets are masked automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                DashboardDivider()

                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Extensive capture")
                            .font(.body.weight(.medium))
                        Text("Saves screenshots and text on this Mac only, kept for 14 days.\nOff by default.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { extensiveEnabled },
                        set: { enabled in
                            extensiveEnabled = enabled
                            Extensive.shared.enabled = enabled
                            NotificationCenter.default.post(name: Config.wakeChanged, object: nil)
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                if extensiveEnabled {
                    audioToggle("Transcribe the microphone", "Writes down what the microphone hears, on this Mac. The microphone stays on.",
                                Binding(get: { transcribeMicrophone }, set: { on in
                                    transcribeMicrophone = on
                                    Extensive.shared.transcribeMicrophone = on
                                    NotificationCenter.default.post(name: Config.wakeChanged, object: nil)
                                }))
                    audioToggle("Transcribe system audio", "Writes down what the Mac plays, such as meetings and videos, on this Mac.",
                                Binding(get: { transcribeSystemAudio }, set: { on in
                                    transcribeSystemAudio = on
                                    Extensive.shared.transcribeSystemAudio = on
                                }))
                }
            }

            DashboardSection("Mail To-Dos") {
                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Extract to-dos from Apple Mail")
                            .font(.body.weight(.medium))
                        Text("Recent unread mail excerpts are sent to the configured AI service to find actionable to-dos.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { mailEnabled },
                        set: { enabled in
                            mailEnabled = enabled
                            Today.shared.setMailEnabled(enabled)
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }

            DashboardSection("Startup") {
                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Launch at Login")
                            .font(.body.weight(.medium))
                        Text("Starts Friday quietly in the menu bar. Only the wake word listens, if it is on.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { launchAtLogin },
                        set: { setLaunchAtLogin($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                if let loginError {
                    Text(loginError)
                        .font(.caption)
                        .foregroundStyle(FridayStyle.statusError)
                }
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private func audioToggle(_ title: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: FridayStyle.Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch)
        }
    }

    private func pauseCapture(_ minutes: Int?) {
        Capture.shared.pause(minutes: minutes)
        capturePaused = Capture.shared.paused
    }

    private func addIgnored() {
        let trimmed = newIgnored.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = Capture.shared.ignoreList
        if !updated.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            updated.append(trimmed)
            Capture.shared.ignoreList = updated
        }
        ignoreList = Capture.shared.ignoreList
        newIgnored = ""
    }

    private func removeIgnored(_ entry: String) {
        Capture.shared.ignoreList = Capture.shared.ignoreList.filter { $0 != entry }
        ignoreList = Capture.shared.ignoreList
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
        capturePaused = Capture.shared.paused
        ignoreList = Capture.shared.ignoreList
        extensiveEnabled = Extensive.shared.enabled
        transcribeMicrophone = Extensive.shared.transcribeMicrophone
        transcribeSystemAudio = Extensive.shared.transcribeSystemAudio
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
    private let preferredOrder = [
        "talk", "setup", "drop", "chat", "desktop", "tasks", "today",
        "memory", "activity", "wiki", "profile", "reminders", "extensive",
        "connections", "account", "settings"
    ]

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
        DashboardScroll {
            DashboardSection("What’s New — Friday 0.2") {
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
                        .background(DashboardTileBackground(selected: false))
                    }
                }
            }

            DashboardSection("Manual") {
                ForEach(Array(guideSections.enumerated()), id: \.element.topic) { idx, section in
                    if idx > 0 { DashboardDivider() }
                    VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                        Label(section.title, systemImage: section.symbol)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(section.body)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            DashboardSection("Actions") {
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
            }
        }
    }

    private func titleFor(_ topic: String) -> String {
        switch topic {
        case "talk": return "Talking to Friday"
        case "setup": return "Setup & Permissions"
        case "drop": return "The Drop"
        case "chat": return "Floating Chat"
        case "desktop": return "Controlling Your Mac"
        case "tasks": return "Background Tasks"
        case "today": return "Today To-Dos"
        case "memory": return "Memory"
        case "activity": return "Activity & Timeline"
        case "wiki": return "Wiki"
        case "profile": return "About You"
        case "reminders": return "Reminders & Briefs"
        case "extensive": return "Extensive Capture"
        case "connections": return "Connections & MCP"
        case "account": return "Account"
        case "settings": return "Settings"
        default: return topic.capitalized
        }
    }

    private func symbolFor(_ topic: String) -> String {
        switch topic {
        case "talk": return "waveform"
        case "setup": return "checklist"
        case "drop": return "drop"
        case "chat": return "bubble.left.and.bubble.right"
        case "desktop": return "macwindow"
        case "tasks": return "square.stack.3d.up"
        case "today": return "checkmark.circle"
        case "memory": return "brain.head.profile"
        case "activity": return "clock.arrow.circlepath"
        case "wiki": return "books.vertical"
        case "profile": return "person.text.rectangle"
        case "reminders": return "bell.badge"
        case "extensive": return "camera.viewfinder"
        case "connections": return "point.3.connected.trianglepath.dotted"
        case "account": return "person.crop.circle"
        case "settings": return "gearshape"
        default: return "book"
        }
    }
}
