import FridayChat
import SwiftUI

@MainActor
final class AgentEventStore: ObservableObject {
    @Published var events: [AgentEventItem] = []
    @Published var activeEvent: AgentEventItem?
    @Published var busy = false
    @Published var failure: String?

    func refresh(account: ChatAccount) async {
        do {
            let fetched = try await ContextClient(account: account).events()
            events = fetched.sorted { $0.createdAt > $1.createdAt }
            failure = nil
        } catch {
            if events.isEmpty {
                seedIfRequested()
            }
        }
        if events.isEmpty {
            seedIfRequested()
        }
    }

    func open(eventID: String, account: ChatAccount) async {
        if let match = events.first(where: { $0.id == eventID }) {
            activeEvent = match
            return
        }
        await refresh(account: account)
        activeEvent = events.first(where: { $0.id == eventID }) ?? events.first
    }

    func reply(
        event: AgentEventItem,
        mode: String,
        answers: [String: ChatQuestionAnswer],
        text: String,
        account: ChatAccount
    ) async -> Bool {
        busy = true
        failure = nil
        defer { busy = false }
        do {
            try await ContextClient(account: account).replyToEvent(
                event.id,
                mode: mode,
                answers: answers,
                text: text
            )
            events.removeAll { $0.id == event.id }
            if activeEvent?.id == event.id { activeEvent = nil }
            return true
        } catch {
            failure = error.localizedDescription
            return false
        }
    }

    func dismiss(event: AgentEventItem, account: ChatAccount) async {
        busy = true
        defer { busy = false }
        try? await ContextClient(account: account).deleteEvent(event.id)
        events.removeAll { $0.id == event.id }
        if activeEvent?.id == event.id { activeEvent = nil }
    }

    private func seedIfRequested() {
        #if DEBUG
        guard Settings.debug("seedAgentEvent") == "YES" else { return }
        events = [
            AgentEventItem(
                id: "seed-agent-q1",
                kind: "agent_question",
                agent: "omo",
                sessionId: "sess-friday-ios",
                sessionTitle: "FRIDAY",
                cwd: "/Users/kristianvastveit/projects/FRIDAY",
                surface: "ios",
                preview: "Which caching strategy should we use for offline chats?",
                summary: "The agent paused before editing ChatStore and wants your call on offline persistence.",
                questions: [
                    ChatQuestion(
                        id: "cache",
                        header: "Storage",
                        question: "Which caching strategy should we use for offline chats?",
                        options: [
                            ChatQuestionOption(label: "SQLite WAL", description: "Fast incremental queries and atomic writes"),
                            ChatQuestionOption(label: "JSON per chat", description: "Simple files, easy to inspect and sync"),
                        ],
                        multiSelect: false
                    ),
                ],
                createdAt: Date().timeIntervalSince1970
            ),
        ]
        #endif
    }
}

struct AgentEventBanner: View {
    @ObservedObject var store: AgentEventStore

    var body: some View {
        if let event = store.events.first {
            Button {
                ChatHaptics.tap()
                store.activeEvent = event
            } label: {
                HStack(spacing: 10) {
                    Circle()
                        .fill(event.kind == "agent_question" ? ChatTheme.mint : Color.orange)
                        .frame(width: 8, height: 8)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(sourceLabel(event))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(ChatTheme.inkPrimary)
                                .lineLimit(1)
                            Text(event.kind == "agent_question" ? "Needs input" : "Finished")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(ChatTheme.mint)
                        }
                        Text(event.preview.isEmpty ? event.summary : event.preview)
                            .font(.caption)
                            .foregroundStyle(ChatTheme.inkSecondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if store.events.count > 1 {
                        Text("\(store.events.count)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(ChatTheme.onMint)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(ChatTheme.mint, in: Capsule())
                    }

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(ChatTheme.inkMuted)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .fridayGlass(
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous),
                    interactive: true,
                    prominent: true,
                    borderColor: ChatTheme.hairlineStrong
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .accessibilityIdentifier("agent-event-banner")
        }
    }

    private func sourceLabel(_ event: AgentEventItem) -> String {
        let agent = event.agent.isEmpty ? "agent" : event.agent
        let title = event.sessionTitle.isEmpty ? URL(fileURLWithPath: event.cwd).lastPathComponent : event.sessionTitle
        return title.isEmpty ? agent : "\(agent) · \(title)"
    }
}

struct AgentEventSheet: View {
    let event: AgentEventItem
    @ObservedObject var store: AgentEventStore
    let account: ChatAccount
    let onAskFriday: (AgentEventItem, [String: ChatQuestionAnswer], String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var replyMode = "direct"
    @State private var replyText = ""

    private var hasStructuredQuestions: Bool {
        event.kind == "agent_question" && !event.questions.isEmpty
    }

    private var sourceTitle: String {
        let agent = event.agent.isEmpty ? "Agent" : event.agent
        let title = event.sessionTitle.isEmpty ? URL(fileURLWithPath: event.cwd).lastPathComponent : event.sessionTitle
        return title.isEmpty ? agent : "\(agent) · \(title)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(event.kind == "agent_question" ? ChatTheme.mint : Color.orange)
                            .frame(width: 8, height: 8)
                        Text(sourceTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ChatTheme.inkPrimary)
                        Spacer()
                        Text(event.kind == "agent_question" ? "Question" : "Finished")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ChatTheme.mint)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(ChatTheme.mintSoft, in: Capsule())
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .fridayGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    if let failure = store.failure {
                        Text(failure)
                            .font(.footnote)
                            .foregroundStyle(ChatTheme.danger)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(ChatTheme.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    if hasStructuredQuestions {
                        QuestionCardView(
                            questions: event.questions,
                            summary: event.summary.isEmpty ? nil : event.summary,
                            allowsAskFridayToggle: true,
                            submitLabel: "Send",
                            onSubmit: { mode, answers, text in
                                handleSubmit(mode: mode, answers: answers, text: text)
                            },
                            onCancel: {
                                dismiss()
                            }
                        )
                        .disabled(store.busy)
                    } else {
                        finishedCard
                    }
                }
                .padding(16)
            }
            .background(ChatTheme.background.ignoresSafeArea())
            .navigationTitle(event.kind == "agent_question" ? "Agent Question" : "Agent Update")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Dismiss", role: .destructive) {
                        Task {
                            await store.dismiss(event: event, account: account)
                            dismiss()
                        }
                    }
                    .disabled(store.busy)
                }
            }
        }
        .tint(ChatTheme.mint)
        .presentationDetents([.medium, .large])
    }

    private var finishedCard: some View {
        let trimmed = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        let canSend = !trimmed.isEmpty || replyMode == "ask_friday"
        return VStack(alignment: .leading, spacing: 12) {
            Text(event.summary.isEmpty ? event.preview : event.summary)
                .font(.body)
                .foregroundStyle(ChatTheme.inkPrimary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("Send a follow-up…", text: $replyText, axis: .vertical)
                .lineLimit(2...5)
                .font(.subheadline)
                .foregroundStyle(ChatTheme.inkPrimary)
                .tint(ChatTheme.mint)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    ChatTheme.surfaceSubtle,
                    in: RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                        .strokeBorder(ChatTheme.hairline, lineWidth: 0.85)
                )

            Picker("Reply mode", selection: $replyMode) {
                Text("Direct").tag("direct")
                Text("Ask Friday").tag("ask_friday")
            }
            .pickerStyle(.segmented)

            HStack {
                Spacer()
                Button {
                    handleSubmit(mode: replyMode, answers: [:], text: trimmed)
                } label: {
                    Text(replyMode == "ask_friday" ? "Ask Friday" : "Send")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(canSend ? ChatTheme.onMint : ChatTheme.inkMuted)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(
                            canSend ? ChatTheme.mint : ChatTheme.surfaceSubtle,
                            in: RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canSend || store.busy)
            }
        }
        .padding(14)
        .fridayGlass(
            in: RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous),
            prominent: true,
            borderColor: ChatTheme.hairlineStrong
        )
    }

    private func handleSubmit(mode: String, answers: [String: ChatQuestionAnswer], text: String) {
        if mode == "ask_friday" {
            dismiss()
            onAskFriday(event, answers, text)
            return
        }
        Task {
            let ok = await store.reply(
                event: event,
                mode: "direct",
                answers: answers,
                text: text,
                account: account
            )
            if ok { dismiss() }
        }
    }
}
