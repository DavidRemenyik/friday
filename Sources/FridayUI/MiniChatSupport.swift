import AppKit
import FridayChat
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum IslandHaptics {
    enum Kind: Equatable, Sendable {
        case notificationArrived
        case optionStepped
        case optionSelected

        var pattern: NSHapticFeedbackManager.FeedbackPattern {
            switch self {
            case .notificationArrived: return .generic
            case .optionStepped: return .alignment
            case .optionSelected: return .levelChange
            }
        }
    }

    @MainActor
    static var performer: (Kind) -> Void = { kind in
        NSHapticFeedbackManager.defaultPerformer.perform(kind.pattern, performanceTime: .now)
    }

    @MainActor
    static func play(_ kind: Kind) {
        performer(kind)
    }

    @MainActor
    static func stepOption(currentKey: inout String?, nextKey: String) {
        guard currentKey != nextKey else { return }
        let hadPrevious = currentKey != nil
        currentKey = nextKey
        if hadPrevious {
            play(.optionStepped)
        }
    }
}

enum PromptVisualTokens {
    static func accent(for item: IslandPromptItem, isDark: Bool) -> Color {
        dotColor(for: item, palette: isDark ? .dark : .light)
    }

    static func dotColor(for item: IslandPromptItem, palette: IslandPalette = .dark) -> Color {
        switch item.kind {
        case .agentQuestion:
            return palette.accentNudge
        case .agentFinished, .fridayQuestion:
            return palette.accentSuccess
        }
    }
}

enum MiniChatSizing {
    static func columnWidth(
        chat: [ChatLine],
        nudge: String,
        prompt: IslandPromptItem?,
        isHardwareNotch: Bool,
        notchWidth: CGFloat,
        screenVisibleWidth: CGFloat
    ) -> CGFloat {
        let ideal: CGFloat
        if let prompt {
            ideal = promptIdealWidth(prompt)
        } else {
            ideal = chatIdealWidth(chat: chat, nudge: nudge)
        }
        let notchFloor: CGFloat = isHardwareNotch ? max(316, notchWidth + 84) : 296
        let screenCap: CGFloat = max(296, screenVisibleWidth - 48)
        return min(screenCap, max(notchFloor, ideal))
    }

    static func maxStackHeight(
        isVerticalEdge: Bool,
        dropHeight: CGFloat,
        screenVisibleHeight: CGFloat
    ) -> CGFloat {
        let available = isVerticalEdge
            ? screenVisibleHeight * 0.68
            : min(screenVisibleHeight * 0.68, screenVisibleHeight - dropHeight - 64)
        return min(580, max(220, floor(available)))
    }

    static func reservedStackHeight(
        measuredHeight: CGFloat,
        maxStackHeight: CGFloat,
        hasContent: Bool
    ) -> CGFloat {
        guard hasContent else { return 0 }
        guard measuredHeight > 1 else { return min(maxStackHeight, 164) }
        return min(maxStackHeight, max(64, ceil(measuredHeight)))
    }

    private static func promptIdealWidth(_ prompt: IslandPromptItem) -> CGFloat {
        if prompt.isQuestion && !prompt.questions.isEmpty {
            let options = prompt.questions.flatMap(\.options)
            let maxQuestionLen = prompt.questions.map { $0.question.count }.max() ?? 0
            let maxDescLen = options.map { $0.description.count }.max() ?? 0
            let maxLabelLen = options.map { $0.label.count }.max() ?? 0
            let maxOptionCount = prompt.questions.map { $0.options.count }.max() ?? 0
            if maxQuestionLen > 110 || maxDescLen > 52 || maxOptionCount >= 4 || prompt.questions.count >= 3 {
                return 456
            }
            if maxQuestionLen > 55 || maxDescLen > 0 || maxLabelLen > 24 || prompt.questions.count > 1 {
                return 416
            }
            return 376
        }
        let body = prompt.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? prompt.preview
            : prompt.summary
        return textBucketWidth(body, compact: 316, medium: 376, wide: 436)
    }

    private static func chatIdealWidth(chat: [ChatLine], nudge: String) -> CGFloat {
        var samples = chat.map(\.text)
        let trimmedNudge = nudge.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNudge.isEmpty { samples.append(trimmedNudge) }
        guard !samples.isEmpty else { return 344 }
        let longest = samples.max(by: { score($0) < score($1) }) ?? ""
        return textBucketWidth(longest, compact: 344, medium: 372, wide: 432)
    }

    private static func score(_ text: String) -> Int {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
        return text.count + max(0, lines - 1) * 48
    }

    private static func textBucketWidth(_ text: String, compact: CGFloat, medium: CGFloat, wide: CGFloat) -> CGFloat {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = trimmed.split(separator: "\n", omittingEmptySubsequences: true).count
        let chars = trimmed.count
        if chars <= 72 && lines <= 1 {
            return compact
        }
        if chars <= 185 && lines <= 3 {
            return medium
        }
        return wide
    }
}

enum DropEditCommand: Equatable {
    case cut
    case copy
    case paste
    case selectAll
    case undo
    case redo

    var selector: Selector {
        switch self {
        case .cut: return #selector(NSText.cut(_:))
        case .copy: return #selector(NSText.copy(_:))
        case .paste: return #selector(NSText.paste(_:))
        case .selectAll: return #selector(NSText.selectAll(_:))
        case .undo: return Selector(("undo:"))
        case .redo: return Selector(("redo:"))
        }
    }

    static func match(key: String, modifiers: NSEvent.ModifierFlags) -> DropEditCommand? {
        let mods = modifiers.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        let lower = key.lowercased()
        if mods == .command {
            switch lower {
            case "x": return .cut
            case "c": return .copy
            case "v": return .paste
            case "a": return .selectAll
            case "z": return .undo
            default: return nil
            }
        }
        if mods == [.command, .shift], lower == "z" {
            return .redo
        }
        return nil
    }
}

enum DropClipboard {
    static let maxAttachments = 8
    static let maxFileBytes = 15_000_000
    static let maxImageDimension = 2048

    struct Payload: Equatable {
        var images: [Data]
        var files: [ChatFile]

        var isEmpty: Bool { images.isEmpty && files.isEmpty }
    }

    static func readAttachments(from pasteboard: NSPasteboard = .general, limit: Int = maxAttachments) -> Payload? {
        guard limit > 0 else { return nil }

        let urls = (pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []

        if !urls.isEmpty {
            var images: [Data] = []
            var files: [ChatFile] = []
            for url in urls where images.count + files.count < limit {
                guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey]),
                      values.isDirectory != true else { continue }
                let type = UTType(filenameExtension: url.pathExtension)
                if type?.conforms(to: .image) == true {
                    if let raw = try? Data(contentsOf: url), let jpeg = jpegData(fromImageData: raw) {
                        images.append(jpeg)
                    }
                    continue
                }
                if let size = values.fileSize, size > maxFileBytes { continue }
                guard let data = try? Data(contentsOf: url), data.count <= maxFileBytes else { continue }
                let mime = type?.preferredMIMEType ?? (String(data: data, encoding: .utf8) != nil ? "text/plain" : "application/octet-stream")
                files.append(ChatFile(name: url.lastPathComponent, mime: mime, data: data))
            }
            let payload = Payload(images: images, files: files)
            return payload.isEmpty ? nil : payload
        }

        let plainText = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard plainText.isEmpty else { return nil }

        let imageTypes: [NSPasteboard.PasteboardType] = [
            .png,
            .tiff,
            NSPasteboard.PasteboardType("public.jpeg"),
            NSPasteboard.PasteboardType("public.heic"),
        ]
        for type in imageTypes {
            if let raw = pasteboard.data(forType: type), let jpeg = jpegData(fromImageData: raw) {
                return Payload(images: [jpeg], files: [])
            }
        }
        return nil
    }

    static func jpegData(fromImageData data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxImageDimension,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }

    static func formattedFileSize(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
