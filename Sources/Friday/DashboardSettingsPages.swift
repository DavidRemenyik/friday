import AppKit
import FridayUI
import SwiftUI

struct AppearancePage: View {
    @AppStorage(GlassSettings.styleKey) private var styleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var clarity = GlassSettings.defaultClarity
    @AppStorage(FaceSettings.avatarKey) private var avatarRaw = EyeAvatar.classic.rawValue
    @AppStorage(FaceSettings.colorKey) private var eyeColorRaw = EyeColor.white.rawValue
    @AppStorage(FaceSettings.moodKey) private var moodRaw = FaceMood.happy.rawValue
    @AppStorage(FaceSettings.hideDuringVideoKey) private var hideDuringVideo = true
    @AppStorage(AgentZooLayout.followsScreenKey) private var agentsFollowScreen = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var eyeColor: EyeColor {
        EyeColor(rawValue: eyeColorRaw) ?? .white
    }

    private var moodBinding: Binding<FaceMood> {
        Binding(
            get: { FaceMood(rawValue: moodRaw) ?? .happy },
            set: {
                moodRaw = $0.rawValue
                FaceSettings.recordLocalChange(mood: $0)
                CloudContext.shared.pushPreferencesSoon()
            }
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

    private var choices: [String] { [avatarRaw, eyeColorRaw, moodRaw, styleRaw, String(clarity)] }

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

                DashboardDivider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hide during full-screen video")
                            .font(.body)
                        Text("While Friday is idle. Point at the drop to bring the eyes back.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $hideDuringVideo).labelsHidden().toggleStyle(.switch)
                }

                DashboardDivider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sub-agents follow your screen")
                            .font(.body)
                        Text("The zoo and sub-agent heads move to the screen your pointer is on. Off: they stay on the screen you last dragged the zoo to.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $agentsFollowScreen).labelsHidden().toggleStyle(.switch)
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
        .onChange(of: choices) { _, _ in Onboarding.shared.noteGesture("appearance") }
    }
}

private extension AppearancePage {
    func avatarTile(_ avatar: EyeAvatar) -> some View {
        let selected = avatar.rawValue == avatarRaw
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            avatarRaw = avatar.rawValue
            FaceSettings.recordLocalChange(avatar: avatar)
            CloudContext.shared.pushPreferencesSoon()
        } label: {
            VStack(spacing: 6) {
                FridayFacePreview(avatar: avatar, color: eyeColor, mood: FaceMood(rawValue: moodRaw) ?? .happy)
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
            FaceSettings.recordLocalChange(color: color)
            CloudContext.shared.pushPreferencesSoon()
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
        let symbols = ["bubble.left.fill", "square.grid.2x2.fill"]
        return VStack(spacing: 3) {
            HStack(spacing: 5) {
                ForEach(symbols, id: \.self) { symbol in
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(chipFill)
                        .frame(width: 30, height: 26)
                        .overlay(
                            Image(systemName: symbol)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(symbol == "bubble.left.fill" ? FridayStyle.accent : primaryInk)
                        )
                }
            }
            Text("Chat")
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
    @ObservedObject private var skills = Skills.shared
    @ObservedObject private var agentBridge = AgentBridge.shared
    @ObservedObject private var omo = OmoInstaller.shared
    @AppStorage("agentBridgeEnabled") private var bridgeEnabled = true
    @AppStorage("deskPath") private var deskPath = "~/projects/friday-desktop"
    @AppStorage("agentIdleThresholdSeconds") private var idleThreshold = 120.0
    @AppStorage("phoneFallbackSeconds") private var phoneFallback = 45.0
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

            DashboardSection("Skills") {
                ForEach(Array(FridayOnboardingCatalog.skills.enumerated()), id: \.element.id) { idx, skill in
                    if idx > 0 { DashboardDivider() }
                    skillRow(skill)
                }
            }

            DashboardSection("Coding Agents") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Agent Bridge notifications")
                            .font(.body)
                        Text("Show open terminal and desktop agent questions or finishes by Friday’s eyes, and push to iPhone when away.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $bridgeEnabled).labelsHidden().toggleStyle(.switch)
                }

                DashboardDivider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("omo sub-agents")
                            .font(.body)
                        Text(omo.status.isEmpty ? (Desk.omoInstalled ? "Installed. Friday can hand jobs to sub-agents in Friday Agent Chat." : "Install omo sub-agents that work for you and Friday can monitor.") : omo.status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(Desk.omoInstalled ? "Installed" : "Install") { Task { await omo.install() } }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(omo.busy || Desk.omoInstalled)
                }

                DashboardDivider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Developer copy")
                            .font(.body)
                        Text("A Friday Agent Chat checkout. When set, hand-offs run there instead of the bundled app.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    TextField("~/projects/friday-desktop", text: $deskPath)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)
                }

                DashboardDivider()

                HStack {
                    Text("Route to iPhone when idle")
                        .font(.body)
                    Spacer()
                    Picker("Idle threshold", selection: $idleThreshold) {
                        Text("1 min").tag(60.0)
                        Text("2 min").tag(120.0)
                        Text("5 min").tag(300.0)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 210)
                }

                DashboardDivider()

                HStack {
                    Text("Unanswered iPhone fallback")
                        .font(.body)
                    Spacer()
                    Picker("Fallback", selection: $phoneFallback) {
                        Text("30 s").tag(30.0)
                        Text("45 s").tag(45.0)
                        Text("90 s").tag(90.0)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 210)
                }

                DashboardDivider()

                if agentBridge.sessions.isEmpty {
                    Text("No live interactive agents connected. Socket: \(AgentBridge.socketPath)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else {
                    ForEach(Array(agentBridge.sessions.enumerated()), id: \.element.id) { idx, session in
                        if idx > 0 { DashboardDivider() }
                        HStack(spacing: FridayStyle.Space.md) {
                            StatusDot(color: session.state == "working" ? FridayStyle.accent : FridayStyle.statusOK)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(session.agent) · \(session.title.isEmpty ? URL(fileURLWithPath: session.cwd).lastPathComponent : session.title)")
                                    .font(.body.weight(.medium))
                                Text("\(session.surface) · \(session.state)\(session.paneID.isEmpty ? "" : " · \(session.paneID)")")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                }
            }

            DashboardSection("Friday in other apps") {
                GoogleCalendarRows()
                DashboardDivider()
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

    private func skillRow(_ skill: FridayHermesSkill) -> some View {
        let state = skills.availability(skill.id)
        let note = state == .needsSetup ? (skills.setupNote(skill.id) ?? skill.subtitle) : skill.subtitle
        return HStack(spacing: FridayStyle.Space.md) {
            StatusDot(color: skillDotColor(for: state))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: FridayStyle.Space.sm) {
                    Text(skill.displayName)
                        .font(.body.weight(.medium))
                    Text(skillStatusLabel(state))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { skills.isEnabled(skill.id) },
                set: { skills.setEnabled(skill.id, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(state == .unavailable)
        }
        .padding(.vertical, 1)
    }

    private func skillDotColor(for availability: Skills.Availability) -> Color {
        switch availability {
        case .ready: return FridayStyle.statusOK
        case .needsSetup: return FridayStyle.statusWarn
        case .unavailable: return FridayStyle.statusMuted
        }
    }

    private func skillStatusLabel(_ availability: Skills.Availability) -> String {
        switch availability {
        case .ready: return "Ready"
        case .needsSetup: return "Needs setup"
        case .unavailable: return "Unavailable"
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

/// Google Calendar in "Friday in other apps", styled like the MCP client rows: one row per connected account, and
/// one per Workspace with a sign-in client but no account yet.
private struct GoogleCalendarRows: View {
    @State private var rows: [GoogleCalendar.Row]?
    @State private var busy: String?
    @State private var message: String?

    var body: some View {
        let list = rows ?? []
        VStack(alignment: .leading, spacing: FridayStyle.Space.md) {
            if list.isEmpty {
                row(dot: FridayStyle.statusMuted, title: "Google Calendar",
                    line: rows == nil ? "Checking…" : "Not set up: run Friday --set-google-client <client file> <domain>", button: nil)
            }
            ForEach(Array(list.enumerated()), id: \.offset) { index, item in
                if index > 0 { DashboardDivider() }
                let key = item.email ?? item.domain ?? ""
                if busy == key {
                    row(dot: FridayStyle.statusWarn, title: "Google Calendar", line: "Waiting for Google sign-in in your browser…", button: nil)
                } else if let email = item.email {
                    row(dot: FridayStyle.statusOK, title: "Google Calendar", line: "Connected · \(email)",
                        button: ("Disconnect", { await GoogleCalendar.shared.disconnect(email) }))
                } else {
                    row(dot: FridayStyle.statusMuted, title: "Google Calendar", line: item.domain.map { "Not connected · \($0)" } ?? "Not connected",
                        button: ("Connect", { await connect(item.domain, key) }))
                }
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(.secondary).padding(.top, 4)
            }
        }
        .task { rows = await GoogleCalendar.shared.rows() }
    }

    private func row(dot: Color, title: String, line: String, button: (String, () async -> Void)?) -> some View {
        HStack(spacing: FridayStyle.Space.md) {
            StatusDot(color: dot)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.medium))
                Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if let button {
                Button(button.0) {
                    Task {
                        message = nil
                        await button.1()
                        rows = await GoogleCalendar.shared.rows()
                    }
                }
                .buttonStyle(.bordered).controlSize(.small)
            }
        }
    }

    private func connect(_ domain: String?, _ key: String) async {
        busy = key
        let result = await GoogleCalendar.shared.connect(domain: domain)
        busy = nil
        message = result["error"] as? String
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
    @ObservedObject private var permissions = Permissions.shared
    @State private var capturePaused = Capture.shared.paused
    @State private var ignoreList = Capture.shared.ignoreList
    @State private var newIgnored = ""
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var showInDock = Config.showInDock
    @State private var launchRequiresApproval = LaunchAtLogin.requiresApproval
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
                permissionRow(.microphone, "Lets Friday hear you when you hold the talk key, and listen for her wake word.")
                DashboardDivider()
                permissionRow(.screen, "Lets Friday see the active screen while a voice conversation is open.")
                DashboardDivider()
                permissionRow(.accessibility, "Lets Friday read controls, switch tabs, and act on your desktop when asked.")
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
                        Button("Resume") { pauseCapture(0) }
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
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show in Dock")
                            .font(.body.weight(.medium))
                        Text("Keeps Friday's icon in the Dock as well as the menu bar.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { showInDock },
                        set: {
                            showInDock = $0
                            Config.showInDock = $0
                            NSApp.setActivationPolicy($0 ? .regular : .accessory)
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                if launchRequiresApproval {
                    HStack(spacing: FridayStyle.Space.sm) {
                        Text("Approval needed in System Settings → Login Items.")
                            .font(.caption)
                            .foregroundStyle(FridayStyle.statusWarn)
                        Spacer()
                        Button("Open Login Items") { LaunchAtLogin.openSystemSettings() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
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

    private func permissionRow(_ kind: Permissions.Kind, _ detail: String) -> some View {
        let state = permissions[kind]
        let granted = state == .granted
        return HStack(spacing: FridayStyle.Space.md) {
            StatusDot(color: granted ? FridayStyle.statusOK : FridayStyle.statusWarn)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: FridayStyle.Space.sm) {
                    Text(kind.title)
                        .font(.body.weight(.medium))
                    Text(granted ? "Working" : state == .restart ? "Allowed, restart needed" : "Not working")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(granted ? FridayStyle.statusOK : FridayStyle.statusWarn)
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if state == .restart, let restart = URL(string: "friday://restart") {
                Button("Restart Friday") { NSWorkspace.shared.open(restart) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            } else {
                Button("Open Settings") { permissions.request(kind) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 1)
    }

    private func refresh() {
        Task { await permissions.refresh() }
        capturePaused = Capture.shared.paused
        ignoreList = Capture.shared.ignoreList
        launchAtLogin = LaunchAtLogin.isEnabled
        launchRequiresApproval = LaunchAtLogin.requiresApproval
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
            launchAtLogin = LaunchAtLogin.isEnabled
            launchRequiresApproval = LaunchAtLogin.requiresApproval
            loginError = nil
            if enabled, launchRequiresApproval { LaunchAtLogin.openSystemSettings() }
        } catch {
            launchAtLogin = LaunchAtLogin.isEnabled
            launchRequiresApproval = LaunchAtLogin.requiresApproval
            loginError = error.localizedDescription
        }
    }
}

struct HelpPage: View {
    private var basics: [(symbol: String, title: String, detail: String)] {
        [
            ("waveform", "Talk", "Tap right ⌥ to talk, tap again to end, or hold it. Or say “\(Config.wakePhrase)”."),
            ("pencil", "Write", "In any text field, double tap right ⌥ to edit; tap once more to draft, fix or rewrite from context."),
            ("drop", "The drop", "Drag it to any edge. Hover for Chat and Dashboard."),
            ("macwindow", "Your Mac", "Ask her to open apps, switch tabs, type or click. She asks before anything risky."),
            ("stop.circle", "Stop", "Hold right ⌥ and press Esc to stop everything."),
            ("questionmark.bubble", "Anything else", "Just ask Friday how something works."),
        ]
    }

    var body: some View {
        DashboardScroll {
            DashboardSection("Basics") {
                ForEach(Array(basics.enumerated()), id: \.element.title) { idx, item in
                    if idx > 0 { DashboardDivider() }
                    HStack(spacing: FridayStyle.Space.sm) {
                        Image(systemName: item.symbol)
                            .foregroundStyle(FridayStyle.accent)
                            .frame(width: 20)
                        Text(item.title)
                            .font(.callout.weight(.semibold))
                            .frame(width: 110, alignment: .leading)
                        Text(item.detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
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
}
