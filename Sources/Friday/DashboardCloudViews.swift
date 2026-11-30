import AppKit
import SwiftUI

struct CloudContextConfirmSheet: View {
    let onConfirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    private let unlocks: [(symbol: String, title: String, detail: String)] = [
        ("iphone", "iPhone app & shared memory",
         "Use the same notes, Today list, daily summaries, and synced chats on your phone."),
        ("macbook.and.iphone", "Control your Mac from your phone",
         "Send tasks and screen actions from your iPhone for Friday to run on this Mac."),
        ("point.3.connected.trianglepath.dotted", "External agents",
         "Connect Claude Code or other MCP clients using scoped, revocable tokens."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: FridayStyle.Space.lg) {
            VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                Text("Share context with Friday Cloud?")
                    .font(.title3.weight(.semibold))
                Text("Choose whether this Mac syncs an encrypted copy of your Friday context.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: FridayStyle.Space.md) {
                ForEach(unlocks, id: \.title) { item in
                    HStack(alignment: .top, spacing: FridayStyle.Space.md) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(FridayStyle.accent)
                            .frame(width: 22)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.body.weight(.medium))
                            Text(item.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(FridayStyle.Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DashboardTileBackground(selected: false))

            VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                Label("End-to-end encrypted to Confidential Space", systemImage: "lock.shield")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("Syncs Core Memory, Markdown notes and people, Today, daily summaries, and a rolling 7-day window of snapshots. Sealed on this Mac with a local vault key released only after hardware attestation. Turn it off anytime to erase all cloud data and revoke agent tokens.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Share Encrypted Context") {
                    dismiss()
                    onConfirm()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(FridayStyle.Space.xl)
        .frame(width: 480)
        .tint(FridayStyle.accent)
    }
}

struct MobileAppSection: View {
    @ObservedObject private var account = Account.shared
    @ObservedObject private var cloud = CloudContext.shared
    @State private var copied = false
    @State private var confirmingCloud = false

    var body: some View {
        DashboardSection("iPhone App (TestFlight)") {
            HStack(spacing: FridayStyle.Space.md) {
                Image(systemName: "iphone")
                    .font(.system(size: 24))
                    .foregroundStyle(FridayStyle.accent)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Friday for iPhone")
                        .font(.body.weight(.medium))
                    Text("Chat, share the same memory, and run tasks on this Mac from your phone.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if let url = Config.testFlightURL {
                    Button(copied ? "Copied" : "Copy Link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(url.absoluteString, forType: .string)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if account.isSignedIn && !account.waitlisted {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Label("Join TestFlight", systemImage: "arrow.up.right.square")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Label("Join TestFlight", systemImage: "arrow.up.right.square")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            if !account.isSignedIn || account.waitlisted {
                DashboardDivider()
                Text("Sign in to Friday Cloud above and turn on Cloud Context so your iPhone can access your memory and Mac tasks.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !cloud.enabled {
                DashboardDivider()
                HStack(spacing: FridayStyle.Space.md) {
                    StatusDot(color: FridayStyle.statusWarn)
                    Text("Cloud Context is off. Turn it on to share memory and control this Mac from your iPhone.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Enable…") { confirmingCloud = true }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
        .sheet(isPresented: $confirmingCloud) {
            CloudContextConfirmSheet { cloud.setEnabled(true) }
        }
    }
}

struct HomeCloudSection: View {
    let navigate: (DashboardPage) -> Void
    @ObservedObject private var account = Account.shared
    @ObservedObject private var cloud = CloudContext.shared
    @State private var confirmingCloud = false

    private var cloudDot: Color {
        if cloud.failure != nil { return FridayStyle.statusError }
        if !cloud.enabled { return FridayStyle.statusMuted }
        return cloud.lastSync != nil ? FridayStyle.statusOK : FridayStyle.statusWarn
    }

    private var cloudSubtitle: String {
        if !account.isSignedIn || account.waitlisted {
            return "Sign in to Friday Cloud to sync memory with your iPhone and agents."
        }
        return cloud.statusText
    }

    var body: some View {
        DashboardSection("iPhone & Cloud") {
            HStack(spacing: FridayStyle.Space.md) {
                StatusDot(color: cloudDot)
                VStack(alignment: .leading, spacing: 2) {
                    Text(cloud.enabled ? "Cloud Context is on" : "Cloud Context is off")
                        .font(.body.weight(.medium))
                    Text(cloudSubtitle)
                        .font(.caption)
                        .foregroundStyle(cloud.failure == nil ? Color.secondary : FridayStyle.statusError)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if !account.isSignedIn || account.waitlisted {
                    Button("Set up") { navigate(.account) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else if !cloud.enabled {
                    Button("Enable…") { confirmingCloud = true }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                } else {
                    Button("Manage") { navigate(.account) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }

            if let url = Config.testFlightURL {
                DashboardDivider()
                HStack(spacing: FridayStyle.Space.md) {
                    Image(systemName: "iphone")
                        .foregroundStyle(FridayStyle.accent)
                        .frame(width: 14)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Friday for iPhone")
                            .font(.body.weight(.medium))
                        Text("Join TestFlight to use your memory and Mac tasks on iOS.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Label("Join TestFlight", systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .sheet(isPresented: $confirmingCloud) {
            CloudContextConfirmSheet { cloud.setEnabled(true) }
        }
    }
}
