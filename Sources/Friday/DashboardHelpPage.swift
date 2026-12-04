import AppKit
import SwiftUI

struct HelpPage: View {
    private var basics: [(symbol: String, title: String, detail: String)] {
        [
            ("waveform", "Talk", "Tap right ⌥ to talk, tap again to end, or hold it. Or say “\(Config.wakePhrase)”."),
            ("pencil", "Write", "In any text field, double tap right ⌥ to edit; tap once more to draft, fix or rewrite from context."),
            ("drop", "The drop", "Drag it to any edge. Hover for Chat and Dashboard."),
            ("macwindow", "Your Mac", "Ask her to open apps, switch tabs, type or click. She asks before anything risky."),
            ("stop.circle", "Stop", "Hold right ⌥ and press Esc to stop everything."),
            ("questionmark.bubble", "Anything else", "Just ask Friday how something works."),
        ]
    }

    var body: some View {
        DashboardScroll {
            DashboardSection("Basics") {
                ForEach(Array(basics.enumerated()), id: \.element.title) { idx, item in
                    if idx > 0 { DashboardDivider() }
                    HStack(spacing: FridayStyle.Space.sm) {
                        Image(systemName: item.symbol)
                            .foregroundStyle(FridayStyle.accent)
                            .frame(width: 20)
                        Text(item.title)
                            .font(.callout.weight(.semibold))
                            .frame(width: 110, alignment: .leading)
                        Text(item.detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                }
            }

            DashboardSection("Actions") {
                HStack(spacing: FridayStyle.Space.md) {
                    Button {
                        Onboarding.shared.replay()
                    } label: {
                        Label("Replay Onboarding", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(.bordered)

                    Spacer()

                    Button(role: .destructive) {
                        NSApp.terminate(nil)
                    } label: {
                        Label("Quit Friday", systemImage: "power")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }
}
