import SwiftUI

private enum FridayHomeTourTab: String, CaseIterable, Identifiable {
    case home = "Home"
    case agents = "agents"
    case skills = "Skills"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .agents: return "sparkles"
        case .skills: return "square.grid.2x2.fill"
        }
    }
}

public struct FridayHomeTourNotchView: View {
    @ObservedObject public var state: FridayOnboardingState
    @State private var selectedTab: FridayHomeTourTab = .agents
    @State private var selectedAskPreview: String?

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private static let tourBeats: [String] = [
        "Okay, check this out. So, I live in your Mac's notch. It looks like this.",
        "Friday includes Research Buddy and Shippy, plus the agents I made just for you.",
        "All of this lives up here in your Mac's notch, so hover it any time. Wherever you are on your Mac, just hold Right Option and talk to me. Good luck!"
    ]

    private var accent: Color { state.pickedCursorColor.color }
    private var beatIndex: Int { max(0, min(Self.tourBeats.count - 1, state.homeTourBeatIndex)) }
    private var isLastBeat: Bool { beatIndex == Self.tourBeats.count - 1 }

    private var enabledSkills: [FridayHermesSkill] {
        let picked = FridayOnboardingCatalog.skills.filter { state.selectedSkillIDs.contains($0.id) }
        return picked.isEmpty ? Array(FridayOnboardingCatalog.skills.prefix(6)) : picked
    }

    public var body: some View {
        FridayNotchCardShell(fill: Color.black.opacity(0.95)) {
            VStack(spacing: 12) {
                notchDrawerTopBar

                Group {
                    switch selectedTab {
                    case .home:
                        homeTabContent
                    case .agents:
                        agentsGridContent
                    case .skills:
                        skillsTabContent
                    }
                }
                .animation(.spring(duration: 0.26, bounce: 0.14), value: selectedTab)

                tourCaptionBar
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .frame(maxWidth: 620)
        .padding(.horizontal, 8)
        .onAppear {
            if state.starterAgents.count <= 2 {
                state.buildStarterCastFromInterview()
            }
        }
    }

    private var notchDrawerTopBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                FridayBrandMark(color: accent, size: 22, blinking: !state.cleanCaptureMode, glowing: true)
                Text("Friday")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.white)
            }

            Spacer(minLength: 4)

            HStack(spacing: 3) {
                ForEach(FridayHomeTourTab.allCases) { tab in
                    let active = selectedTab == tab
                    Button {
                        withAnimation(.spring(duration: 0.24, bounce: 0.16)) {
                            selectedTab = tab
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(tab.rawValue)
                                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                        }
                        .foregroundStyle(active ? Color.white : Color.white.opacity(0.58))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(active ? Color.white.opacity(0.14) : Color.clear)
                                .overlay(
                                    Capsule()
                                        .strokeBorder(active ? Color.white.opacity(0.18) : Color.clear, lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(
                Capsule()
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                    )
            )
        }
    }

    private var homeTabContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome home, \(state.signedInFirstName)")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Text("Hover the notch anytime or hold Right ⌥ to talk.")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.62))
                }
                Spacer(minLength: 4)
                HStack(spacing: 3) {
                    Text("⌥")
                        .font(.system(size: 11, weight: .bold))
                    Text("Right Option")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(Color.white.opacity(0.88))
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(0.09))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                        )
                )
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                    )
            )

            agentsGridContent
        }
    }

    private var agentsGridContent: some View {
        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]

        return VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(state.starterAgents) { agent in
                    starterAgentCard(agent)
                }
            }

            if let preview = selectedAskPreview {
                HStack(spacing: 7) {
                    Image(systemName: "bubble.left.and.sparkles.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(accent)
                    Text("Queued ask: “\(preview)”")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.86))
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(accent.opacity(0.14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(accent.opacity(0.32), lineWidth: 1)
                        )
                )
            }
        }
    }

    private func starterAgentCard(_ agent: FridayStarterAgent) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 9) {
                FridayCharacterAvatar(index: agent.characterIndex, accent: agent.accent, size: 34)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(agent.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                        if agent.isPersonalized {
                            Text("For you")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(agent.accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule()
                                        .fill(agent.accent.opacity(0.18))
                                )
                        }
                    }

                    Text(agent.role)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(agent.accent.opacity(0.92))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }

            Text(agent.oneLiner)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.68))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                selectedAskPreview = agent.suggestedAsk
                state.onPlaySound?("button-appear-1.wav")
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkle")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(agent.accent)
                    Text(agent.suggestedAsk)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.86))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.45))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.06))
                        .overlay(
                            Capsule()
                                .strokeBorder(agent.accent.opacity(0.30), lineWidth: 1)
                        )
                )
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.white.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(
                            agent.isPersonalized ? agent.accent.opacity(0.28) : Color.white.opacity(0.09),
                            lineWidth: 1
                        )
                )
        )
    }

    private var skillsTabContent: some View {
        let columns = [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8)
        ]

        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(enabledSkills.prefix(6)) { skill in
                HStack(spacing: 8) {
                    FridayAssetIcon(
                        assetName: skill.assetName,
                        fallbackSymbol: skill.fallbackSymbol,
                        tint: accent,
                        size: 16
                    )
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.white.opacity(0.07))
                    )

                    VStack(alignment: .leading, spacing: 1) {
                        Text(skill.displayName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                        Text(skill.category)
                            .font(.system(size: 10.5, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.54))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.white.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                        )
                )
            }
        }
    }

    private var tourCaptionBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "quote.bubble.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(accent)
                    .padding(.top, 2)

                Text(Self.tourBeats[beatIndex])
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    ForEach(0..<Self.tourBeats.count, id: \.self) { idx in
                        Capsule()
                            .fill(idx == beatIndex ? accent : Color.white.opacity(0.22))
                            .frame(width: idx == beatIndex ? 18 : 6, height: 6)
                            .animation(.spring(duration: 0.24, bounce: 0.2), value: beatIndex)
                    }
                    Text("\(beatIndex + 1) / \(Self.tourBeats.count)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.54))
                        .padding(.leading, 3)
                }

                Spacer()

                if beatIndex > 0 {
                    Button {
                        withAnimation(.spring(duration: 0.26, bounce: 0.16)) {
                            state.homeTourBeatIndex = max(0, beatIndex - 1)
                            syncTabForBeat(state.homeTourBeatIndex)
                        }
                    } label: {
                        Text("Back")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.76))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                Capsule()
                                    .fill(Color.white.opacity(0.08))
                            )
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    if isLastBeat {
                        state.homeTourActive = false
                        state.advanceTutorial()
                    } else {
                        state.onPlaySound?("button-appear-1.wav")
                        withAnimation(.spring(duration: 0.28, bounce: 0.16)) {
                            state.homeTourBeatIndex = beatIndex + 1
                            syncTabForBeat(state.homeTourBeatIndex)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(isLastBeat ? "Finish Tour" : "Next Beat")
                        Image(systemName: isLastBeat ? "checkmark" : "arrow.right")
                            .font(.system(size: 11, weight: .bold))
                    }
                }
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black, compact: true))
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.white.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 1)
                )
        )
    }

    private func syncTabForBeat(_ beat: Int) {
        selectedTab = beat == 1 ? .agents : .home
    }
}
