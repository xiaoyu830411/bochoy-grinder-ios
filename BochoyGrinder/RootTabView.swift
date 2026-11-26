import SwiftUI

/// M0 占位根视图：四个底部导航（饮品/豆子/记录/设置），验证本地化与工程连通。
/// 真实页面在 M1/M2 按 docs/DECISIONS.md 实现。
struct RootTabView: View {
    var body: some View {
        TabView {
            PlaceholderTab(titleKey: "tab.drinks", systemImage: "cup.and.saucer")
                .tabItem { Label("tab.drinks", systemImage: "cup.and.saucer") }
            PlaceholderTab(titleKey: "tab.beans", systemImage: "leaf")
                .tabItem { Label("tab.beans", systemImage: "leaf") }
            PlaceholderTab(titleKey: "tab.records", systemImage: "clock")
                .tabItem { Label("tab.records", systemImage: "clock") }
            PlaceholderTab(titleKey: "tab.settings", systemImage: "gearshape")
                .tabItem { Label("tab.settings", systemImage: "gearshape") }
        }
    }
}

private struct PlaceholderTab: View {
    let titleKey: String
    let systemImage: String

    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                LocalizedStringKey(titleKey),
                systemImage: systemImage,
                description: Text("placeholder.m0")
            )
        }
    }
}

#Preview {
    RootTabView()
}
