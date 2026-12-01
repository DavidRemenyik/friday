import AppKit
import SwiftUI

struct LocalPage: View {
    @ObservedObject private var server = LocalServer.shared
    @ObservedObject private var manim = Manim.shared
    @ObservedObject private var latency = LatencyTracker.shared
    @AppStorage("localMode") private var localMode = false
    @AppStorage("localModel") private var model = "mlx-community/Qwen3.5-9B-4bit"
    @AppStorage("localVisionModel") private var visionModel = "mlx-community/Qwen3.5-2B-4bit"
    @AppStorage("localVisionResolution") private var visionResolution = "auto"
    @AppStorage("localURL") private var textURL = "http://127.0.0.1:8080/v1"
    @AppStorage("localVisionURL") private var visionURL = "http://127.0.0.1:8081/v1"
    @AppStorage("localVoice") private var voice = "af_heart"
    @State private var download: [String] = []
    @State private var confirmingDownload = false
    @State private var confirmingManimInstall = false
    @State private var speechEngine = Config.speechEngine
    @State private var downloaded: [String] = []
    @State private var servedModel: String?
    @State private var servedVisionModel: String?

    private static let visionPresets = [
        "mlx-community/Qwen3.5-2B-4bit",
        "mlx-community/Qwen3.5-0.8B-4bit",
        "mlx-community/Qwen3.5-4B-4bit",
        "mlx-community/LFM2-VL-1.6B-4bit",
        "mlx-community/FastVLM-0.5B-bf16",
    ]

    private static let resolutions: [(id: String, label: String)] = [
        ("auto", "Auto (768px / 1024px)"),
        ("640", "640px (Fastest)"),
        ("768", "768px (Fast)"),
        ("1024", "1024px (Balanced)"),
        ("1440", "1440px (Full)"),
    ]

    private static let voices = [
        "af_heart", "af_bella", "af_nicole", "af_sarah", "af_sky", "af_nova", "af_river", "af_jessica", "af_kore", "af_aoede", "af_alloy",
        "am_adam", "am_michael", "am_eric", "am_liam", "am_onyx", "am_echo", "am_puck",
        "bf_emma", "bf_isabella", "bf_alice", "bf_lily", "bm_george", "bm_lewis", "bm_daniel", "bm_fable",
    ]

    private var models: [String] { downloaded.contains(model) ? downloaded : [model] + downloaded }
    private var visionModels: [String] {
        var list = Self.visionPresets
        for item in [visionModel] + downloaded where !list.contains(item) { list.append(item) }
        return list
    }
    private var needsRestart: Bool {
        server.owned && ((servedModel != nil && servedModel != model) || (servedVisionModel != nil && servedVisionModel != visionModel))
    }

    var body: some View {
        DashboardScroll {
            DashboardSection {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Use local models (Incognito)")
                            .font(.body.weight(.medium))
                        Text(localMode
                             ? "Friday thinks, sees, hears and speaks on this Mac once ready. Nothing goes to the cloud."
                             : "Friday uses Friday Cloud or your configured API provider. Turn this on to run everything on this Mac.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(get: { localMode }, set: setLocalMode))
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }

            DashboardSection("Model server") {
                statusRow("Text", up: server.textUp, address: textURL)
                statusRow("Vision", up: server.visionUp, address: visionURL)
                if server.starting {
                    Label("Starting. A first start downloads the runtime and the models, which can take several minutes.", systemImage: "hourglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let error = server.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(FridayStyle.statusError)
                }
                DashboardDivider()
                HStack(spacing: FridayStyle.Space.sm) {
                    if server.owned {
                        Button(needsRestart ? "Restart with new model" : "Restart") { requestStart() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        Button("Stop") { server.stop() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    } else {
                        Button("Start") { requestStart() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(server.textUp && server.visionUp)
                    }
                    Button("Show Log") { NSWorkspace.shared.open(LocalServer.log) }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                    Spacer()
                }
                if server.textUp && server.visionUp && !server.owned {
                    Text("Another process is serving the models, so Friday leaves it running.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            DashboardSection("Manim animations") {
                HStack(spacing: FridayStyle.Space.md) {
                    StatusDot(color: manim.isReady ? FridayStyle.statusOK : manim.installing ? FridayStyle.statusWarn : FridayStyle.statusMuted)
                    Text("Engine")
                        .font(.body.weight(.medium))
                        .frame(width: 60, alignment: .leading)
                    Text(manim.statusLabel)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Text("Renders GPU-accelerated transparent 2D and 3D math and visual explainers directly over your desktop using ManimGL + Typst (no LaTeX required).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let error = manim.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(FridayStyle.statusError)
                }
                DashboardDivider()
                HStack(spacing: FridayStyle.Space.sm) {
                    Button(manim.isReady ? "Reinstall" : "Install Manim") { confirmingManimInstall = true }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(manim.installing)
                    Button("Refresh") { Task { await manim.refreshStatus() } }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(manim.installing)
                    Button("Show Log") { NSWorkspace.shared.open(Manim.logFile) }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                    Spacer()
                }
            }

            DashboardSection("Each step") {
                stepRow("Thinking and actions", detail: "Replies, tool calls and memory. Smaller models answer faster.") {
                    Picker("Model", selection: $model) {
                        ForEach(models, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 280)
                }
                DashboardDivider()
                stepRow("Seeing the screen", detail: "Dedicated smaller vision sidecar. Keeps the chat prompt cached.") {
                    Picker("Vision model", selection: $visionModel) {
                        ForEach(visionModels, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 280)
                }
                DashboardDivider()
                stepRow("Screenshot size", detail: "Auto uses 768px for overviews and 1024px when reading small text or code.") {
                    Picker("Screenshot size", selection: $visionResolution) {
                        ForEach(Self.resolutions, id: \.id) { Text($0.label).tag($0.id) }
                    }
                    .labelsHidden()
                    .frame(width: 280)
                }
                DashboardDivider()
                stepRow("Vision address", detail: "Dedicated mlx_vlm server address.") {
                    TextField("Vision address", text: $visionURL)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 280)
                }
                DashboardDivider()
                stepRow("Text address", detail: "Any OpenAI-compatible server works.") {
                    TextField("Text address", text: $textURL)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 280)
                }
                DashboardDivider()
                stepRow("Hearing you", detail: "Speech to text for conversations, the wake word and dictation.") {
                    Picker("Engine", selection: Binding(get: { speechEngine }, set: { speechEngine = $0; Config.speechEngine = $0 })) {
                        ForEach(Config.SpeechEngine.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 280)
                }
                DashboardDivider()
                stepRow("Speaking", detail: "Kokoro voice. a = American, b = British, f = female, m = male.") {
                    Picker("Voice", selection: $voice) {
                        ForEach(Self.voices, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 280)
                }
                if needsRestart {
                    Label("Restart the server to load the updated models.", systemImage: "arrow.clockwise")
                        .font(.caption)
                        .foregroundStyle(FridayStyle.statusWarn)
                }
            }

            DashboardSection("Response timing") {
                latencySection
            }
        }
        .alert("Download local models?", isPresented: $confirmingDownload) {
            Button("Download") { launch(confirmed: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Friday downloads \(download.joined(separator: ", ")). This is several gigabytes from Hugging Face and PyPI, stored in ~/.friday-local and ~/.cache/huggingface.")
        }
        .alert("Install Manim animation engine?", isPresented: $confirmingManimInstall) {
            Button("Install") { Task { await manim.installRuntime() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Friday installs ManimGL (GPU) with Typst math into ~/.friday-manim/.venv via uv (~200 MB, no LaTeX needed).")
        }
        .onAppear {
            downloaded = LocalServer.downloadedModels()
            speechEngine = Config.speechEngine
            if servedModel == nil, server.owned { servedModel = model }
            if servedVisionModel == nil, server.owned { servedVisionModel = visionModel }
            Task {
                await server.refresh()
                await manim.refreshStatus()
            }
        }
    }

    @ViewBuilder
    private var latencySection: some View {
        let recent = Array(latency.turns.prefix(10))
        if recent.isEmpty {
            Text("Talk to Friday (local or cloud) to see a round-trip waterfall of STT, inference, tools, vision, and TTS latency.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            let avgMs = recent.map(\.totalMs).reduce(0, +) / max(1, recent.count)
            let maxScale = max(500, recent.map(\.totalMs).max() ?? 1000)

            HStack(spacing: FridayStyle.Space.md) {
                Text("Last: \(recent[0].totalMs) ms")
                    .font(.callout.monospacedDigit().weight(.semibold))
                Text("Avg (\(recent.count)): \(avgMs) ms")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear") { latency.clear() }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
            }

            HStack(spacing: FridayStyle.Space.md) {
                ForEach(LatencyTracker.PhaseKind.allCases, id: \.self) { kind in
                    HStack(spacing: 4) {
                        Circle()
                            .fill(kind.color)
                            .frame(width: 7, height: 7)
                        Text(kind.label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            DashboardDivider()

            VStack(alignment: .leading, spacing: FridayStyle.Space.md) {
                ForEach(recent) { turn in
                    latencyRow(turn, maxScale: maxScale)
                }
            }
        }
    }

    private func latencyRow(_ turn: LatencyTracker.Turn, maxScale: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(turn.mode == "local" ? "Local" : "Cloud")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background((turn.mode == "local" ? Color.orange : Color.teal).opacity(0.18), in: Capsule())
                    .foregroundStyle(turn.mode == "local" ? Color.orange : Color.teal)
                Text(turn.shortModel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(turn.totalMs) ms")
                    .font(.caption.monospacedDigit().weight(.semibold))
            }

            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let scale = CGFloat(maxScale)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                    ForEach(turn.phases) { phase in
                        let x = min(width, width * CGFloat(phase.startMs) / scale)
                        let w = max(3, min(width - x, width * CGFloat(phase.durationMs) / scale))
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(phase.kind.color)
                            .frame(width: w, height: 10)
                            .offset(x: x)
                    }
                }
            }
            .frame(height: 10)

            Text(turn.phases.map { "\($0.kind.label) \($0.durationMs)ms" }.joined(separator: " · "))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func setLocalMode(_ on: Bool) {
        localMode = on
        Log.write("local: mode \(on ? "on" : "off") from the dashboard")
        if on {
            Task {
                await server.activateForLocalMode()
                if !(server.textUp && server.visionUp) { requestStart() }
            }
        } else {
            server.stop()
        }
    }

    private func requestStart() {
        download = LocalServer.missingDownloads()
        if download.isEmpty { launch(confirmed: false) } else { confirmingDownload = true }
    }

    private func launch(confirmed: Bool) {
        servedModel = model
        servedVisionModel = visionModel
        server.owned ? server.restart(confirmed: confirmed) : server.start(confirmed: confirmed)
    }

    private func statusRow(_ title: String, up: Bool, address: String) -> some View {
        HStack(spacing: FridayStyle.Space.md) {
            StatusDot(color: up ? FridayStyle.statusOK : server.starting ? FridayStyle.statusWarn : FridayStyle.statusMuted)
            Text(title)
                .font(.body.weight(.medium))
                .frame(width: 60, alignment: .leading)
            Text(up ? "Running at \(address)" : server.starting ? "Loading" : "Not running")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func stepRow<Control: View>(_ title: String, detail: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            control()
        }
    }
}
