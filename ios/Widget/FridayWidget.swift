import SwiftUI
import WidgetKit

@main
struct FridayWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "today", provider: TodayProvider()) { entry in
            TodayFamilyView(entry: entry)
        }
        .configurationDisplayName("Today")
        .description("Your Friday Today list, open items first.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct TodayFamilyView: View {
    let entry: TodayEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        TodayWidgetView(entry: entry, family: family).containerBackground(.fill.tertiary, for: .widget)
    }
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry {
        TodayEntry(date: .now, state: .items([TodayItem(id: "1", text: "Your Today list", done: false)]))
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (TodayEntry) -> Void) {
        Task { completion(await TodayEntry.load()) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<TodayEntry>) -> Void) {
        Task {
            let entry = await TodayEntry.load()
            completion(Timeline(entries: [entry], policy: .after(entry.date.addingTimeInterval(30 * 60))))
        }
    }
}
