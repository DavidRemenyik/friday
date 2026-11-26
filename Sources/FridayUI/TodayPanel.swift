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

private struct TodayDragHandle: NSViewRepresentable {
    let onMove: (NSPoint) -> Void

    final class Handle: NSView {
        var onMove: (NSPoint) -> Void = { _ in }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            window.performDrag(with: event)
            onMove(NSPoint(x: window.frame.minX, y: window.frame.maxY))
        }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.onMove = onMove }
}

public typealias TodayPanel = TodayPanelController

@MainActor
public final class TodayPanelController {
    public static let shared = TodayPanelController()

    private var panel: TodayFloatingPanel?
    private weak var boundState: AppState?
    private var defaultsObserver: NSObjectProtocol?
    private let positionKey = "todayPanelPosition"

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

            let height = TodayPanelView.height(for: min(3, state.today.filter { !$0.done }.count))
            let rect = initialFrame(height: height)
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
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.onEscape = { [weak self] in
                self?.hide()
            }

            let root = TodayPanelView(
                state: state,
                onClose: { [weak self] in self?.hide() },
                onRequestFocus: { [weak panel] in
                    panel?.makeKeyAndOrderFront(nil)
                },
                onMove: { [positionKey] in UserDefaults.standard.set(NSStringFromPoint($0), forKey: positionKey) },
                onHeight: { [weak panel] height in
                    guard let panel else { return }
                    let old = panel.frame
                    let frame = NSRect(x: old.minX, y: old.maxY - height, width: old.width, height: height)
                    panel.setFrame(frame, display: true)
                    panel.invalidateShadow()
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
        }

        panel?.orderFrontRegardless()
        panel?.invalidateShadow()
    }

    public func hide() {
        panel?.orderOut(nil)
    }

    private func initialFrame(height: CGFloat) -> CGRect {
        if let value = UserDefaults.standard.string(forKey: positionKey) {
            let point = NSPointFromString(value)
            let frame = CGRect(x: point.x, y: point.y - height, width: TodayPanelView.width, height: height)
            if NSScreen.screens.contains(where: { $0.visibleFrame.contains(NSPoint(x: frame.midX, y: frame.maxY - 14)) }) {
                return frame
            }
        }
        return computeAnchorFrame(height: height)
    }

    private func computeAnchorFrame(height: CGFloat) -> CGRect {
        let w = TodayPanelView.width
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
    let onMove: (NSPoint) -> Void
    let onHeight: (CGFloat) -> Void

    static let width: CGFloat = 300
    private static let rowHeight: CGFloat = 40

    static func height(for count: Int) -> CGFloat { 76 + listHeight(for: count) }

    private static func listHeight(for count: Int) -> CGFloat {
        CGFloat(max(1, min(8, count))) * rowHeight
    }

    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var glassClarity = GlassSettings.defaultClarity
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var draft: String = ""
    @State private var editingID: String? = nil
    @State private var editDraft: String = ""
    @State private var hoveredID: String? = nil
    @State private var expanded = false
    @State private var undo: [String: UUID] = [:]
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

    private var rows: [TodoItem] {
        let eligible = state.today.filter { !$0.done || undo[$0.id] != nil }
        return expanded ? eligible : Array(eligible.prefix(3))
    }

    private var motion: Animation? { reduceMotion ? nil : .easeOut(duration: 0.18) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(spacing: 0) {
            header
            listBody
            addBar
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .clipShape(shape)
        .frame(width: Self.width)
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
        .onChange(of: Self.height(for: rows.count), initial: true) { _, height in onHeight(height) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
            Image(systemName: "checklist")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.accentSuccess)

            Text("Today")
                .font(IslandTheme.Typography.panelTitle)
                .foregroundStyle(palette.textPrimary)
            Spacer()
            }
            .frame(height: 28)
            .overlay(TodayDragHandle(onMove: onMove))

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(palette.surfaceRow))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Today")
        }
        .frame(height: 28)
    }

    @ViewBuilder
    private var listBody: some View {
        if rows.isEmpty {
            Text("You're caught up")
                .font(.system(size: 12))
                .foregroundStyle(palette.textSecondary)
                .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { item in todoRow(item) }
                }
            }
            .scrollDisabled(rows.count <= 8)
            .frame(height: Self.listHeight(for: rows.count))
        }
    }

    private func todoRow(_ item: TodoItem) -> some View {
        let isEditing = editingID == item.id
        let isHovered = hoveredID == item.id

        return HStack(spacing: 6) {
            if isEditing {
                TextField("Task", text: $editDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textPrimary)
                    .focused($editFocused)
                    .onSubmit { commitEdit(item) }
                    .onExitCommand { cancelEdit() }
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(palette.surfaceInput))
            } else {
                Button { toggle(item) } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 16))
                            .foregroundStyle(item.done ? palette.accentSuccess : palette.textMuted)
                            .contentTransition(.symbolEffect(.replace))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.text)
                                .font(.system(size: 12))
                                .foregroundStyle(item.done ? palette.textSecondary : palette.textPrimary)
                                .strikethrough(item.done)
                                .lineLimit(2)
                            if !item.source.isEmpty {
                                Text(item.source)
                                    .font(.system(size: 10))
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if item.done {
                            Text("Undo").font(.system(size: 11, weight: .medium))
                                .foregroundStyle(palette.textPrimary)
                        }
                    }
                    .frame(height: Self.rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.text)
                .accessibilityLabel(item.done ? "Undo \(item.text)" : "Complete \(item.text)")
            }
            if !item.done {
                Button { isEditing ? commitEdit(item) : startEdit(item) } label: {
                    Image(systemName: isEditing ? "checkmark" : "pencil")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(isEditing ? palette.accentSuccess : palette.textSecondary)
                        .frame(width: 18, height: 24)
                }
                .buttonStyle(.plain)
                .opacity(isHovered || isEditing ? 1 : 0)
                .accessibilityLabel(isEditing ? "Save task name" : "Rename \(item.text)")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: Self.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHovered ? palette.surfaceRowHover : (item.done ? palette.surfaceRowDone : .clear))
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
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
            if expanded || remainingCount > 3 {
                Button {
                    withAnimation(motion) { expanded.toggle() }
                } label: {
                    Label(expanded ? "Less" : "\(remainingCount - 3) more",
                          systemImage: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
    }

    private func toggle(_ item: TodoItem) {
        let token = UUID()
        withAnimation(motion) {
            undo[item.id] = item.done ? nil : token
            state.toggleTodo(item.id)
        }
        guard !item.done else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard undo[item.id] == token else { return }
            withAnimation(motion) { undo[item.id] = nil }
        }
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
