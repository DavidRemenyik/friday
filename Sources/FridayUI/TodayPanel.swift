import AppKit
import SwiftUI

private final class TodayFloatingPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

public typealias TodayPanel = TodayPanelController

@MainActor
public final class TodayPanelController {
    public static let shared = TodayPanelController()

    private var panel: TodayFloatingPanel?
    private weak var boundState: AppState?
    private var defaultsObserver: NSObjectProtocol?

    public init() {}

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public func toggle(state: AppState) {
        if isVisible {
            hide()
        } else {
            show(state: state)
        }
    }

    public func show(state: AppState) {
        let needsCreate = panel == nil || boundState !== state
        if needsCreate {
            panel?.close()
            boundState = state

            let rect = computeAnchorFrame(height: estimatedHeight(for: state.today.count))
            let panel = TodayFloatingPanel(
                contentRect: rect,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
            panel.hidesOnDeactivate = false
            panel.isMovableByWindowBackground = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.onEscape = { [weak self] in
                self?.hide()
            }

            let root = TodayPanelView(
                state: state,
                onClose: { [weak self] in self?.hide() },
                onRequestFocus: { [weak panel] in
                    NSApp.activate(ignoringOtherApps: true)
                    panel?.makeKeyAndOrderFront(nil)
                }
            )
            let hosting = NSHostingView(rootView: root)
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            panel.contentView = hosting
            self.panel = panel

            if defaultsObserver == nil {
                defaultsObserver = NotificationCenter.default.addObserver(
                    forName: UserDefaults.didChangeNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.panel?.invalidateShadow()
                    }
                }
            }
        } else if let panel {
            let rect = computeAnchorFrame(height: estimatedHeight(for: state.today.count))
            panel.setFrame(rect, display: true)
        }

        panel?.orderFrontRegardless()
        panel?.invalidateShadow()
    }

    public func hide() {
        panel?.orderOut(nil)
    }

    private func estimatedHeight(for count: Int) -> CGFloat {
        let listH = count == 0 ? 74 : min(240, CGFloat(count) * 48 + 8)
        return 48 + listH + 54
    }

    private func computeAnchorFrame(height: CGFloat) -> CGRect {
        let w = IslandTheme.Size.todayWidth
        let h = height
        let controller = IslandController.shared
        let placement = controller.placement
        let screen = ScreenMetrics.resolve(screenID: placement.screenID)
        let usable = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        let anchor = controller.currentFrame
        let gap: CGFloat = 10

        var x: CGFloat
        var y: CGFloat

        if anchor == .zero {
            x = usable.midX - w * 0.5
            y = usable.maxY - h - 12
        } else {
            switch placement.edge {
            case .notch, .top:
                x = anchor.midX - w * 0.5
                y = anchor.minY - gap - h
            case .bottom:
                x = anchor.midX - w * 0.5
                y = anchor.maxY + gap
            case .left:
                x = anchor.maxX + gap
                y = anchor.midY - h * 0.5
            case .right:
                x = anchor.minX - gap - w
                y = anchor.midY - h * 0.5
            }
        }

        x = min(max(x, usable.minX), max(usable.minX, usable.maxX - w))
        y = min(max(y, usable.minY), max(usable.minY, usable.maxY - h))
        return CGRect(x: round(x), y: round(y), width: w, height: h)
    }
}

private struct TodayPanelView: View {
    @ObservedObject var state: AppState
    let onClose: () -> Void
    let onRequestFocus: () -> Void

    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var glassClarity = GlassSettings.defaultClarity
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var draft: String = ""
    @State private var editingID: String? = nil
    @State private var editDraft: String = ""
    @State private var hoveredID: String? = nil
    @FocusState private var addFocused: Bool
    @FocusState private var editFocused: Bool

    private var effectiveGlassStyle: GlassStyle {
        GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency)
    }

    private var isGlassActive: Bool {
        GlassSettings.isGlassActive(effectiveGlassStyle, reduceTransparency: reduceTransparency)
    }

    private var palette: IslandPalette {
        IslandPalette.resolve(colorScheme: colorScheme, glassActive: isGlassActive)
    }

    private var remainingCount: Int {
        state.today.filter { !$0.done }.count
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: IslandTheme.Radius.card, style: .continuous)
        VStack(spacing: 0) {
            header
            Rectangle().fill(palette.divider).frame(height: 1)
            listBody
            Rectangle().fill(palette.divider).frame(height: 1)
            addBar
        }
        .clipShape(shape)
        .frame(width: IslandTheme.Size.todayWidth)
        .background(
            FridayGlassSurface(
                shape: shape,
                style: effectiveGlassStyle,
                clarity: glassClarity,
                fallbackFill: IslandTheme.Colors.surfacePanel,
                fallbackBorder: IslandTheme.Colors.rimNeutral,
                fallbackBorderWidth: 0.85,
                interactive: true
            )
        )
    }

    private var header: some View {
        HStack(spacing: IslandTheme.Spacing.sm) {
            Image(systemName: "checklist")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.accentSuccess)

            Text("Today")
                .font(IslandTheme.Typography.panelTitle)
                .foregroundStyle(palette.textPrimary)

            Text(remainingCount == 0 ? "All done" : "\(remainingCount) left")
                .font(IslandTheme.Typography.badge)
                .foregroundStyle(remainingCount == 0 ? palette.accentSuccess : palette.textSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(remainingCount == 0 ? palette.accentSuccess.opacity(0.18) : palette.surfaceBadge)
                )

            Spacer()

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(palette.surfaceRow))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, IslandTheme.Spacing.md)
        .padding(.vertical, 11)
    }

    @ViewBuilder
    private var listBody: some View {
        if state.today.isEmpty {
            VStack(spacing: 4) {
                Text("Nothing on Today yet")
                    .font(IslandTheme.Typography.rowTitle)
                    .foregroundStyle(palette.textSecondary)
                Text("Add a task below or let Friday capture one.")
                    .font(IslandTheme.Typography.rowDetail)
                    .foregroundStyle(palette.textMuted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
        } else {
            ScrollView {
                LazyVStack(spacing: 5) {
                    ForEach(state.today) { item in
                        todoRow(item)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .frame(maxHeight: 240)
        }
    }

    private func todoRow(_ item: TodoItem) -> some View {
        let isEditing = editingID == item.id
        let isHovered = hoveredID == item.id

        return HStack(alignment: .top, spacing: IslandTheme.Spacing.sm) {
            Button {
                state.toggleTodo(item.id)
            } label: {
                ZStack {
                    if item.done {
                        Circle()
                            .fill(palette.accentSuccess)
                            .frame(width: 17, height: 17)
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(palette.isLight ? Color.white : Color.black)
                    } else {
                        Circle()
                            .strokeBorder(palette.rimNeutral, lineWidth: 1.5)
                            .frame(width: 17, height: 17)
                    }
                }
                .padding(.top, 1.5)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                if isEditing {
                    TextField("", text: $editDraft)
                        .textFieldStyle(.plain)
                        .font(IslandTheme.Typography.todoText)
                        .foregroundStyle(palette.textPrimary)
                        .focused($editFocused)
                        .onSubmit { commitEdit(item) }
                        .onExitCommand { cancelEdit() }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(palette.surfaceInput)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(palette.accentSystem.opacity(0.55), lineWidth: 0.75)
                                )
                        )
                } else {
                    Text(item.text)
                        .font(IslandTheme.Typography.todoText)
                        .foregroundStyle(item.done ? palette.textMuted : palette.textPrimary)
                        .strikethrough(item.done, color: palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            startEdit(item)
                        }
                }

                if !item.source.isEmpty {
                    Text(item.source)
                        .font(IslandTheme.Typography.todoSource)
                        .foregroundStyle(palette.textMuted)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isEditing {
                Button {
                    commitEdit(item)
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.accentSuccess)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(palette.accentSuccess.opacity(0.18)))
                }
                .buttonStyle(.plain)
            } else if isHovered {
                Button {
                    startEdit(item)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(palette.surfaceButton))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                .fill(isHovered ? palette.surfaceRowHover : (item.done ? palette.surfaceRowDone : palette.surfaceRow))
        )
        .onHover { inside in
            if inside {
                hoveredID = item.id
            } else if hoveredID == item.id {
                hoveredID = nil
            }
        }
    }

    private var addBar: some View {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(spacing: IslandTheme.Spacing.sm) {
            Image(systemName: "plus")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(palette.textMuted)

            TextField("Add a task…", text: $draft)
                .textFieldStyle(.plain)
                .font(IslandTheme.Typography.todoText)
                .foregroundStyle(palette.textPrimary)
                .focused($addFocused)
                .onTapGesture {
                    onRequestFocus()
                    addFocused = true
                }
                .onSubmit { submitDraft() }

            if !trimmed.isEmpty {
                Button(action: submitDraft) {
                    Text("Add")
                        .font(IslandTheme.Typography.actionButton)
                        .foregroundStyle(palette.primaryButtonText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule(style: .continuous).fill(palette.textPrimary))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, IslandTheme.Spacing.md)
        .padding(.vertical, 10)
        .background(palette.surfaceInput.opacity(0.6))
    }

    private func startEdit(_ item: TodoItem) {
        onRequestFocus()
        editingID = item.id
        editDraft = item.text
        DispatchQueue.main.async {
            editFocused = true
        }
    }

    private func commitEdit(_ item: TodoItem) {
        let trimmed = editDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        editingID = nil
        editFocused = false
        if !trimmed.isEmpty && trimmed != item.text {
            state.editTodo(item.id, trimmed)
        }
    }

    private func cancelEdit() {
        editingID = nil
        editFocused = false
    }

    private func submitDraft() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        draft = ""
        state.addTodo(trimmed)
    }
}
