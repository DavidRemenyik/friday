import SwiftUI

public struct ComposerView: View {
    @Binding var text: String
    let replying: Bool
    let legacyAttachments: Int
    @Binding var images: [Data]
    @Binding var files: [ChatFile]
    let dictating: Bool
    let onAttach: (() -> Void)?
    let onCamera: (() -> Void)?
    let onPhotos: (() -> Void)?
    let onFiles: (() -> Void)?
    let onDictate: (() -> Void)?
    let onVoice: (() -> Void)?
    let onFocusChange: ((Bool) -> Void)?
    let onSend: () -> Void
    let onStop: () -> Void
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public static let focus = Notification.Name("FridayComposerFocus")

    public init(text: Binding<String>, replying: Bool, attachments: Int = 0, onAttach: (() -> Void)? = nil,
                onFocusChange: ((Bool) -> Void)? = nil,
                onSend: @escaping () -> Void, onStop: @escaping () -> Void) {
        _text = text
        self.replying = replying
        legacyAttachments = attachments
        _images = .constant([])
        _files = .constant([])
        dictating = false
        self.onAttach = onAttach
        onCamera = nil
        onPhotos = nil
        onFiles = nil
        onDictate = nil
        onVoice = nil
        self.onFocusChange = onFocusChange
        self.onSend = onSend
        self.onStop = onStop
    }

    public init(text: Binding<String>, replying: Bool, images: Binding<[Data]>, files: Binding<[ChatFile]>,
                dictating: Bool = false, onCamera: (() -> Void)? = nil, onPhotos: (() -> Void)? = nil,
                onFiles: (() -> Void)? = nil, onDictate: (() -> Void)? = nil, onVoice: (() -> Void)? = nil,
                onFocusChange: ((Bool) -> Void)? = nil,
                onSend: @escaping () -> Void, onStop: @escaping () -> Void) {
        _text = text
        self.replying = replying
        legacyAttachments = 0
        _images = images
        _files = files
        self.dictating = dictating
        onAttach = nil
        self.onCamera = onCamera
        self.onPhotos = onPhotos
        self.onFiles = onFiles
        self.onDictate = onDictate
        self.onVoice = onVoice
        self.onFocusChange = onFocusChange
        self.onSend = onSend
        self.onStop = onStop
    }

    private var hasAttachments: Bool { !images.isEmpty || !files.isEmpty || legacyAttachments > 0 }
    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !hasAttachments }
    private var hasPlusMenu: Bool { onCamera != nil || onPhotos != nil || onFiles != nil }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: ChatTheme.Radius.composer, style: .continuous)
        let mint = ChatTheme.mint(colorScheme)
        let onMint = ChatTheme.onMint(colorScheme)

        VStack(spacing: 0) {
            if !images.isEmpty || !files.isEmpty {
                AttachmentChipsRow(images: $images, files: $files)
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
            }

            HStack(alignment: .bottom, spacing: 6) {
                if hasPlusMenu {
                    Menu {
                        if let onCamera {
                            Button("Camera", systemImage: "camera", action: onCamera)
                        }
                        if let onPhotos {
                            Button("Photos", systemImage: "photo.on.rectangle", action: onPhotos)
                        }
                        if let onFiles {
                            Button("Files", systemImage: "doc", action: onFiles)
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(ChatTheme.inkPrimary)
                            .frame(width: 36, height: 36)
                            .background(ChatTheme.surfaceSubtle, in: Circle())
                            .overlay(Circle().strokeBorder(ChatTheme.hairline, lineWidth: 0.75))
                    }
                    .accessibilityLabel("Attach")
                    .accessibilityIdentifier("composer-plus")
                } else if let onAttach {
                    Button(action: onAttach) {
                        Image(systemName: legacyAttachments > 0 ? "photo.fill" : "plus")
                            .font(.title3)
                            .foregroundStyle(ChatTheme.inkPrimary)
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add a photo")
                }

                TextField("Ask Friday", text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .foregroundStyle(ChatTheme.inkPrimary)
                    .tint(mint)
                    .lineLimit(1...8)
                    .focused($focused)
                    .onChange(of: focused) { _, isFocused in
                        onFocusChange?(isFocused)
                    }
                    .onReceive(NotificationCenter.default.publisher(for: Self.focus)) { focused = $0.object as? Bool ?? true }
                    .padding(.vertical, 8)
                    .padding(.leading, hasPlusMenu || onAttach != nil ? 4 : 10)
                    .onSubmit {
                        if !replying && !empty {
                            ChatHaptics.send()
                            onSend()
                        }
                    }

                if let onDictate {
                    Button {
                        ChatHaptics.tap()
                        onDictate()
                    } label: {
                        Image(systemName: dictating ? "stop.circle.fill" : "mic")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(dictating ? ChatTheme.danger : ChatTheme.inkSecondary)
                            .frame(width: 34, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(dictating ? "Stop dictation" : "Dictate")
                }

                if replying {
                    Button(action: onStop) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 34, height: 34)
                            .foregroundStyle(onMint)
                            .background(mint, in: Circle())
                            .shadow(color: mint.opacity(colorScheme == .dark ? 0.35 : 0.20), radius: 8)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Stop")
                } else if empty, let onVoice {
                    Button {
                        ChatHaptics.tap()
                        onVoice()
                    } label: {
                        Image(systemName: "waveform")
                            .font(.system(size: 15, weight: .bold))
                            .frame(width: 34, height: 34)
                            .foregroundStyle(onMint)
                            .background(mint, in: Circle())
                            .shadow(color: mint.opacity(colorScheme == .dark ? 0.30 : 0.18), radius: 7)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Talk")
                } else {
                    Button {
                        ChatHaptics.send()
                        onSend()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .bold))
                            .frame(width: 34, height: 34)
                            .foregroundStyle(!empty ? onMint : ChatTheme.inkMuted)
                            .background(!empty ? AnyShapeStyle(mint) : AnyShapeStyle(ChatTheme.surfaceSubtle), in: Circle())
                            .shadow(color: !empty ? mint.opacity(colorScheme == .dark ? 0.34 : 0.18) : .clear, radius: 8)
                    }
                    .buttonStyle(.plain)
                    .disabled(empty)
                    .accessibilityLabel("Send")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .fridayGlass(
            in: shape,
            interactive: true,
            prominent: true,
            borderColor: replying ? mint.opacity(0.60) : (focused ? ChatTheme.hairlineStrong : ChatTheme.hairline),
            borderWidth: replying ? 1.25 : (focused ? 1.05 : 0.85)
        )
        .overlay {
            if replying {
                ComposerPulseRing(shape: shape, color: mint, reduceMotion: reduceMotion)
            }
        }
        .shadow(
            color: replying ? mint.opacity(colorScheme == .dark ? 0.24 : 0.14) : Color.black.opacity(colorScheme == .dark ? 0.28 : 0.06),
            radius: replying ? 14 : 10,
            y: replying ? 0 : 4
        )
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
}

private struct ComposerPulseRing<S: InsettableShape>: View {
    let shape: S
    let color: Color
    let reduceMotion: Bool

    var body: some View {
        if reduceMotion {
            shape.strokeBorder(color.opacity(0.75), lineWidth: 1.5)
                .allowsHitTesting(false)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let pulse = 0.45 + 0.45 * sin(t * 3.4)
                let angle = Angle.radians((t * 1.4).truncatingRemainder(dividingBy: .pi * 2))
                ZStack {
                    shape.strokeBorder(
                        AngularGradient(
                            gradient: Gradient(colors: [
                                color.opacity(0.18),
                                color.opacity(0.85),
                                color.opacity(0.25),
                                color.opacity(0.65),
                                color.opacity(0.18),
                            ]),
                            center: .center,
                            angle: angle
                        ),
                        lineWidth: 1.6
                    )
                    shape.strokeBorder(color.opacity(0.28 * pulse), lineWidth: 3.5)
                        .blur(radius: 3)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

private struct AttachmentChipsRow: View {
    @Binding var images: [Data]
    @Binding var files: [ChatFile]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(images.enumerated()), id: \.offset) { index, data in
                    ZStack(alignment: .topTrailing) {
                        if let img = imageFromData(data) {
                            img.resizable().scaledToFill()
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(ChatTheme.hairline, lineWidth: 0.75))
                        }
                        Button {
                            images.remove(at: index)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.black.opacity(0.8))
                        }
                        .buttonStyle(.plain)
                        .offset(x: 4, y: -4)
                        .accessibilityLabel("Remove image")
                    }
                    .padding(.top, 4)
                    .padding(.trailing, 4)
                }

                ForEach(files) { file in
                    HStack(spacing: 8) {
                        Image(systemName: file.mime == "application/pdf" ? "doc.richtext" : "doc.text")
                            .font(.subheadline)
                            .foregroundStyle(ChatTheme.mint)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.name)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(ChatTheme.inkPrimary)
                                .lineLimit(1)
                            Text(formatFileSize(file.size))
                                .font(.caption2)
                                .foregroundStyle(ChatTheme.inkSecondary)
                        }
                        .frame(maxWidth: 140, alignment: .leading)
                        Button {
                            files.removeAll { $0.id == file.id }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.callout)
                                .foregroundStyle(ChatTheme.inkMuted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(file.name)")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .fridayGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
    }

    private func imageFromData(_ data: Data) -> Image? {
        #if canImport(UIKit)
        return UIImage(data: data).map(Image.init(uiImage:))
        #else
        return NSImage(data: data).map(Image.init(nsImage:))
        #endif
    }
}

public struct ChatSuggestion: Identifiable, Hashable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let symbol: String
    public let prompt: String

    public init(title: String, subtitle: String, symbol: String, prompt: String) {
        id = title
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.prompt = prompt
    }

    public static let defaults: [ChatSuggestion] = [
        ChatSuggestion(title: "Catch me up", subtitle: "Summarize today's Mac activity", symbol: "clock", prompt: "What did I work on today?"),
        ChatSuggestion(title: "Check Today", subtitle: "Review open tasks and notes", symbol: "checklist", prompt: "What is on my Today list?"),
        ChatSuggestion(title: "Explain visually", subtitle: "Break down a topic with a diagram", symbol: "point.3.connected.trianglepath.dotted", prompt: "Explain how OAuth PKCE works with a Mermaid diagram."),
        ChatSuggestion(title: "Search the web", subtitle: "Find current answers with sources", symbol: "globe", prompt: "Search the latest Swift 6 concurrency changes with sources."),
    ]
}

public struct EmptySuggestionsView: View {
    let waitlisted: Bool
    let suggestions: [ChatSuggestion]
    let draft: String
    let composerFocused: Bool
    let onSelect: (String) -> Void

    @State private var awake = false
    @State private var cheering = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        waitlisted: Bool = false,
        suggestions: [ChatSuggestion] = ChatSuggestion.defaults,
        draft: String = "",
        composerFocused: Bool = false,
        onSelect: @escaping (String) -> Void
    ) {
        self.waitlisted = waitlisted
        self.suggestions = suggestions
        self.draft = draft
        self.composerFocused = composerFocused
        self.onSelect = onSelect
    }

    private var isTyping: Bool {
        !draft.isEmpty || composerFocused
    }

    private var gazeVector: CGPoint {
        guard isTyping else { return .zero }
        let progress = min(1.0, Double(draft.count % 42) / 42.0)
        let x = draft.isEmpty ? 0.0 : (-0.42 + progress * 0.84)
        return CGPoint(x: x, y: 0.88)
    }

    public var body: some View {
        let mint = ChatTheme.mint(colorScheme)
        let inputs = FaceInputs(
            phase: .idle,
            awake: awake || isTyping,
            cheer: cheering,
            startAwake: isTyping
        )

        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 42)

                VStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        mint.opacity(colorScheme == .dark ? 0.22 : 0.14),
                                        mint.opacity(colorScheme == .dark ? 0.07 : 0.04),
                                        .clear,
                                    ],
                                    center: .center,
                                    startRadius: 12,
                                    endRadius: 105
                                )
                            )
                            .frame(width: 210, height: 210)

                        FridayFace(
                            inputs: inputs,
                            isLight: false,
                            reduceMotion: reduceMotion,
                            animated: true,
                            gaze: { _ in gazeVector },
                            avatarOverride: .classic,
                            tintOverride: ChatTheme.brandMint,
                            inkOverride: Color(red: 0.03, green: 0.06, blue: 0.045)
                        )
                        .frame(width: 96, height: 60)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(ChatTheme.eyeHousing, in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(
                                LinearGradient(
                                    colors: [ChatTheme.brandMint.opacity(0.48), ChatTheme.hairline],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1.1
                            )
                        )
                        .shadow(color: mint.opacity(colorScheme == .dark ? 0.26 : 0.14), radius: 16, y: 4)
                    }
                    .frame(height: 88)

                    VStack(spacing: 8) {
                        Text(waitlisted ? "You're on the list" : "What can I help with?")
                            .font(ChatTheme.doto(size: 26, weight: 800))
                            .foregroundStyle(ChatTheme.inkPrimary)
                            .multilineTextAlignment(.center)
                            .shadow(color: colorScheme == .dark ? mint.opacity(0.22) : .clear, radius: 10)
                            .padding(.horizontal, 20)

                        if waitlisted {
                            Text("We'll email you when Friday Cloud opens for your account.")
                                .font(.subheadline)
                                .foregroundStyle(ChatTheme.inkSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                        }
                    }
                }

                if !waitlisted {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(suggestions) { item in
                            Button {
                                ChatHaptics.tap()
                                cheering = true
                                Task {
                                    try? await Task.sleep(for: .milliseconds(180))
                                    onSelect(item.prompt)
                                    cheering = false
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Image(systemName: item.symbol)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(mint)
                                    Text(item.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(ChatTheme.inkPrimary)
                                        .lineLimit(1)
                                    Text(item.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(ChatTheme.inkSecondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                                .padding(13)
                                .fridayGlass(
                                    in: RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous),
                                    interactive: true
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: 560)
                }
                Spacer(minLength: 24)
            }
            .frame(maxWidth: .infinity)
        }
        .onAppear {
            if !awake {
                Task {
                    try? await Task.sleep(for: .milliseconds(90))
                    awake = true
                }
            }
        }
    }
}
