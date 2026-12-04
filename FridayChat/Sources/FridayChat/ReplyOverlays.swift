import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct GeneratedImagesGrid: View {
    let images: [String]
    let onTap: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(images.enumerated()), id: \.offset) { _, base64 in
                if let image = decodeChatImage(base64) {
                    Button { onTap(base64) } label: {
                        image
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 320, maxHeight: 320)
                            .clipShape(RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous).strokeBorder(ChatTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

#if os(iOS)
struct GeneratedImageLightbox: View {
    let base64: String
    @State private var saved = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let uiImage = decodeUIImage(base64)
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let uiImage {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .padding()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .tint(.white)
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    if let uiImage {
                        Button {
                            UIImageWriteToSavedPhotosAlbum(uiImage, nil, nil, nil)
                            ChatHaptics.tap()
                            saved = true
                        } label: {
                            Label(saved ? "Saved" : "Save", systemImage: saved ? "checkmark" : "square.and.arrow.down")
                        }
                        .tint(ChatTheme.mint)
                        Spacer()
                        let img = Image(uiImage: uiImage)
                        ShareLink(item: img, preview: SharePreview("Friday Image", image: img)) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        .tint(.white)
                    }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }
}

struct SelectTextSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SelectableTextView(text: text)
                .padding(.horizontal, 12)
                .background(ChatTheme.background.ignoresSafeArea())
                .navigationTitle("Select Text")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .foregroundStyle(ChatTheme.mint)
                    }
                }
        }
        .tint(ChatTheme.mint)
    }
}

private struct SelectableTextView: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.text = text
        return view
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text { uiView.text = text }
    }
}
#endif
