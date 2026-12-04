import SwiftUI

struct PickLanguageStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            IntroHeaderBlock(
                title: "Choose your language",
                subtitle: "You can change this later in Settings."
            )
            .padding(.bottom, 14)

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(FridayOnboardingCatalog.languages) { lang in
                        LanguageOptionRow(
                            lang: lang,
                            isSelected: state.pickedAppLanguageCode == lang.code,
                            accentColor: state.pickedCursorColor.color,
                            verticalPadding: 9
                        ) {
                            withAnimation(.spring(duration: 0.2, bounce: 0.14)) {
                                state.pickedAppLanguageCode = lang.code
                            }
                            UserDefaults.standard.set(lang.code, forKey: "appLanguage")
                            state.onPlaySound?("gel-pop-1.wav")
                        }
                    }
                }
                .padding(.top, 2)
                .padding(.bottom, 22)
            }
            .scrollIndicators(.automatic)
            .mask(scrollFadeMask)

            Button("Continue", action: onContinue)
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
                .padding(.top, 14)
        }
    }
}

struct PickVoiceLanguageStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    private var filteredLanguages: [FridayAppLanguage] {
        let query = state.voiceLanguageSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return FridayOnboardingCatalog.languages }
        return FridayOnboardingCatalog.languages.filter {
            $0.native.lowercased().contains(query)
                || $0.english.lowercased().contains(query)
                || $0.code.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            IntroHeaderBlock(
                title: "Choose the language you speak in",
                subtitle: "This is the language you speak in day-to-day."
            )
            .padding(.bottom, 12)

            VStack(spacing: 8) {
                autoOptionCard

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.45))

                    TextField("Search languages...", text: $state.voiceLanguageSearch)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(Color.white)

                    if !state.voiceLanguageSearch.isEmpty {
                        Button {
                            state.voiceLanguageSearch = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.white.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.07))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7)
                        )
                )
            }
            .padding(.bottom, 8)

            ScrollView {
                LazyVStack(spacing: 6) {
                    if filteredLanguages.isEmpty {
                        VStack(spacing: 8) {
                            Text("No matching languages")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.55))
                            Button("Clear search") {
                                state.voiceLanguageSearch = ""
                            }
                            .buttonStyle(FridaySecondaryButtonStyle())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                    } else {
                        ForEach(filteredLanguages) { lang in
                            LanguageOptionRow(
                                lang: lang,
                                isSelected: state.pickedVoiceLanguageCode == lang.code,
                                accentColor: state.pickedCursorColor.color,
                                verticalPadding: 8.5
                            ) {
                                selectVoiceLanguage(lang.code)
                            }
                        }
                    }
                }
                .padding(.top, 2)
                .padding(.bottom, 22)
            }
            .scrollIndicators(.automatic)
            .mask(scrollFadeMask)

            Button("Continue", action: onContinue)
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
                .padding(.top, 12)
        }
    }

    private func selectVoiceLanguage(_ code: String) {
        withAnimation(.spring(duration: 0.2, bounce: 0.14)) {
            state.pickedVoiceLanguageCode = code
        }
        UserDefaults.standard.set(code, forKey: "voiceLanguage")
        NotificationCenter.default.post(name: Notification.Name("FridayWakeChanged"), object: nil)
        state.onPlaySound?("gel-pop-1.wav")
    }

    private var autoOptionCard: some View {
        let isSelected = state.pickedVoiceLanguageCode == "auto"
        return Button {
            selectVoiceLanguage("auto")
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(state.pickedCursorColor.color.opacity(0.2))
                        .frame(width: 30, height: 30)
                    Image(systemName: "waveform.and.mic")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(state.pickedCursorColor.color)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Any language you speak")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Text("Auto-detects as you switch between languages")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.5))
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(state.pickedCursorColor.color)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? state.pickedCursorColor.color.opacity(0.18) : Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(
                                isSelected ? state.pickedCursorColor.color : Color.white.opacity(0.14),
                                lineWidth: isSelected ? 1.1 : 0.7
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

struct OpenFridayColorStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    @State private var bounceScale: CGFloat = 1.0
    @AppStorage(FaceSettings.avatarKey) private var avatarRaw = EyeAvatar.classic.rawValue

    var body: some View {
        VStack(spacing: 0) {
            IntroHeaderBlock(
                title: "Pick my eyes and color",
                subtitle: "Click to bring me to life. You can change both later."
            )

            Spacer(minLength: 14)

            FridayBrandMark(color: state.pickedCursorColor.color, size: 64, glowing: true)
                .id(avatarRaw)
                .scaleEffect(bounceScale)

            Spacer(minLength: 16)

            avatarPickerRow

            Spacer(minLength: 14)

            colorPickerRow

            Spacer(minLength: 18)

            Button("Bring me to life", action: onContinue)
                .buttonStyle(FridayGelButtonStyle(fill: state.pickedCursorColor.color, foreground: .black))
        }
    }

    private var avatarPickerRow: some View {
        HStack(spacing: 8) {
            ForEach(EyeAvatar.allCases) { avatar in
                let isSelected = avatar.rawValue == avatarRaw
                let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                Button {
                    avatarRaw = avatar.rawValue
                    FaceSettings.recordLocalChange(avatar: avatar)
                    state.onPlaySound?("gel-pop-1.wav")
                } label: {
                    VStack(spacing: 5) {
                        FridayFacePreview(avatar: avatar, color: state.pickedCursorColor, mood: .happy)
                            .frame(width: 64, height: 48)
                            .background(shape.fill(Color.black.opacity(0.88)))
                            .overlay(shape.strokeBorder(isSelected ? Color.white.opacity(0.9) : Color.white.opacity(0.12), lineWidth: isSelected ? 2 : 1))
                        Text(avatar.label)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.55))
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var colorPickerRow: some View {
        HStack(spacing: 12) {
            ForEach(EyeColor.allCases) { choice in
                let isSelected = state.pickedCursorColor == choice
                Button {
                    withAnimation(.spring(duration: 0.28, bounce: 0.42)) {
                        state.pickedCursorColor = choice
                        FaceSettings.recordLocalChange(color: choice)
                        bounceScale = 1.12
                    }
                    state.onPlaySound?("gel-pop-1.wav")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                        withAnimation(.spring(duration: 0.32, bounce: 0.35)) {
                            bounceScale = 1.0
                        }
                    }
                } label: {
                    VStack(spacing: 7) {
                        ZStack {
                            Circle()
                                .strokeBorder(isSelected ? Color.white.opacity(0.9) : Color.clear, lineWidth: 2)
                                .frame(width: 48, height: 48)

                            Circle()
                                .fill(choice.color)
                                .frame(width: 38, height: 38)
                                .overlay(
                                    Circle()
                                        .fill(
                                            LinearGradient(
                                                colors: [Color.white.opacity(0.36), Color.clear],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                )
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.28), lineWidth: 1.5)
                                )
                                .shadow(color: choice.color.opacity(isSelected ? 0.65 : 0.4), radius: 10, y: 5)
                                .scaleEffect(isSelected ? 1.06 : 1.0)
                        }

                        Text(choice.label)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.55))
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}
