import SwiftUI

/// 已开始的多段运行复用统一准备页；返回只负责确认放弃，绝不自动启动下一段。
struct MultiStepRunView: View {
    let model: AppModel
    @State private var confirmingEnd = false

    var body: some View {
        ReadyView(model: model, onCancel: {
            switch model.coordinator.preparationBackAction {
            case .confirmAbandon:
                confirmingEnd = true
            case .cancelPreparation:
                model.coordinator.cancelPreparation()
            case .hidden:
                break
            }
        })
        .sheet(isPresented: $confirmingEnd) {
            PrototypeConfirmationSheet(
                title: "multi.endRemaining.title",
                message: "multi.endRemaining.message",
                confirmation: "multi.endRemaining.confirm"
            ) {
                model.coordinator.endRemainingSteps()
            }
        }
    }
}
