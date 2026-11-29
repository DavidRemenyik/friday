import FridayChat
import SwiftUI

struct ContextView: View {
    private let service: ContextService
    @State private var tab = ContextTab.launch ?? .today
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
            Tab(ContextTab.wiki.title, systemImage: ContextTab.wiki.symbol, value: .wiki) {
                NavigationStack {
                    WikiContextView(service: service)
                        .toolbar { closeButton }
                }
            }
            Tab(ContextTab.profile.title, systemImage: ContextTab.profile.symbol, value: .profile) {
                NavigationStack {
                    ProfileContextView(service: service)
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
    }

    @ToolbarContentBuilder
    private var closeButton: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Done") { dismiss() }
        }
    }
}
