import SwiftUI

struct PrototypeBottomNavVisibilityKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

extension View {
    /// 原型底部栏只出现在四个主 Tab；所有 push 子页声明隐藏。
    func hidesPrototypeBottomNav() -> some View {
        preference(key: PrototypeBottomNavVisibilityKey.self, value: true)
    }
}

enum AppTab: Int, CaseIterable {
    case drinks, beans, records, settings

    var labelKey: LocalizedStringKey {
        switch self {
        case .drinks: "tab.drinks"
        case .beans: "tab.beans"
        case .records: "tab.records"
        case .settings: "tab.settings"
        }
    }

    var idName: String {
        switch self {
        case .drinks: "drinks"
        case .beans: "beans"
        case .records: "records"
        case .settings: "settings"
        }
    }

    var iconName: String {
        switch self {
        case .drinks: "cup.and.saucer"
        case .beans: "leaf"
        case .records: "clock.arrow.circlepath"
        case .settings: "gearshape"
        }
    }
}

/// 原型 .bottom-nav：深色毛玻璃底、顶部细线、四等分、选中高亮、记录待补角标。
struct BottomNav: View {

    @Binding var selection: AppTab
    let pendingCount: Int

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases, id: \.rawValue) { tab in
                Button {
                    selection = tab
                } label: {
                    BottomNavItem(
                        tab: tab,
                        isSelected: selection == tab,
                        pendingCount: tab == .records ? pendingCount : 0
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("nav.\(tab.idName)")
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 7)
        .padding(.bottom, 7)
        .frame(maxWidth: .infinity)
        .background(
            Theme.navBg
                .overlay(.ultraThinMaterial.opacity(0.4))
                .ignoresSafeArea(edges: .bottom)
        )
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.line).frame(height: 1)
        }
    }
}

private struct BottomNavItem: View {
    let tab: AppTab
    let isSelected: Bool
    let pendingCount: Int

    var body: some View {
        VStack(spacing: 3) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: tab.iconName)
                    .font(.system(size: 23))
                    .frame(height: 26)
                if pendingCount > 0 {
                    Text("\(pendingCount)")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(Theme.accent, in: Capsule())
                        .offset(x: 10, y: -5)
                }
            }
            Text(tab.labelKey)
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
        }
        .foregroundStyle(isSelected ? Theme.accentDark : Theme.muted)
        .frame(maxWidth: .infinity, minHeight: 56)
        .contentShape(Rectangle())
    }
}
