import SwiftUI

public struct FridayTourInviteView: View {
    @ObservedObject public var state: FridayOnboardingState
    @State private var isReady = false

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var accent: Color { state.pickedCursorColor.color }

    public var body: some View {
        VStack(spacing: 0) {
            FridayNotchCardShell {
                VStack(spacing: 14) {
                    HStack(spacing: 13) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(accent.opacity(0.14))
                                .frame(width: 50, height: 50)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(accent.opacity(0.28), lineWidth: 1)
                                )
                            FridayBrandMark(color: accent, size: 32, blinking: !state.cleanCaptureMode, glowing: true)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Friday is getting ready…")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color.white)

                            Text("Starting in the background")
                                .font(.system(size: 12.5, weight: .regular))
                                .foregroundStyle(Color.white.opacity(0.62))
                        }

                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 8) {
                        if isReady {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(FridayPaperPalette.successGreen)
                            Text("Ready for your 2-minute tour")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.88))
                        } else {
                            ProgressView()
                                .controlSize(.small)
                                .tint(accent)
                            Text("Starting services…")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.76))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.06))
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                            )
                    )

                    VStack(spacing: 8) {
                        Button {
                            state.startWelcomeTour()
                        } label: {
                            HStack(spacing: 7) {
                                Text("Let's start")
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 12, weight: .bold))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))

                        Button {
                            state.showSkipWinBack = true
                        } label: {
                            Text("Skip demo")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.52))
                                .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
            }
            .frame(width: 420)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            if state.cleanCaptureMode {
                isReady = true
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.95) {
                    withAnimation(.spring(duration: 0.32, bounce: 0.18)) {
                        isReady = true
                    }
                }
            }
        }
    }
}
