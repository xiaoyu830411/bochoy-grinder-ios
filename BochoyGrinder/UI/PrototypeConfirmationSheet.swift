import SwiftUI

/// 原型 Sheet 确认卡：用于删除、解除关联与停止等需要二次确认的动作。
struct PrototypeConfirmationSheet: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let confirmation: LocalizedStringKey
    var cancel: LocalizedStringKey = "action.cancel"
    let action: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 15) {
            Text(title)
                .font(.system(size: 21, weight: .bold))
                .padding(.top, 10)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            Button(confirmation) {
                dismiss()
                action()
            }
            .buttonStyle(DangerButtonStyle())
            Button(cancel) { dismiss() }
                .buttonStyle(SecondaryButtonStyle())
        }
        .padding(22)
        .background(Theme.surface.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("prototype.confirmation")
        .presentationDetents([.height(280)])
        .prototypeSheet()
    }
}
