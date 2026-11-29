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
    let onSend: () -> Void
    let onStop: () -> Void
    @FocusState private var focused: Bool

    public static let focus = Notification.Name("FridayComposerFocus")

    public init(text: Binding<String>, replying: Bool, attachments: Int = 0, onAttach: (() -> Void)? = nil,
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
        self.onSend = onSend
        self.onStop = onStop
    }

    public init(text: Binding<String>, replying: Bool, images: Binding<[Data]>, files: Binding<[ChatFile]>,
                dictating: Bool = false, onCamera: (() -> Void)? = nil, onPhotos: (() -> Void)? = nil,
                onFiles: (() -> Void)? = nil, onDictate: (() -> Void)? = nil, onVoice: (() -> Void)? = nil,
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
        self.onSend = onSend
        self.onStop = onStop
    }

    private var hasAttachments: Bool { !images.isEmpty || !files.isEmpty || legacyAttachments > 0 }
    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !hasAttachments }
    private var hasPlusMenu: Bool { onCamera != nil || onPhotos != nil || onFiles != nil }

    public var body: some View {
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
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 36, height: 36)
                            .background(ChatTheme.surfaceSubtle, in: Circle())
                    }
                    .accessibilityLabel("Attach")
                    .accessibilityIdentifier("composer-plus")
                } else if let onAttach {
                    Button(action: onAttach) {
                        Image(systemName: legacyAttachments > 0 ? "photo.fill" : "plus")
                            .font(.title3)
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add a photo")
                }

                TextField("Ask Friday", text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...8)
                    .focused($focused)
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
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(dictating ? Color.red : Color.secondary)
                            .frame(width: 34, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(dictating ? "Stop dictation" : "Dictate")
                }

                if replying {
                    Button(action: onStop) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 34, height: 34)
                            .foregroundStyle(ChatTheme.background)
                            .background(Color.primary, in: Circle())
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
                            .foregroundStyle(ChatTheme.background)
                            .background(Color.primary, in: Circle())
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
                            .foregroundStyle(.white)
                            .background(!empty ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(empty)
                    .accessibilityLabel("Send")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.composer))
        .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.composer).stroke(ChatTheme.hairline, lineWidth: 1))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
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
                        }
                        Button {
                            images.remove(at: index)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.black.opacity(0.75))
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
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.name)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Text(formatFileSize(file.size))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: 140, alignment: .leading)
                        Button {
                            files.removeAll { $0.id == file.id }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(file.name)")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(ChatTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(ChatTheme.hairline, lineWidth: 0.75))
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
    let onSelect: (String) -> Void

    public init(waitlisted: Bool = false, suggestions: [ChatSuggestion] = ChatSuggestion.defaults, onSelect: @escaping (String) -> Void) {
        self.waitlisted = waitlisted
        self.suggestions = suggestions
        self.onSelect = onSelect
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 48)
                VStack(spacing: 10) {
                    Text(waitlisted ? "You're on the list" : "What can I help with?")
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    if waitlisted {
                        Text("We'll email you when Friday Cloud opens for your account.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                }

                if !waitlisted {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(suggestions) { item in
                            Button {
                                ChatHaptics.tap()
                                onSelect(item.prompt)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Image(systemName: item.symbol)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                    Text(item.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(item.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                                .padding(12)
                                .background(ChatTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.card))
                                .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.card).stroke(ChatTheme.hairline, lineWidth: 1))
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
    }
}
