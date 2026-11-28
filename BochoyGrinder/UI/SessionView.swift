import SwiftUI
import SwiftData

/// 会话页（原型 live 指示 + 本机倒计时圆环 + 饮品上下文 + 参数三栏 + 停止确认）。
/// 归零只停在 0；结束仍由设备状态或手动停止驱动，手动停止建档并带标记。
struct SessionView: View {

    let model: AppModel
    let startedAt: Date
    @Query private var beans: [Bean]
    @State private var confirmingStop = false

    private var beanNames: String {
        model.profile.beanIds.compactMap { id in beans.first(where: { $0.id == id })?.name }
            .joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            HStack(spacing: 8) {
                Circle()
                    .fill(Theme.accent)
                    .frame(width: 8, height: 8)
                    .modifier(PulseModifier())
                Text("state.grinding")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.warm)
            }

            TimelineView(.periodic(from: startedAt, by: 0.1)) { context in
                let duration = model.coordinator.pushedCountdownSeconds ?? 12
                let remaining = LocalCountdown.remaining(
                    duration: duration, startedAt: startedAt, at: context.date
                )
                ZStack {
                    Circle()
                        .stroke(Theme.line, lineWidth: 8)
                    Circle()
                        .trim(
                            from: 0,
                            to: LocalCountdown.progress(duration: duration, startedAt: startedAt, at: context.date)
                        )
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 10) {
                        Text(remaining.formatted(.number.precision(.fractionLength(1))))
                            .font(.system(size: 59, weight: .medium))
                            .tracking(-2)
                            .monospacedDigit()
                            .accessibilityIdentifier("session.countdown.value")
                        Text("session.countdown")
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

            Button { confirmingStop = true } label: {
                Label("action.stop", systemImage: "stop")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .overlay(Capsule().stroke(Theme.danger, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.bottom, 34)
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .sheet(isPresented: $confirmingStop) {
            PrototypeConfirmationSheet(
                title: "session.stop.title", message: "session.stop.message", confirmation: "action.stop",
                cancel: "session.continue"
            ) {
                Task { try? await model.coordinator.stop() }
            }
        }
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
