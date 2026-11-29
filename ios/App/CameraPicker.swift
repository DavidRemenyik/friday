import FridayChat
import SwiftUI
import UniformTypeIdentifiers

struct CameraPicker: UIViewControllerRepresentable {
    let onPicked: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: CameraPicker
        init(parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage,
               let jpeg = image.jpegData(compressionQuality: 0.85),
               let shrunk = Handoff.shrink(jpeg) {
                parent.onPicked(shrunk)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

enum FileAttachmentLoader {
    static let allowedTypes: [UTType] = [.pdf, .plainText, .sourceCode, .json, .commaSeparatedText, .image, .data]

    static func load(urls: [URL]) -> (images: [Data], files: [ChatFile]) {
        var images: [Data] = []
        var files: [ChatFile] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), !data.isEmpty else { continue }
            let utType = UTType(filenameExtension: url.pathExtension)
            if utType?.conforms(to: .image) == true, let shrunk = Handoff.shrink(data) {
                images.append(shrunk)
            } else {
                let mime = utType?.preferredMIMEType ?? "application/octet-stream"
                files.append(ChatFile(name: url.lastPathComponent, mime: mime, data: data))
            }
        }
        return (images, files)
    }
}
