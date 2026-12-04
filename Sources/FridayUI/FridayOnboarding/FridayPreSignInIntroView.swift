import SwiftUI

public struct FridayPreSignInIntroView: View {
    @ObservedObject public var state: FridayOnboardingState

    @State private var previousStepIndex = 0
    @State private var movingForward = true

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var currentStep: FridayPreSignInStep {
        if case .preSignIn(let step) = state.stage {
            return step
        }
        return .whatIsFriday
    }

    public var body: some View {
        FridayDarkPanelSurface(cornerRadius: 22, accentGlow: state.pickedCursorColor.color) {
            VStack(spacing: 0) {
                if currentStep != .whatIsFriday {
                    HStack {
                        Button {
                            withAnimation(.spring(duration: 0.3, bounce: 0.12)) {
                                state.backPreSignIn()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 10, weight: .semibold))
                                Text("Back")
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .foregroundStyle(Color.white.opacity(0.55))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Spacer(minLength: 0)
                    }
                    .padding(.bottom, 8)
                }

                ZStack {
                    stepContent(for: currentStep)
                        .id(currentStep)
                        .transition(stepTransition)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 440)
        .frame(maxHeight: .infinity)
        .onAppear {
            previousStepIndex = currentStep.index
        }
        .onChange(of: currentStep) { _, newStep in
            movingForward = newStep.index >= previousStepIndex
            previousStepIndex = newStep.index
        }
    }

    private var stepTransition: AnyTransition {
        let insertionEdge: Edge = movingForward ? .trailing : .leading
        let removalEdge: Edge = movingForward ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: insertionEdge).combined(with: .opacity),
            removal: .move(edge: removalEdge).combined(with: .opacity)
        )
    }

    @ViewBuilder
    private func stepContent(for step: FridayPreSignInStep) -> some View {
        switch step {
        case .whatIsFriday:
            WhatIsFridayStepView(state: state, onContinue: advanceWithSpring)
        case .whereFridayLives:
            WhereFridayLivesStepView(state: state, onContinue: advanceWithSpring)
        case .fridayGetsLost:
            FridayGetsLostStepView(state: state, onChooseDock: { addToDock in
                state.addedToDock = addToDock
                state.onDockChosen?(addToDock)
                advanceWithSpring()
            })
        case .whereHeardAbout:
            WhereHeardAboutStepView(state: state, onContinue: advanceWithSpring)
        case .pickLanguage:
            PickLanguageStepView(state: state, onContinue: advanceWithSpring)
        case .pickVoiceLanguage:
            PickVoiceLanguageStepView(state: state, onContinue: advanceWithSpring)
        case .openFriday:
            OpenFridayColorStepView(state: state, onContinue: advanceWithSpring)
        case .hatched:
            HatchedAndVoiceStepView(state: state, onContinue: advanceWithSpring)
        case .skillSelection:
            SkillSelectionStepView(state: state, onContinue: advanceWithSpring)
        case .subagents:
            SubagentsInstallStepView(state: state, onContinue: advanceWithSpring)
        case .readyToStart:
            ReadyToStartStepView(state: state)
        }
    }

    private func advanceWithSpring() {
        withAnimation(.spring(duration: 0.32, bounce: 0.14)) {
            state.advancePreSignIn()
        }
    }
}

let scrollFadeMask = LinearGradient(
    stops: [
        .init(color: .black, location: 0),
        .init(color: .black, location: 0.84),
        .init(color: .clear, location: 1),
    ],
    startPoint: .top,
    endPoint: .bottom
)

struct LanguageOptionRow: View {
    let lang: FridayAppLanguage
    let isSelected: Bool
    let accentColor: Color
    let verticalPadding: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(lang.native)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)

                if lang.native != lang.english {
                    Text(lang.english)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.5))
                        .lineLimit(1)
                }

                if lang.rtl {
                    Text("RTL")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.68))
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(0.10))
                        )
                }

                Spacer(minLength: 6)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(accentColor)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, verticalPadding)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? accentColor.opacity(0.16) : Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isSelected ? accentColor.opacity(0.75) : Color.white.opacity(0.09),
                                lineWidth: isSelected ? 1 : 0.6
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

struct IntroHeaderBlock: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Text(subtitle)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.62))
                .lineSpacing(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }
}

struct FridayFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 392
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            totalWidth = max(totalWidth, currentX + size.width)
            currentX += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }

        return CGSize(width: min(maxWidth, totalWidth), height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
