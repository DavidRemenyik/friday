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
                        Text(omo.status.isEmpty ? (FridayAgents.omoInstalled ? "Installed. Friday can hand jobs to sub-agents in Friday Agents Chat." : "Install omo sub-agents that work for you and Friday can monitor.") : omo.status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(FridayAgents.omoInstalled ? "Installed" : "Install") { Task { await omo.install() } }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(omo.busy || FridayAgents.omoInstalled)
                }

                DashboardDivider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Developer copy")
                            .font(.body)
                        Text("A Friday Agents Chat checkout. When set, hand-offs run there instead of the bundled app.")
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
