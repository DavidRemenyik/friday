import AppKit
import SwiftUI

struct AgentSessionsPage: View {
    @ObservedObject private var agentBridge = AgentBridge.shared
    @ObservedObject private var omo = OmoInstaller.shared
    @AppStorage("deskPath") private var deskPath = "~/projects/friday-desktop"
    @AppStorage("agentIdleThresholdSeconds") private var idleThreshold = 120.0
    @AppStorage("phoneFallbackSeconds") private var phoneFallback = 45.0

    var body: some View {
        DashboardScroll {
            DashboardSection("Coding Agents") {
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
        }
    }
}

struct AnimationsPage: View {
    @ObservedObject private var manim = Manim.shared
    @State private var confirmingManimInstall = false

    var body: some View {
        DashboardScroll {
            DashboardSection("Manim animations") {
                HStack(spacing: FridayStyle.Space.md) {
                    StatusDot(color: manim.isReady ? FridayStyle.statusOK : manim.installing ? FridayStyle.statusWarn : FridayStyle.statusMuted)
                    Text("Engine")
                        .font(.body.weight(.medium))
                        .frame(width: 60, alignment: .leading)
                    Text(manim.statusLabel)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Text("Renders GPU-accelerated transparent 2D and 3D math and visual explainers directly over your desktop using ManimGL + Typst (no LaTeX required).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let error = manim.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(FridayStyle.statusError)
                }
                DashboardDivider()
                HStack(spacing: FridayStyle.Space.sm) {
                    Button(manim.isReady ? "Reinstall" : "Install Manim") { confirmingManimInstall = true }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(manim.installing)
                    Button("Refresh") { Task { await manim.refreshStatus() } }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(manim.installing)
                    Button("Show Log") { NSWorkspace.shared.open(Manim.logFile) }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                    Spacer()
                }
            }
        }
        .alert("Install Manim animation engine?", isPresented: $confirmingManimInstall) {
            Button("Install") { Task { await manim.installRuntime() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Friday installs ManimGL (GPU) with Typst math into ~/.friday-manim/.venv via uv (~200 MB, no LaTeX needed).")
        }
        .task { await manim.refreshStatus() }
    }
}
