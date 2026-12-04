import AppKit
import FridayUI
import SwiftUI

struct HomePage: View {
    let navigate: (DashboardPage) -> Void
    @ObservedObject private var provider = Provider.shared
    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ObservedObject private var permissions = Permissions.shared

    private var isGlassActive: Bool {
        GlassSettings.isGlassActive(
            GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency),
            reduceTransparency: reduceTransparency
        )
    }

    var body: some View {
        DashboardScroll {
            DashboardSection("Status") {
                HStack(spacing: FridayStyle.Space.md) {
                    StatusDot(color: provider.isReady ? FridayStyle.statusOK : FridayStyle.statusWarn)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(provider.statusTitle)
                            .font(.body.weight(.medium))
                        Text(provider.statusSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Manage") { navigate(.account) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }

                DashboardDivider()

                HStack(spacing: FridayStyle.Space.sm) {
                    permissionBadges
                    Spacer()
                    Button("Permissions") { navigate(.privacy) }
                        .buttonStyle(.plain)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(FridayStyle.accent)
                }
            }

            HomeCloudSection(navigate: navigate)
        }
        .onAppear {
            Task { await permissions.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await permissions.refresh() }
        }
    }

    @ViewBuilder
    private var permissionBadges: some View {
        let badges = HStack(spacing: FridayStyle.Space.sm) {
            permissionBadge("Microphone", granted: permissions[.microphone] == .granted)
            permissionBadge("Screen", granted: permissions[.screen] == .granted)
            permissionBadge("Accessibility", granted: permissions[.accessibility] == .granted)
        }
        if #available(macOS 26, *), isGlassActive {
            GlassEffectContainer(spacing: FridayStyle.Space.sm) { badges }
        } else {
            badges
        }
    }

    @ViewBuilder
    private func permissionBadge(_ name: String, granted: Bool) -> some View {
        let content = HStack(spacing: 5) {
            StatusDot(color: granted ? FridayStyle.statusOK : FridayStyle.statusWarn, size: 6)
            Text(name)
                .font(.caption.weight(.medium))
                .foregroundStyle(granted ? .primary : .secondary)
        }
        .padding(.horizontal, FridayStyle.Space.sm)
        .padding(.vertical, 4)

        if #available(macOS 26, *), isGlassActive {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(Capsule().fill(FridayStyle.subtleFill))
        }
    }
}
