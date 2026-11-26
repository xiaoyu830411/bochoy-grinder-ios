import SwiftUI

/// 会话页：状态驱动（DECISIONS.md §3，无倒计时）——实时状态 + 已用时长 + 停止。
struct SessionView: View {

    let model: AppModel
    let startedAt: Date

    var body: some View {
        VStack(spacing: 32) {
            Spacer()
            ProgressView()
                .scaleEffect(2)
            Text("state.grinding")
                .font(.title2)
            TimelineView(.periodic(from: startedAt, by: 1)) { context in
                Text("\(Int(context.date.timeIntervalSince(startedAt))) s")
                    .font(.system(.largeTitle, design: .monospaced))
            }
            Spacer()
            Button(role: .destructive) {
                Task { try? await model.coordinator.stop() }
            } label: {
                Text("action.stop")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 24)
            .padding(.bottom, 40)
        }
    }
}
