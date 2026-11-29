import SwiftUI
import UIKit

/// 表单草稿图片：待保存的自定义 Data 直接预览，其余走持久化引用解析。
struct DrinkDraftIconView: View {
    let draft: DrinkIconDraft
    let resolvedIcon: DrinkIconReference?
    let fallback: DrinkHomeIconKind
    var size: CGFloat = 88
    var cornerRadius: CGFloat = 22

    var body: some View {
        if case .pendingCustom(let data) = draft, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
                .accessibilityIdentifier("drink.icon.pendingCustom")
        } else {
            DrinkIconView(
                icon: resolvedIcon, fallback: fallback, size: size, cornerRadius: cornerRadius
            )
        }
    }
}

/// 饮品图片统一渲染：内置图、自定义图，未匹配时保留原有 SF Symbol。
struct DrinkIconView: View {
    let icon: DrinkIconReference?
    let fallback: DrinkHomeIconKind
    var size: CGFloat = 46
    var cornerRadius: CGFloat = 12

    var body: some View {
        content
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }

    @ViewBuilder
    private var content: some View {
        switch icon {
        case .bundled(let selection):
            if let image = selection.resourceImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .accessibilityIdentifier("drink.icon.\(selection.rawValue)")
            } else {
                fallbackIcon
            }
        case .custom(let path):
            if let image = DrinkPhotoStore.image(named: path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .accessibilityIdentifier("drink.icon.custom")
            } else {
                fallbackIcon
            }
        case nil:
            fallbackIcon
        }
    }

    private var fallbackIcon: some View {
        Image(systemName: fallback.systemName)
            .font(.system(size: size * 0.58))
            .foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("home.icon.\(fallback.accessibilitySuffix)")
    }
}
