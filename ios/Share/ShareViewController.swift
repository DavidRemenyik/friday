import SwiftUI
import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let model = ShareModel(context: extensionContext)
        let host = UIHostingController(rootView: ShareView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        Task { await model.load() }
    }
}

@MainActor
final class ShareModel: ObservableObject {
    @Published var text = ""
    @Published var link: URL?
    @Published var images: [Data] = []
    @Published var note = ""
    @Published var loading = true
    @Published var failure: String?
    private let context: NSExtensionContext?

    init(context: NSExtensionContext?) {
        self.context = context
    }

    func load() async {
        let providers = (context?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        var texts: [String] = []
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                if let data = await Self.data(provider, UTType.image), let small = Handoff.shrink(data) { images.append(small) }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                if link == nil, let url = await Self.item(provider, UTType.url) as? URL { link = url }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                if let value = await Self.item(provider, UTType.plainText) as? String { texts.append(value) }
            }
        }
        text = texts.joined(separator: "\n\n")
        loading = false
    }

    var message: String {
        [note, text, link?.absoluteString ?? ""].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    var empty: Bool { message.isEmpty && images.isEmpty }

    func send() {
        do {
            try Handoff.save(text: message, images: images)
            context?.completeRequest(returningItems: nil)
        } catch {
            failure = "Friday could not save this. Try again."
        }
    }

    func cancel() {
        context?.cancelRequest(withError: CocoaError(.userCancelled))
    }

    private static func data(_ provider: NSItemProvider, _ type: UTType) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in continuation.resume(returning: data) }
        }
    }

    private static func item(_ provider: NSItemProvider, _ type: UTType) async -> NSSecureCoding? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type.identifier) { item, _ in continuation.resume(returning: item) }
        }
    }
}

struct ShareView: View {
    @ObservedObject var model: ShareModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if model.loading {
                        ProgressView()
                    }
                    if !model.images.isEmpty {
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(model.images.indices, id: \.self) { index in
                                    if let image = UIImage(data: model.images[index]) {
                                        Image(uiImage: image).resizable().scaledToFill().frame(width: 96, height: 96)
                                            .clipShape(RoundedRectangle(cornerRadius: 12))
                                    }
                                }
                            }
                        }
                    }
                    if !model.text.isEmpty {
                        Text(model.text).lineLimit(6)
                    }
                    if let link = model.link {
                        Label(link.absoluteString, systemImage: "link").lineLimit(2).foregroundStyle(.secondary)
                    }
                }
                Section {
                    TextField("Add a note for Friday", text: $model.note, axis: .vertical).lineLimit(1...5)
                } footer: {
                    Text(model.failure ?? "Friday opens this as a new chat the next time you open her.")
                        .foregroundStyle(model.failure == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                }
            }
            .navigationTitle("Friday")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: model.cancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send", action: model.send).disabled(model.loading || model.empty)
                }
            }
        }
    }
}
