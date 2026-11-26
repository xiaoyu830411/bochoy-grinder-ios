import SwiftUI
import SwiftData

/// 根视图：四 Tab（饮品/豆子/记录/设置）+ 会话页与快捷补录的全局呈现。
struct RootTabView: View {

    @Bindable var model: AppModel
    @Query(sort: \GrindRecord.startedAt, order: .reverse)
    private var records: [GrindRecord]

    var body: some View {
        TabView {
            ConfigParamsView(model: model)
                .tabItem { Label("tab.drinks", systemImage: "cup.and.saucer") }
            NavigationStack {
                ContentUnavailableView("placeholder.m2", systemImage: "leaf")
            }
            .tabItem { Label("tab.beans", systemImage: "leaf") }
            RecordsView()
                .tabItem { Label("tab.records", systemImage: "clock") }
            SettingsView(model: model)
                .tabItem { Label("tab.settings", systemImage: "gearshape") }
        }
        .fullScreenCover(isPresented: Binding(
            get: {
                switch model.coordinator.phase {
                case .starting, .grinding: true
                default: false
                }
            },
            set: { _ in }
        )) {
            if case .grinding(let startedAt) = model.coordinator.phase {
                SessionView(model: model, startedAt: startedAt)
            } else {
                ProgressView("state.starting")
            }
        }
        .sheet(isPresented: Bindable(model.coordinator).showsQuickCapture) {
            if let record = records.first {
                QuickCaptureView(record: record)
            }
        }
    }
}

#Preview {
    RootTabView(model: AppModel())
}
