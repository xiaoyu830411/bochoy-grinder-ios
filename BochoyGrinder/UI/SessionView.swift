import SwiftUI
import SwiftData

/// 会话页（真实 grinding 状态起点 + 墙钟正计时 + 饮品上下文 + 参数三栏 + 滑动停止）。
/// 收到真实停止状态后结束；手动停止只发送命令并等待设备状态，建档并带标记。
struct SessionView: View {

    let model: AppModel
    let startedAt: Date
    @Query private var beans: [Bean]
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    private var beanNames: String {
        model.profile.beanIds.compactMap { id in beans.first(where: { $0.id == id })?.name }
            .joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Theme.accent)
                    .frame(width: 8, height: 8)
                    .modifier(PulseModifier())
                Text("state.grinding")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.warm)
            }

            TimelineView(.periodic(from: startedAt, by: 1)) { context in
                let elapsed = SessionElapsed.seconds(startedAt: startedAt, at: context.date)
                ZStack {
                    Circle()
                        .stroke(Theme.accent, lineWidth: 8)
                    VStack(spacing: 10) {
                        Text(verbatim: "\(elapsed)")
                            .font(.system(size: 59, weight: .medium))
                            .tracking(-2)
                            .monospacedDigit()
                            .accessibilityIdentifier("session.elapsed.value")
                        Text("session.elapsed")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.muted)
                    }
                }
                .frame(width: 242, height: 242)
                .padding(.vertical, 24)
            }

            Text(model.drink.name)
                .font(.system(size: 28, weight: .bold))
            Text([model.profile.name, beanNames].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
                .padding(.top, 5)

            if let params = model.coordinator.pushedParameters {
                HStack {
                    SessionParam(title: "params.grind", value: "\(params.grind)")
                    SessionParam(title: "params.motor", value: "\(params.motor)")
                    SessionParam(title: "params.feed", value: "\(params.feed)")
                }
                .padding(.vertical, 17)
                .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
                .padding(.horizontal, 22)
                .padding(.top, 20)
            }

            Label(model.grinderName.isEmpty ? "CRYSTAL" : model.grinderName, systemImage: "dot.radiowaves.left.and.right")
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
                .padding(.top, 15)

            Spacer()

            VStack(spacing: 10) {
                SlideActionControl(
                    tint: Theme.danger,
                    progressTint: Theme.danger.opacity(0.18),
                    title: "action.slideToStop",
                    accessibilityLabel: "action.stop",
                    icon: "stop",
                    identifier: "slide.stop"
                ) {
                    Task { try? await model.coordinator.stop() }
                }
                Text("session.stop.message")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                if voiceOverEnabled || CommandLine.arguments.contains("-ui-testing-accessibility") {
                    Button("action.stop") {
                        Task { try? await model.coordinator.stop() }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("slide.stop.accessible")
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 34)
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
    }
}

private struct SessionParam: View {
    let title: LocalizedStringKey
    let value: String

    var body: some View {
        VStack(spacing: 6) {
            Text(value).font(.system(size: 22, weight: .bold))
            Text(title).font(.system(size: 12)).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct PulseModifier: ViewModifier {
    @State private var pulsing = false

    func body(content: Content) -> some View {
        content
            .opacity(pulsing ? 0.35 : 1)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulsing)
            .onAppear { pulsing = true }
    }
}
