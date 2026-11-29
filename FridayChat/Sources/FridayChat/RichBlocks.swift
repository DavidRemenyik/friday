import Charts
import SwiftUI
import WebKit

public struct ChartSpec: Codable, Equatable, Sendable {
    public struct Series: Codable, Equatable, Sendable {
        public var name: String
        public var values: [Double]

        public init(name: String, values: [Double]) {
            self.name = name
            self.values = values
        }
    }

    public var type: String
    public var title: String?
    public var x: [String]
    public var series: [Series]

    public init(type: String, title: String? = nil, x: [String], series: [Series]) {
        self.type = type
        self.title = title
        self.x = x
        self.series = series
    }

    static func decode(_ text: String) -> ChartSpec? {
        guard let data = text.data(using: .utf8),
              let spec = try? JSONDecoder().decode(ChartSpec.self, from: data),
              ["bar", "line", "pie"].contains(spec.type.lowercased()),
              !spec.x.isEmpty,
              !spec.series.isEmpty else { return nil }
        return spec
    }
}

struct ChartBlockView: View, Equatable {
    let spec: ChartSpec

    private struct Point: Identifiable {
        let id: String
        let label: String
        let series: String
        let value: Double
    }

    private var points: [Point] {
        var result: [Point] = []
        for s in spec.series {
            for (index, label) in spec.x.enumerated() where index < s.values.count {
                result.append(Point(id: "\(s.name)-\(index)-\(label)", label: label, series: s.name, value: s.values[index]))
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatTheme.Space.md) {
            if let title = spec.title, !title.isEmpty {
                Text(title)
                    .font(ChatTheme.doto(size: 13.5, weight: 700))
                    .foregroundStyle(ChatTheme.inkPrimary)
            }
            switch spec.type.lowercased() {
            case "line":
                Chart(points) { point in
                    LineMark(x: .value("Category", point.label), y: .value("Value", point.value))
                        .foregroundStyle(by: .value("Series", point.series))
                        .interpolationMethod(.catmullRom)
                    PointMark(x: .value("Category", point.label), y: .value("Value", point.value))
                        .foregroundStyle(by: .value("Series", point.series))
                }
                .chartLegend(spec.series.count > 1 ? .visible : .hidden)
                .frame(height: 210)
            case "pie":
                let piePoints = points.filter { $0.series == spec.series.first?.name && $0.value > 0 }
                Chart(piePoints) { point in
                    SectorMark(angle: .value("Value", point.value), innerRadius: .ratio(0.45), angularInset: 1.5)
                        .cornerRadius(4)
                        .foregroundStyle(by: .value("Category", point.label))
                }
                .chartLegend(position: .bottom, alignment: .leading, spacing: 10)
                .frame(height: 220)
            default:
                Chart(points) { point in
                    if spec.series.count > 1 {
                        BarMark(x: .value("Category", point.label), y: .value("Value", point.value))
                            .foregroundStyle(by: .value("Series", point.series))
                            .position(by: .value("Series", point.series))
                            .cornerRadius(4)
                    } else {
                        BarMark(x: .value("Category", point.label), y: .value("Value", point.value))
                            .foregroundStyle(ChatTheme.mint.gradient)
                            .cornerRadius(5)
                    }
                }
                .chartLegend(spec.series.count > 1 ? .visible : .hidden)
                .frame(height: 210)
            }
        }
        .padding(ChatTheme.Space.lg)
        .background(ChatTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous).strokeBorder(ChatTheme.hairline, lineWidth: 0.9))
    }
}

struct MermaidBlockView: View {
    let source: String
    @State private var height: CGFloat = 180
    @State private var copied = false
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: ChatTheme.Space.sm) {
                HStack(spacing: 6) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ChatTheme.mint)
                    Text("Diagram")
                        .font(ChatTheme.doto(size: 11.5, weight: 700))
                        .foregroundStyle(ChatTheme.inkSecondary)
                }
                Spacer()
                #if os(iOS)
                Button {
                    expanded = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(ChatTheme.inkSecondary)
                .accessibilityLabel("Expand diagram")
                #endif
                Button {
                    copyToClipboard(source)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? ChatTheme.mint : ChatTheme.inkSecondary)
            }
            .padding(.horizontal, ChatTheme.Space.md)
            .padding(.vertical, ChatTheme.Space.sm)
            Rectangle().fill(ChatTheme.hairline).frame(height: 0.75)
            WebRenderBlock(kind: "mermaid", source: source, height: $height)
                .frame(height: max(height, 80))
                .padding(.vertical, ChatTheme.Space.xs)
        }
        .background(ChatTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous).strokeBorder(ChatTheme.hairline, lineWidth: 0.9))
        #if os(iOS)
        .sheet(isPresented: $expanded) {
            MermaidExpandedSheet(source: source)
        }
        #endif
    }
}

#if os(iOS)
private struct MermaidExpandedSheet: View {
    let source: String
    @State private var height: CGFloat = 320
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                WebRenderBlock(kind: "mermaid", source: source, height: $height)
                    .frame(minWidth: 360, minHeight: max(height, 260))
                    .padding()
            }
            .navigationTitle("Diagram")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
#endif

struct MathBlockView: View {
    let kind: String
    let source: String
    @State private var height: CGFloat

    init(kind: String = "math", source: String) {
        self.kind = kind
        self.source = source
        _height = State(initialValue: kind == "math" ? 48 : 28)
    }

    var body: some View {
        WebRenderBlock(kind: kind, source: source, height: $height)
            .frame(height: max(height, kind == "math" ? 36 : 22))
    }
}

private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

final class WebRenderCoordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    var kind: String
    var source: String
    var dark: Bool
    var onHeight: (CGFloat) -> Void
    private var loaded = false
    private var lastRendered: (String, String, Bool)?
    weak var webView: WKWebView?

    init(kind: String, source: String, dark: Bool, onHeight: @escaping (CGFloat) -> Void) {
        self.kind = kind
        self.source = source
        self.dark = dark
        self.onHeight = onHeight
    }

    func renderIfReady() {
        guard loaded, let webView else { return }
        if let last = lastRendered, last.0 == kind, last.1 == source, last.2 == dark { return }
        lastRendered = (kind, source, dark)
        guard let kindJSON = encodeJSString(kind), let sourceJSON = encodeJSString(source) else { return }
        webView.evaluateJavaScript("window.renderContent(\(kindJSON), \(sourceJSON), \(dark ? "true" : "false"))")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        renderIfReady()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "resize" else { return }
        if let number = message.body as? NSNumber {
            let value = CGFloat(truncating: number)
            if value > 0 { DispatchQueue.main.async { self.onHeight(value) } }
        }
    }

    private func encodeJSString(_ value: String) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let array = String(data: data, encoding: .utf8),
              array.count >= 2 else { return nil }
        return String(array.dropFirst().dropLast())
    }
}

private func renderHTMLURL() -> (file: URL, folder: URL)? {
    if let file = Bundle.module.url(forResource: "render", withExtension: "html", subdirectory: "WebAssets") {
        return (file, file.deletingLastPathComponent())
    }
    if let file = Bundle.module.url(forResource: "render", withExtension: "html") {
        return (file, file.deletingLastPathComponent())
    }
    return nil
}

#if os(iOS)
struct WebRenderBlock: UIViewRepresentable {
    let kind: String
    let source: String
    @Binding var height: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> WebRenderCoordinator {
        WebRenderCoordinator(kind: kind, source: source, dark: colorScheme == .dark) { value in
            if abs(height - value) > 1 { height = value }
        }
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(WeakScriptHandler(context.coordinator), name: "resize")
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        context.coordinator.webView = webView
        if let urls = renderHTMLURL() {
            webView.loadFileURL(urls.file, allowingReadAccessTo: urls.folder)
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.kind = kind
        context.coordinator.source = source
        context.coordinator.dark = colorScheme == .dark
        context.coordinator.renderIfReady()
    }
}
#else
struct WebRenderBlock: NSViewRepresentable {
    let kind: String
    let source: String
    @Binding var height: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> WebRenderCoordinator {
        WebRenderCoordinator(kind: kind, source: source, dark: colorScheme == .dark) { value in
            if abs(height - value) > 1 { height = value }
        }
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(WeakScriptHandler(context.coordinator), name: "resize")
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        context.coordinator.webView = webView
        if let urls = renderHTMLURL() {
            webView.loadFileURL(urls.file, allowingReadAccessTo: urls.folder)
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.kind = kind
        context.coordinator.source = source
        context.coordinator.dark = colorScheme == .dark
        context.coordinator.renderIfReady()
    }
}
#endif
