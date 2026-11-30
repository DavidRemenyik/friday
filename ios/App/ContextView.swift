import FridayChat
import SwiftUI

struct ContextView: View {
    private let service: ContextService
    @State private var tab = ContextTab.launch ?? .today
    @AppStorage(FaceSettings.colorKey) private var eyeColorRaw = EyeColor.white.rawValue
    @Environment(\.dismiss) private var dismiss

    init(account: ChatAccount) {
        service = ContextService(account: account)
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab(ContextTab.today.title, systemImage: ContextTab.today.symbol, value: .today) {
                NavigationStack {
                    TodayContextView(service: service)
                        .toolbar { closeButton }
                }
            }
            Tab(ContextTab.memory.title, systemImage: ContextTab.memory.symbol, value: .memory) {
                NavigationStack {
                    MemoryContextView(service: service)
                        .toolbar { closeButton }
                }
            }
            Tab(ContextTab.days.title, systemImage: ContextTab.days.symbol, value: .days) {
                NavigationStack {
                    DaysContextView(service: service)
                        .toolbar { closeButton }
                }
            }
        }
        .tint(ChatTheme.mint)
    }

    @ToolbarContentBuilder
    private var closeButton: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Done") { dismiss() }
        }
    }
}
