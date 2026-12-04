import AppKit
import SwiftUI

struct WhatIsFridayStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    @State private var floating = false
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 16)

            FridayBrandMark(color: EyeColor.mint.color, size: 62, blinking: !state.cleanCaptureMode, glowing: true)
                .offset(y: floating && !state.cleanCaptureMode ? -4 : 0)
                .scaleEffect(appeared ? 1.0 : 0.9)
                .opacity(appeared ? 1.0 : 0)
                .padding(.bottom, 22)

            VStack(spacing: 8) {
                Text("Welcome to Friday.")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Text("A tiny AI buddy that lives on your Mac.")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .lineSpacing(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Sees your screen, talks back, runs your apps.")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 12)

            Spacer(minLength: 24)

            Button("Continue", action: onContinue)
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))

            Button {
                state.skipOnboarding()
            } label: {
                Text("Skip onboarding")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.52))
                    .padding(.vertical, 2)
            }
            .buttonStyle(.plain)
            .padding(.top, 10)
        }
        .onAppear {
            if state.cleanCaptureMode {
                appeared = true
            } else {
                withAnimation(.spring(duration: 0.45, bounce: 0.2)) {
                    appeared = true
                }
                withAnimation(.easeInOut(duration: 2.3).repeatForever(autoreverses: true)) {
                    floating = true
                }
            }
        }
    }
}

struct WhereFridayLivesStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    @State private var flown = false
    @State private var arrived = false

    var body: some View {
        VStack(spacing: 0) {
            FridayBrandMark(color: state.pickedCursorColor.color, size: 62, blinking: !state.cleanCaptureMode, glowing: true)
                .opacity(flown ? 0 : 1)
                .padding(.top, 8)
                .padding(.bottom, 22)

            IntroHeaderBlock(
                title: "I live in your notch now.",
                subtitle: arrived
                    ? "There I am. Hover your Mac's notch up top to find me."
                    : "Watch me fly up to my new home."
            )

            Spacer(minLength: 16)

            Button("Give me a home", action: onContinue)
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
        }
        .task {
            guard !state.cleanCaptureMode else { return }
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { flown = true }
            FridayOnboardingCoordinator.shared.flyMarkToIsland(duration: 2.2, keepWindow: true) {
                withAnimation(.easeOut(duration: 0.25)) { arrived = true }
                state.onPlaySound?("gel-pop-1.wav")
            }
        }
    }
}

struct FridayGetsLostStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onChooseDock: (Bool) -> Void

    private let crowdedSymbols: [String] = [
        "icloud",
        "speaker.wave.2.fill",
        "bolt.fill",
        "wifi",
        "battery.75percent",
        "magnifyingglass",
        "switch.2"
    ]

    var body: some View {
        VStack(spacing: 0) {
            IntroHeaderBlock(
                title: "Sometimes Friday gets lost",
                subtitle: "If you have too many things in the menubar, you won't see Friday. You can add it to your Dock if your menubar is too crowded."
            )

            Spacer(minLength: 14)

            VStack(spacing: 12) {
                menubarMock
                dockPreviewCard
            }

            Spacer(minLength: 16)

            VStack(spacing: 8) {
                Button {
                    onChooseDock(true)
                } label: {
                    Text("Add it to your Dock")
                        .frame(width: 224)
                }
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))

                Button {
                    onChooseDock(false)
                } label: {
                    Text("All good, keep menubar")
                        .frame(width: 224)
                }
                .buttonStyle(FridaySecondaryButtonStyle())
            }
        }
    }

    private var menubarMock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Crowded menubar")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer()
                Text("Hidden behind notch")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.4))
            }

            HStack(spacing: 0) {
                HStack(spacing: 7) {
                    Image(systemName: "apple.logo")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Finder")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(Color.white.opacity(0.75))

                Spacer(minLength: 8)

                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(
                            state.pickedCursorColor.color.opacity(0.65),
                            style: StrokeStyle(lineWidth: 1, dash: [2.5, 2])
                        )
                        .frame(width: 20, height: 18)

                    FridayBrandMark(
                        color: .white.opacity(0.34),
                        size: 11,
                        blinking: false,
                        glowing: false
                    )
                }
                .padding(.trailing, 7)

                HStack(spacing: 9) {
                    ForEach(crowdedSymbols, id: \.self) { symbol in
                        Image(systemName: symbol)
                            .font(.system(size: symbol == "battery.75percent" ? 13 : 11.5, weight: .semibold))
                            .foregroundStyle(Color.white)
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.black)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    )
            )
        }
    }

    private var dockPreviewCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("macOS Dock")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer()
                Text("Always visible")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(FridayPaperPalette.successGreen)
            }

            HStack(spacing: 10) {
                dockTile(symbol: "face.smiling", tint: Color(red: 0.22, green: 0.56, blue: 0.98))
                dockTile(symbol: "safari.fill", tint: Color(red: 0.18, green: 0.66, blue: 0.98))
                dockTile(symbol: "message.fill", tint: Color(red: 0.22, green: 0.80, blue: 0.42))
                dockTile(symbol: "note.text", tint: Color(red: 0.96, green: 0.74, blue: 0.20))

                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 1, height: 28)

                VStack(spacing: 3) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 38, height: 38)
                        .shadow(color: state.pickedCursorColor.color.opacity(0.38), radius: 8, y: 2)

                    Circle()
                        .fill(Color.white)
                        .frame(width: 3.5, height: 3.5)
                }

                dockTile(symbol: "terminal.fill", tint: Color.white.opacity(0.75))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
                    )
            )
        }
    }

    private func dockTile(symbol: String, tint: Color) -> some View {
        VStack(spacing: 3) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.white.opacity(0.07))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
                    )
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 34, height: 34)

            Color.clear
                .frame(width: 3.5, height: 3.5)
        }
    }
}

struct WhereHeardAboutStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            IntroHeaderBlock(
                title: "Where'd you hear about us? (optional)",
                subtitle: "We're a tiny team, and knowing where you heard about us helps a ton."
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    FridayFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(FridayDiscoveryChannel.allCases) { channel in
                            channelChip(channel)
                        }
                    }

                    if state.pickedDiscoveryChannel == .other {
                        TextField("Where did you find us?", text: $state.otherDiscoveryDetail)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.white.opacity(0.07))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(state.pickedCursorColor.color.opacity(0.55), lineWidth: 1)
                                    )
                            )
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(.vertical, 14)
            }
            .scrollIndicators(.automatic)

            HStack(spacing: 10) {
                Button("Skip") {
                    state.pickedDiscoveryChannel = nil
                    state.otherDiscoveryDetail = ""
                    onContinue()
                }
                .buttonStyle(FridaySecondaryButtonStyle())

                Button("Continue", action: onContinue)
                    .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
            }
            .padding(.top, 10)
        }
    }

    private func channelChip(_ channel: FridayDiscoveryChannel) -> some View {
        let isSelected = state.pickedDiscoveryChannel == channel
        return Button {
            withAnimation(.spring(duration: 0.22, bounce: 0.18)) {
                state.pickedDiscoveryChannel = isSelected ? nil : channel
            }
            state.onPlaySound?("gel-pop-1.wav")
        } label: {
            HStack(spacing: 7) {
                FridayAssetIcon(
                    assetName: channel.assetName,
                    fallbackSymbol: channel.fallbackSymbol,
                    tint: .white,
                    size: 15
                )
                Text(channel.title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(Color.white)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? state.pickedCursorColor.color.opacity(0.22) : Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isSelected ? state.pickedCursorColor.color : Color.white.opacity(0.12),
                                lineWidth: isSelected ? 1 : 0.5
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }
}
