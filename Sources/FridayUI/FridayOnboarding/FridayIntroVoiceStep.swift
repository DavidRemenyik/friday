import SwiftUI

struct HatchedAndVoiceStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    private var voices: [FridayVoiceOption] {
        FridayOnboardingCatalog.voices
    }

    private var selectedIndex: Int {
        voices.firstIndex(where: { $0.id == state.pickedVoiceID }) ?? 0
    }

    private var selectedVoice: FridayVoiceOption {
        voices[selectedIndex]
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                FridayBrandMark(
                    color: state.pickedCursorColor.color,
                    size: 46,
                    asCursor: state.hatchCompleted,
                    glowing: true
                )
                .scaleEffect(state.isHatchFlying ? 1.14 : 1.0)
                .rotationEffect(.degrees(state.isHatchFlying ? -10 : 0))
                .animation(.spring(duration: 0.4, bounce: 0.34), value: state.hatchCompleted)
                .animation(.spring(duration: 0.32, bounce: 0.28), value: state.isHatchFlying)

                HStack {
                    Spacer()
                    Button {
                        state.triggerHatchAnimation()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Replay")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(Color.white.opacity(0.55))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(0.06))
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(height: 50)
            .padding(.bottom, 8)

            IntroHeaderBlock(
                title: "Each step is a different Friday voice.",
                subtitle: "Drag to discover voices, or use arrow keys to move between voices."
            )
            .padding(.bottom, 12)

            variantSegmentedToggle
                .padding(.bottom, 12)

            if state.voicePickerVariant == .slider {
                sliderVoiceView
            } else {
                checklistVoiceView
            }

            Spacer(minLength: 10)

            Button("Power me up", action: onContinue)
                .buttonStyle(FridayGelButtonStyle(fill: state.pickedCursorColor.color, foreground: .black))
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) {
            stepVoice(by: -1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            stepVoice(by: 1)
            return .handled
        }
    }

    private var variantSegmentedToggle: some View {
        HStack(spacing: 3) {
            ForEach(FridayVoicePickerVariant.allCases) { variant in
                let active = state.voicePickerVariant == variant
                Button {
                    withAnimation(.spring(duration: 0.22, bounce: 0.14)) {
                        state.voicePickerVariant = variant
                    }
                } label: {
                    Text(variant == .slider ? "Slider" : "Checklist")
                        .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Color.black : Color.white.opacity(0.68))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(active ? Color.white : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(Color.white.opacity(0.08))
        )
    }

    private var sliderVoiceView: some View {
        VStack(spacing: 12) {
            VStack(spacing: 4) {
                GeometryReader { geo in
                    let inset: CGFloat = 12
                    let usableWidth = max(1, geo.size.width - inset * 2)
                    let count = max(2, voices.count)
                    let stepSpacing = usableWidth / CGFloat(count - 1)
                    let thumbX = inset + CGFloat(selectedIndex) * stepSpacing

                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.12))
                            .frame(height: 5)
                            .padding(.horizontal, inset)

                        Capsule()
                            .fill(state.pickedCursorColor.color)
                            .frame(width: max(5, thumbX - inset), height: 5)
                            .padding(.leading, inset)
                            .shadow(color: state.pickedCursorColor.color.opacity(0.55), radius: 6)

                        ForEach(Array(voices.enumerated()), id: \.element.id) { idx, voice in
                            let x = inset + CGFloat(idx) * stepSpacing
                            let isActive = idx == selectedIndex
                            Button {
                                selectVoice(voice)
                            } label: {
                                Circle()
                                    .fill(idx <= selectedIndex ? state.pickedCursorColor.color : Color.white.opacity(0.22))
                                    .frame(width: isActive ? 14 : 9, height: isActive ? 14 : 9)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(
                                                idx <= selectedIndex ? Color.white.opacity(0.9) : Color.white.opacity(0.18),
                                                lineWidth: 1.2
                                            )
                                    )
                                    .shadow(
                                        color: idx <= selectedIndex ? state.pickedCursorColor.color.opacity(0.65) : .clear,
                                        radius: isActive ? 7 : 3
                                    )
                            }
                            .buttonStyle(.plain)
                            .position(x: x, y: 18)
                        }

                        Circle()
                            .fill(state.pickedCursorColor.color)
                            .frame(width: 20, height: 20)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white, lineWidth: 2)
                            )
                            .shadow(color: state.pickedCursorColor.color.opacity(0.65), radius: 8)
                            .position(x: thumbX, y: 18)
                            .allowsHitTesting(false)
                    }
                    .frame(height: 36)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let clampedX = min(max(value.location.x - inset, 0), usableWidth)
                                let rawIdx = Int(round(clampedX / stepSpacing))
                                let boundedIdx = min(max(rawIdx, 0), voices.count - 1)
                                if boundedIdx != selectedIndex {
                                    selectVoice(voices[boundedIdx])
                                }
                            }
                    )
                }
                .frame(height: 36)

                HStack(spacing: 0) {
                    ForEach(Array(voices.enumerated()), id: \.element.id) { idx, voice in
                        Button {
                            selectVoice(voice)
                        } label: {
                            Text(String(voice.name.prefix(3)))
                                .font(.system(size: 9.5, weight: idx == selectedIndex ? .semibold : .regular))
                                .foregroundStyle(idx == selectedIndex ? Color.white : Color.white.opacity(0.4))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 7) {
                        Text(selectedVoice.name)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.white)

                        Text(selectedVoice.trait)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.92))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule()
                                    .fill(state.pickedCursorColor.color.opacity(0.28))
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(state.pickedCursorColor.color.opacity(0.5), lineWidth: 0.6)
                                    )
                            )
                    }

                    Text(selectedVoice.blurb)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.62))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Button {
                    state.onPreviewVoice?(selectedVoice)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("Preview")
                    }
                }
                .buttonStyle(FridayGelButtonStyle(fill: state.pickedCursorColor.color, foreground: .white, compact: true))
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(state.pickedCursorColor.color.opacity(0.32), lineWidth: 1)
                    )
            )
        }
    }

    private var checklistVoiceView: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(voices) { voice in
                    let isSelected = voice.id == state.pickedVoiceID
                    HStack(spacing: 8) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(isSelected ? state.pickedCursorColor.color : Color.white.opacity(0.24))

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(voice.name)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Color.white)
                                Text(voice.trait)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(isSelected ? Color.white.opacity(0.92) : Color.white.opacity(0.62))
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Capsule()
                                            .fill(isSelected ? state.pickedCursorColor.color.opacity(0.28) : Color.white.opacity(0.08))
                                    )
                            }
                            Text(voice.blurb)
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(Color.white.opacity(0.52))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        Button {
                            selectVoice(voice)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.75))
                                .frame(width: 24, height: 24)
                                .background(
                                    Circle()
                                        .fill(isSelected ? state.pickedCursorColor.color : Color.white.opacity(0.09))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7.5)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isSelected ? state.pickedCursorColor.color.opacity(0.16) : Color.white.opacity(0.05))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? state.pickedCursorColor.color.opacity(0.75) : Color.white.opacity(0.09),
                                        lineWidth: isSelected ? 1 : 0.6
                                    )
                            )
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectVoice(voice)
                    }
                }
            }
        }
        .frame(height: 170)
        .scrollIndicators(.automatic)
    }

    private func selectVoice(_ voice: FridayVoiceOption) {
        withAnimation(.spring(duration: 0.22, bounce: 0.16)) {
            state.pickedVoiceID = voice.id
        }
        UserDefaults.standard.set(voice.id, forKey: "voice")
        state.onPreviewVoice?(voice)
    }

    private func stepVoice(by delta: Int) {
        let nextIndex = min(max(selectedIndex + delta, 0), voices.count - 1)
        guard nextIndex != selectedIndex else { return }
        selectVoice(voices[nextIndex])
    }
}
