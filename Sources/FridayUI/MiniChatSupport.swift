import AppKit
import SwiftUI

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
        switch item.kind {
        case .agentQuestion:
            return isDark ? IslandTheme.Colors.accentNudge : IslandPalette.light.accentNudge
        case .agentFinished, .fridayQuestion:
            return isDark ? IslandTheme.Colors.accentSuccess : IslandPalette.light.accentSuccess
        }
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
            let maxQuestionLen = prompt.questions.map { $0.question.count }.max() ?? 0
            let maxDescLen = prompt.questions.flatMap(\.options).map { $0.description.count }.max() ?? 0
            let maxLabelLen = prompt.questions.flatMap(\.options).map { $0.label.count }.max() ?? 0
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
