import AppKit
import SwiftUI

public struct FridayCompletedView: View {
    @ObservedObject private var state: FridayOnboardingState
    @State private var selectedSkipPill: String?

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var accent: Color {
        state.pickedCursorColor.color
    }

    private var voiceName: String {
        FridayOnboardingCatalog.voices.first(where: { $0.id == state.pickedVoiceID })?.name
            ?? state.pickedVoiceID.capitalized
    }

    private var skillCountSummary: String {
        let count = state.selectedSkillIDs.count
        return count == 1 ? "1 skill" : "\(count) skills"
    }

    public var body: some View {
        FridayDarkPanelSurface(cornerRadius: 22) {
            GeometryReader { geo in
                ScrollView(.vertical, showsIndicators: state.skippedTour) {
                    VStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(accent.opacity(0.14))
                                .frame(width: 66, height: 66)
                                .overlay(
                                    Circle()
                                        .strokeBorder(accent.opacity(0.32), lineWidth: 1.2)
                                )
                            FridayBrandMark(
                                color: accent,
                                size: 36,
                                blinking: !state.cleanCaptureMode,
                                glowing: true
                            )
                        }

                        VStack(spacing: 6) {
                            Text("You're all set!")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(Color.white)

                            Text(
                                state.skippedTour
                                    ? "skipped? very brave. god speed my friend. here if you need me, just hold right option"
                                    : "that's it! i'm all yours now. hold right option and im here. learn something new, get feedback on a design, spawn a research agent, whatever!"
                            )
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.64))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack(spacing: 8) {
                            FridayTutorialKeyCap(symbol: "⌥", name: "Right Option", isPressed: state.isOptionPressed, accent: accent)
                        }

                        if state.skippedTour {
                            VStack(spacing: 8) {
                                Text("Things to try first")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.44))
                                    .textCase(.uppercase)
                                    .tracking(0.6)

                                LazyVGrid(
                                    columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                                    spacing: 8
                                ) {
                                    ForEach(FridayOnboardingCatalog.skipPills, id: \.self) { pill in
                                        let isChosen = selectedSkipPill == pill
                                        Button {
                                            state.onPlaySound?("gel-pop-1.wav")
                                            withAnimation(.spring(duration: 0.24, bounce: 0.18)) {
                                                selectedSkipPill = pill
                                            }
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: isChosen ? "checkmark.circle.fill" : "sparkles")
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(isChosen ? accent : Color.white.opacity(0.58))
                                                Text(pill)
                                                    .font(.system(size: 11.5, weight: .medium))
                                                    .foregroundStyle(Color.white.opacity(0.90))
                                                    .multilineTextAlignment(.leading)
                                                    .lineLimit(2)
                                                Spacer(minLength: 0)
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 8)
                                            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                                            .background(
                                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                    .fill(isChosen ? accent.opacity(0.16) : Color.white.opacity(0.055))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                            .strokeBorder(isChosen ? accent : Color.white.opacity(0.12), lineWidth: isChosen ? 1.4 : 1)
                                                    )
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }

                                if let prompt = selectedSkipPill {
                                    FridaySpokenBubble(text: prompt, accent: accent)
                                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                                }
                            }
                        }

                        summaryPillsRow

                        Button {
                            state.replayFromBeginning()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text("Replay the welcome tour")
                            }
                        }
                        .buttonStyle(FridaySecondaryButtonStyle())
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 22)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 460)
        .frame(maxHeight: .infinity)
        .foregroundStyle(Color.white)
    }

    private var summaryPillsRow: some View {
        HStack(spacing: 6) {
            summaryPill(label: "Color", value: state.pickedCursorColor.label) {
                Circle()
                    .fill(accent)
                    .frame(width: 8, height: 8)
            }

            summaryPill(label: "Voice", value: voiceName) {
                Image(systemName: "waveform")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accent)
            }

            summaryPill(label: "Skills", value: skillCountSummary) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accent)
            }
        }
    }

    private func summaryPill<Leading: View>(
        label: String,
        value: String,
        @ViewBuilder leading: () -> Leading
    ) -> some View {
        HStack(spacing: 5) {
            leading()
            VStack(alignment: .leading, spacing: 0) {
                Text(label)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.42))
                Text(value)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.90))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 1)
                )
        )
    }
}
