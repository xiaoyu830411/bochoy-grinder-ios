import SwiftUI
import SwiftData

/// 会话页（真实 grinding 状态起点 + 墙钟正计时 + 饮品上下文 + 参数三栏 + 滑动停止）。
/// 收到真实停止状态后结束；手动停止只发送命令并等待设备状态，记录开启时建档并带标记。
struct SessionView: View {

    let model: AppModel
    let startedAt: Date
    @State private var stopErrorKey: String?
    @Query private var beans: [Bean]
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    private func stopFromApp() {
        stopErrorKey = nil
        Task {
            do {
                try await model.coordinator.stop()
            } catch {
                stopErrorKey = "error.stop.failed"
            }
        }
    }

    private var beanNames: String {
        model.profile.beanIds.compactMap { id in beans.first(where: { $0.id == id })?.name }
            .joined(separator: " · ")
    }

    private var run: MultiStepRunState? { model.coordinator.multiStepRun }

    private var canStopFromApp: Bool {
        if let run {
            return run.activeOrigin == .appInitiated && !model.coordinator.isAppControlDisabled
        }
        return true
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

            if let run {
                Text("multi.stepProgress \(run.currentStepIndex + 1) \(run.plan.steps.count)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.accentDark)
                    .padding(.top, 12)
                    .accessibilityIdentifier("multi.stepProgress")
                Label("multi.doNotQuit", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.warm)
                    .padding(.top, 4)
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
                if let sessionResultError = model.coordinator.sessionResultError {
                    VStack(spacing: 8) {
                        Text(LocalizedStringKey(sessionResultError))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.danger)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("session.result.error")
                        Button("action.recheck") {
                            Task { await model.coordinator.recheckSessionResult() }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("session.recheck")
                    }
                }
                if let stopErrorKey {
                    Text(LocalizedStringKey(stopErrorKey))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.danger)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("session.stop.error")
                }
                if canStopFromApp {
                    SlideActionControl(
                        tint: Theme.danger,
                        progressTint: Theme.danger.opacity(0.18),
                        title: "action.slideToStop",
                        accessibilityLabel: "action.stop",
                        icon: "stop",
                        identifier: "slide.stop"
                    ) {
                        stopFromApp()
                    }
                    Text(run == nil ? "session.stop.message" : "multi.stop.message")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                    if voiceOverEnabled || CommandLine.arguments.contains("-ui-testing-accessibility") {
                        Button("action.stop") {
                            stopFromApp()
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("slide.stop.accessible")
                    }
                } else {
                    Label("multi.physicalStop", systemImage: "hand.tap")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, 20)
                        .accessibilityIdentifier("multi.physicalStop")
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 34)
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
    }
}

struct SessionCompletionView: View {
    var run: MultiStepRunState? = nil
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 20, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("action.back"))
                .accessibilityIdentifier("session.completed.back")
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)

            Spacer()
            if let run, case .finished(let status) = run.transition {
                Text(status == .incomplete ? "record.incomplete" : "session.completed")
                    .font(.system(size: 28, weight: .bold))
                Text("record.executedSteps \(run.outcomes.count) \(run.plan.steps.count)")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 12)
                    .accessibilityIdentifier("multi.completed.progress")
            } else {
                Text("session.completed")
                    .font(.system(size: 28, weight: .bold))
            }
            Spacer()
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("session.completed")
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
