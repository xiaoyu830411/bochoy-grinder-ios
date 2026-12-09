import SwiftUI

/// 原型设计令牌（index.css :root / 组件类）。全局深色，色值经 OKLCH 精确转换。
extension Color {
    static func oklch(_ lightness: Double, _ chroma: Double, _ hue: Double, opacity: Double = 1) -> Color {
        let rgb = OklchColor(lightness: lightness, chroma: chroma, hue: hue).srgb
        return Color(.sRGB, red: rgb.0, green: rgb.1, blue: rgb.2, opacity: opacity)
    }
}

enum Theme {
    static let bg = Color.oklch(0, 0, 0)                       // --p-paper
    static let surface = Color.oklch(0.205, 0.018, 255)        // --p-surface
    static let ink = Color.oklch(0.96, 0.006, 250)             // --p-ink
    static let muted = Color.oklch(0.72, 0.018, 250)           // --p-muted
    static let accent = Color.oklch(0.72, 0.16, 255)           // --p-blue
    static let accentDark = Color.oklch(0.82, 0.10, 250)       // --p-blue-light
    static let blueSoft = Color.oklch(0.29, 0.055, 255)        // --p-blue-soft
    static let line = Color.oklch(0.32, 0.025, 255)            // --p-line
    static let danger = Color.oklch(0.63, 0.19, 25)            // --p-danger
    static let navBg = Color.oklch(0.17, 0.02, 255, opacity: 0.96)
    static let warm = Color.oklch(0.84, 0.08, 250)
    static let warmBg = Color.oklch(0.30, 0.055, 255)
    static let star = Color.oklch(0.59, 0.14, 75)
    static let secondaryButtonBg = Color.oklch(0.24, 0.025, 255)
    static let segmentedBg = Color.oklch(0.22, 0.02, 255)
    static let toastBg = Color.oklch(0.29, 0.02, 280, opacity: 0.96)
    static let beanActionsBg = Color.oklch(0.15, 0.022, 255, opacity: 0.96)
}

// MARK: - 按钮（.primary-button / .secondary-button / .danger-button）

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 15))
            .foregroundStyle(.black)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.secondaryButtonBg, in: RoundedRectangle(cornerRadius: 15))
            .foregroundStyle(Theme.ink)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct DangerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.danger, in: RoundedRectangle(cornerRadius: 15))
            .foregroundStyle(.white)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

/// 圆形图标按钮（.icon-button）：44pt，按下缩放 + 淡蓝底。
struct IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Circle())
            .background(configuration.isPressed ? Theme.blueSoft : .clear, in: Circle())
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
    }
}

// MARK: - 组件

/// .soft-badge
struct SoftBadge: View {
    let titleKey: LocalizedStringKey
    var warm = false

    var body: some View {
        Text(titleKey)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(warm ? Theme.warmBg : Theme.blueSoft, in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(warm ? Theme.warm : Theme.accentDark)
    }
}

/// .card：surface 底 + 1px 线 + 16 圆角
struct CardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16).stroke(Theme.line, lineWidth: 1)
            }
    }
}

extension View {
    func cardStyle() -> some View { modifier(CardModifier()) }
}

/// 原型品牌行：菠菜研磨 + 始终为 accent 的状态点 + 连接文字。
struct BrandHeader: View {
    let isConnected: Bool

    var body: some View {
        HStack {
            Text("app.brand")
                .font(Font(UIFont.systemFont(ofSize: 16, weight: UIFont.Weight(rawValue: 0.48))))
                .tracking(0.48)
            Spacer()
            HStack(spacing: 6) {
                Circle()
                    .fill(Theme.accent)
                    .frame(width: 6, height: 6)
                Text(isConnected ? "brand.connected" : "brand.disconnected")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 48)
    }
}

/// .large-title / .home-heading
struct LargeTitle: View {
    let titleKey: LocalizedStringKey
    var subtitleKey: LocalizedStringKey?
    var trailing: AnyView?

    init(_ titleKey: LocalizedStringKey, subtitle: LocalizedStringKey? = nil, trailing: AnyView? = nil) {
        self.titleKey = titleKey
        self.subtitleKey = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 8) {
                Text(titleKey)
                    .font(.system(size: 34, weight: .bold))
                    .tracking(-1.2)
                if let subtitleKey {
                    Text(subtitleKey)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.muted)
                }
            }
            Spacer()
            trailing
        }
        .padding(.top, 30)
        .padding(.bottom, 24)
    }
}

/// .section-title
struct SectionTitle: View {
    let titleKey: LocalizedStringKey
    var trailing: AnyView?

    init(_ titleKey: LocalizedStringKey, trailing: AnyView? = nil) {
        self.titleKey = titleKey
        self.trailing = trailing
    }

    var body: some View {
        HStack {
            Text(titleKey).font(.system(size: 17, weight: .semibold))
            Spacer()
            trailing
        }
        .padding(.bottom, 9)
        .frame(minHeight: 30)
    }
}

/// 顶部返回栏（.top-bar）：48 / 标题 / 48
struct PrototypeTopBar: View {
    let titleKey: LocalizedStringKey
    var trailing: AnyView?
    var showsBack = true
    @Environment(\.dismiss) private var dismiss
    private let onBack: (() -> Void)?

    init(
        _ titleKey: LocalizedStringKey, trailing: AnyView? = nil,
        showsBack: Bool = true, onBack: (() -> Void)? = nil
    ) {
        self.titleKey = titleKey
        self.trailing = trailing
        self.showsBack = showsBack
        self.onBack = onBack
    }

    var body: some View {
        ZStack {
            HStack {
                if showsBack {
                    Button { if let onBack { onBack() } else { dismiss() } } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                    }
                    .buttonStyle(IconButtonStyle())
                    .accessibilityIdentifier("prototype.back")
                } else {
                    Spacer().frame(width: 48, height: 48)
                }
                Spacer()
                trailing
                    .frame(minWidth: 44, minHeight: 44)
            }
            Text(titleKey)
                .font(.system(size: 16, weight: .semibold))
        }
        .frame(minHeight: 54)
        .padding(.horizontal, -5)
        .padding(.bottom, 8)
    }
}

/// .toast：底部浮层提示
struct ToastView: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark")
            Text(text)
        }
        .font(.system(size: 14))
        .padding(.horizontal, 17)
        .padding(.vertical, 12)
        .background(Theme.toastBg, in: RoundedRectangle(cornerRadius: 14))
        .foregroundStyle(.white)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }
}

/// 深色弹层统一外观（.sheet）：surface 底 + 顶部 grabber + 大圆角。
extension View {
    func prototypeSheet() -> some View {
        self
            .presentationBackground(Theme.surface)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(24)
            .preferredColorScheme(.dark)
    }
}

/// 屏幕底色与默认前景（.screen）
extension View {
    func prototypeScreen() -> some View {
        self
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.bg.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
    }
}
