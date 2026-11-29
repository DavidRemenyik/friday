import Foundation
import UIKit

enum Handoff {
    struct Item: Codable {
        var text: String
        var images: [String]
    }

    private static var folder: URL? { Settings.container?.appendingPathComponent("Pending", isDirectory: true) }

    static func save(text: String, images: [Data]) throws {
        guard let folder else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let id = UUID().uuidString
        var names: [String] = []
        for (index, image) in images.enumerated() {
            let name = "\(id)-\(index).jpg"
            try image.write(to: folder.appendingPathComponent(name), options: .atomic)
            names.append(name)
        }
        try JSONEncoder().encode(Item(text: text, images: names)).write(to: folder.appendingPathComponent("\(id).json"), options: .atomic)
    }

    static func take() -> (text: String, images: [Data])? {
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])
        else { return nil }
        let created = { (url: URL) in (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        guard let file = files.filter({ $0.pathExtension == "json" }).min(by: { created($0) < created($1) }) else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let item = try? JSONDecoder().decode(Item.self, from: Data(contentsOf: file)) else { return nil }
        let images = item.images.compactMap { name -> Data? in
            let url = folder.appendingPathComponent(name)
            defer { try? FileManager.default.removeItem(at: url) }
            return try? Data(contentsOf: url)
        }
        return (item.text, images)
    }

    static func shrink(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let scale = min(1, 1280 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.8)
    }
}
