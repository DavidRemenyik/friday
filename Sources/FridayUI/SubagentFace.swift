import AppKit
import Combine
import FridayChat
import SwiftUI

@MainActor
final class SubagentDeckModel: ObservableObject {
    @Published var openID: String?
    @Published var edge: DropEdge = .right
    @Published var selected: [String: [String]] = [:]
    @Published var draft = ""

    func open(_ id: String?) {
        guard openID != id else { return }
        openID = id
        selected = [:]
        draft = ""
    }

    func toggle(_ label: String, in question: PromptQuestion) {
        var labels = selected[question.id] ?? []
        if let index = labels.firstIndex(of: label) {
            labels.remove(at: index)
        } else if question.multiSelect {
            labels.append(label)
        } else {
            labels = [label]
        }
        selected[question.id] = labels
    }

    func canSend(_ card: SubagentCard) -> Bool {
        if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        return card.state == .question && !card.questions.isEmpty && card.questions.allSatisfy { !(selected[$0.id] ?? []).isEmpty }
    }
}

private final class DeckPanel: NSPanel {
    var onEscape: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape() }
}

@MainActor
public final class SubagentDeck {
    public static let shared = SubagentDeck()

    private var panel: DeckPanel?
    private var watch: Set<AnyCancellable> = []
    private var clickMonitor: Any?
    private let model = SubagentDeckModel()
    private weak var state: AppState?

    public var window: NSWindow? { panel }

    public func install(state: AppState) {
        guard panel == nil else { return }
        self.state = state
        let made = DeckPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        made.isOpaque = false
        made.backgroundColor = .clear
        made.hasShadow = false
        made.hidesOnDeactivate = false
        made.level = .statusBar
        made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        made.onEscape = { [weak self] in self?.model.open(nil) }
        made.contentView = NSHostingView(rootView: SubagentDeckView(state: state, model: model) { [weak self] size in self?.place(size) })
        panel = made

        state.$subagents.receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self, let cards = self.state?.subagents else { return }
            if let open = self.model.openID, !cards.contains(where: { $0.id == open }) { self.model.open(nil) }
            if cards.isEmpty { self.panel?.orderOut(nil) }
        }.store(in: &watch)
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.model.open(nil) }
        }
    }

    public func open(_ id: String?) {
        model.open(id)
    }

    private func place(_ size: CGSize) {
        guard let panel, let state, !state.subagents.isEmpty, size.width > 0 else { return }
        let island = IslandController.shared.placement
        let edge: DropEdge = island.edge == .right ? .left : .right
        if model.edge != edge { model.edge = edge }
        let screen = ScreenMetrics.resolve(screenID: island.screenID).visibleFrame
        let top = screen.midY + min(170, screen.height * 0.22)
        let x = edge == .right ? screen.maxX - size.width : screen.minX
        panel.setFrame(CGRect(x: x, y: max(screen.minY, top - size.height), width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }
}

struct SubagentDeckView: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: SubagentDeckModel
    let onSize: (CGSize) -> Void

    private var colors: [EyeColor] { EyeColor.allCases.filter { $0 != EyeColor.current } }

    private func color(at index: Int) -> EyeColor {
        colors[index % colors.count]
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if model.edge == .right { card }
            VStack(alignment: model.edge == .right ? .trailing : .leading, spacing: 6) {
                ForEach(Array(state.subagents.enumerated()), id: \.element.id) { index, item in
                    SubagentFacePill(card: item, color: color(at: index), open: model.openID == item.id, edge: model.edge)
                        .onHover { inside in if inside { model.open(item.id) } }
                        .onTapGesture { model.open(model.openID == item.id ? nil : item.id) }
                }
            }
            if model.edge != .right { card }
        }
        .padding(.vertical, 6)
        .fixedSize()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { onSize($0) }
    }

    @ViewBuilder private var card: some View {
        if let index = state.subagents.firstIndex(where: { $0.id == model.openID }) {
            SubagentCardView(card: state.subagents[index], color: color(at: index), state: state, model: model)
        }
    }
}

private struct SubagentFacePill: View {
    let card: SubagentCard
    let color: EyeColor
    let open: Bool
    let edge: DropEdge

    private var dot: Color? {
        switch card.state {
        case .working: return nil
        case .question: return Color(red: 1.0, green: 0.76, blue: 0.32)
        case .result: return Color(red: 0.45, green: 0.95, blue: 0.78)
        case .problem: return Color(red: 1.0, green: 0.42, blue: 0.42)
        }
    }

    var body: some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: edge == .right ? 15 : 0, bottomLeadingRadius: edge == .right ? 15 : 0,
            bottomTrailingRadius: edge == .right ? 0 : 15, topTrailingRadius: edge == .right ? 0 : 15, style: .continuous
        )
        FridayFacePreview(avatar: EyeAvatar(rawValue: UserDefaults.standard.string(forKey: FaceSettings.avatarKey) ?? "") ?? .classic, color: color)
            .frame(width: 34, height: 22)
            .opacity(card.state == .working ? 0.7 : 1)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(shape.fill(Color(red: 0.03, green: 0.04, blue: 0.07).opacity(0.94)))
            .overlay(shape.strokeBorder(color.color.opacity(open ? 0.6 : 0.25), lineWidth: 1))
            .overlay(alignment: edge == .right ? .topLeading : .topTrailing) {
                if let dot {
                    Circle().fill(dot).frame(width: 8, height: 8).padding(4)
                }
            }
            .contentShape(Rectangle())
            .help(card.title)
    }
}

private struct SubagentCardView: View {
    let card: SubagentCard
    let color: EyeColor
    let state: AppState
    @ObservedObject var model: SubagentDeckModel

    private var heading: String {
        switch card.state {
        case .working: return "Working"
        case .question: return "Needs your answer"
        case .result: return "Done, have a look"
        case .problem: return "Ran into a problem"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(heading).font(.system(size: 11, weight: .semibold)).foregroundStyle(color.color)
                Text(card.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                Text(card.agent).font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
            }
            if !card.summary.isEmpty {
                ScrollView {
                    Text(card.summary).font(.system(size: 13)).foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(card.questions) { question in
                VStack(alignment: .leading, spacing: 6) {
                    Text(question.question).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(question.options) { option in
                        optionRow(option, in: question)
                    }
                }
            }
            if card.state != .working {
                TextField(card.state == .question ? "Or type your answer" : "Tell it what to do next", text: $model.draft, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(.white).lineLimit(1...4)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08)))
                    .onSubmit(send)
            }
            HStack(spacing: 8) {
                if card.state != .working {
                    pill("Send", filled: true, action: send).disabled(!model.canSend(card)).opacity(model.canSend(card) ? 1 : 0.4)
                }
                pill("Open thread", filled: false) { state.openSubagent(card.id) }
                Spacer(minLength: 0)
                if card.state == .result || card.state == .problem {
                    pill("Close task", filled: false) { state.dismissSubagent(card.id) }
                }
            }
        }
        .padding(14)
        .frame(width: 320, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(red: 0.03, green: 0.04, blue: 0.07).opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(color.color.opacity(0.35), lineWidth: 1))
    }

    private func optionRow(_ option: PromptOption, in question: PromptQuestion) -> some View {
        let on = (model.selected[question.id] ?? []).contains(option.label)
        return Button { model.toggle(option.label, in: question) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(option.label).font(.system(size: 13, weight: .medium)).foregroundStyle(on ? .black : .white)
                if !option.description.isEmpty {
                    Text(option.description).font(.system(size: 11)).foregroundStyle(on ? .black.opacity(0.7) : .white.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(on ? color.color : Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }

    private func pill(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(filled ? color.color : Color.white.opacity(0.14)))
            .foregroundStyle(filled ? .black : .white)
    }

    private func send() {
        guard model.canSend(card) else { return }
        let answers = model.selected.mapValues { PromptAnswer(selected: $0) }
        state.replySubagent(card.id, answers, model.draft.trimmingCharacters(in: .whitespacesAndNewlines))
        model.open(nil)
    }
}
