import SwiftUI

/// 准备页（原型全屏推送）：设备就绪卡、参数回顾、说明与滑动启动。
struct ReadyView: View {

    let model: AppModel
    var onCancel: (() -> Void)? = nil
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    private var startDisabled: Bool { !model.coordinator.isReadyForStart }

    private var failureKey: String? {
        guard !model.coordinator.isPhysicalSessionActive else { return nil }
        if case .failure(let key) = model.coordinator.phase { return key }
        return nil
    }

    private var showsReadyContent: Bool {
        if case .starting = model.coordinator.phase { return true }
        return model.coordinator.isReadyForStart
    }

    var body: some View {
        VStack(spacing: 0) {
            PrototypeTopBar("ready.title", onBack: onCancel)
                .padding(.horizontal, 22)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("ready.kicker \(model.drink?.name ?? "")")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.accentDark)

                    VStack(alignment: .leading, spacing: 9) {
                        Text(model.coordinator.isPhysicalSessionActive ? "ready.physicalGrinding" : (failureKey != nil
                             ? "ready.syncFailedHeading"
                             : (showsReadyContent ? "ready.heading" : "ready.syncingHeading")))
                            .font(.system(size: 28, weight: .bold))
                            .tracking(-0.6)
                        if !model.coordinator.isPhysicalSessionActive {
                            Text(failureKey != nil
                                 ? "ready.syncFailedHint"
                                 : (showsReadyContent ? "ready.readyHint" : "ready.syncingHint"))
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.muted)
                        }
                    }

                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(startDisabled ? Theme.muted : Theme.accent)
                                .frame(width: 9, height: 9)
                                .background {
                                    if !startDisabled {
                                        Circle().fill(Theme.blueSoft).frame(width: 19, height: 19)
                                    }
                                }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(model.grinderName.isEmpty ? "CRYSTAL" : model.grinderName)
                                    .font(.system(size: 16, weight: .semibold))
                                if model.coordinator.isPhysicalSessionActive {
                                    Text("ready.physicalGrinding")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.accent)
                                } else if let failureKey {
                                    Text(LocalizedStringKey(failureKey))
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.danger)
                                } else if case .starting = model.coordinator.phase {
                                    Text("state.starting")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.muted)
                                } else if model.coordinator.isReadyForStart {
                                    Text("ready.deviceReady")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.muted)
                                } else if model.coordinator.isParameterAdjusting {
                                    Text("ready.parameterAdjusting")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.muted)
                                } else if model.coordinator.systemState == .grinding {
                                    Text("grinder.busy")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.danger)
                                } else if case .readyToStart = model.coordinator.phase {
                                    Text("ready.statePending")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.muted)
                                } else {
                                    Text("ready.preparing")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.muted)
                                }
                            }
                            Spacer()
                        }
                        .frame(minHeight: 62)
                        ReadyCheck(
                            title: "ready.sent",
                            isComplete: model.coordinator.hasVerifiedParameters,
                            isFailed: failureKey != nil,
                            identifier: "ready.parameters"
                        )
                        ReadyCheck(
                            title: "ready.connected",
                            isComplete: model.coordinator.isConnected,
                            isFailed: !model.coordinator.isConnected,
                            identifier: "ready.connection"
                        )
                        if case .unknown = model.coordinator.systemState {
                            HStack {
                                Text("state.system").font(.system(size: 14))
                                Spacer()
                                Label("state.unknown", systemImage: "exclamationmark.triangle.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.danger)
                            }
                        }
                    }
                    .padding(18)
                    .cardStyle()

                    if let params = model.coordinator.pushedParameters {
                        HStack {
                            ReadyParam(title: "params.grind", value: "\(params.grind)")
                            ReadyParam(title: "params.motor", value: "\(params.motor)")
                            ReadyParam(title: "params.feed", value: "\(params.feed)")
                        }
                        .padding(.vertical, 17)
                        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
                    }
                }
                .padding(.horizontal, 22)
            }

            VStack(spacing: 12) {
                if failureKey != nil {
                    Button("ready.resync") {
                        Task { await model.coordinator.retryPreparation() }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(!model.coordinator.isConnected || model.coordinator.pushedParameters == nil)
                    .accessibilityIdentifier("ready.retry")
                }
                if !model.coordinator.isPhysicalSessionActive {
                    if model.coordinator.isAppControlDisabled {
                        if model.coordinator.isReadyForStart {
                            Text("ready.physicalPrompt")
                                .font(.system(size: 16, weight: .semibold))
                                .frame(maxWidth: .infinity, minHeight: 64)
                                .accessibilityIdentifier("ready.physicalPrompt")
                        }
                    } else {
                        Text("ready.caption")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity)
                        SlideToStart(disabled: startDisabled) {
                            Task { await model.coordinator.start() }
                        }
                        Text("ready.physical")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity)
                        if voiceOverEnabled || CommandLine.arguments.contains("-ui-testing-accessibility") {
                            Button("action.start") {
                                Task { await model.coordinator.start() }
                            }
                            .buttonStyle(SecondaryButtonStyle())
                            .disabled(startDisabled)
                            .accessibilityIdentifier("slide.start.accessible")
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 28)
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .hidesPrototypeBottomNav()
        .navigationBarHidden(true)
        .task { await model.coordinator.synchronizePreparedParameters() }
        .alert(LocalizedStringKey(model.coordinator.startError ?? "start.failed"), isPresented: Binding(
            get: { model.coordinator.startError != nil },
            set: { if !$0 { model.coordinator.acknowledgeStartFailure() } }
        )) {
            Button("action.ok", role: .cancel) {}
        } message: {
            Text(model.coordinator.startError == "grinder.busy" ? "ready.busyHint" : "error.start.message")
        }
    }
}

private struct ReadyCheck: View {
    let title: LocalizedStringKey
    let isComplete: Bool
    let isFailed: Bool
    let identifier: String

    var body: some View {
        HStack {
            Text(title).font(.system(size: 14))
            Spacer()
            if isFailed {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.danger)
                    .accessibilityIdentifier("\(identifier).failed")
            } else if isComplete {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.accentDark)
                    .accessibilityIdentifier("\(identifier).complete")
            } else {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityIdentifier("\(identifier).pending")
            }
        }
    }
}

private struct ReadyParam: View {
    let title: LocalizedStringKey
    let value: String

    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: 12)).foregroundStyle(Theme.muted)
            Text(value).font(.system(size: 21, weight: .semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }
}

/// 滑动启动：圆角轨道 + 进度填充 + 方形手柄；拖过 72% 才触发，否则回弹。
struct SlideToStart: View {

    var disabled = false
    let action: () -> Void
    @State private var gesture = SlideStartGesture()
    @State private var completed = false
    @FocusState private var keyboardFocused: Bool
    private let thumbSize: CGFloat = 56

    var body: some View {
        GeometryReader { geometry in
            let trackWidth = geometry.size.width
            let maxOffset = trackWidth - thumbSize - 8
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 19)
                    .fill(Color.oklch(0.23, 0.025, 255))
                    .frame(height: thumbSize + 8)
                RoundedRectangle(cornerRadius: 19)
                    .fill(Theme.blueSoft)
                    .frame(width: max(thumbSize + 8, gesture.offset + thumbSize + 8), height: thumbSize + 8)
                Text(disabled ? "action.slideWaiting" : "action.slideToStart")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.leading, 70)
                    .padding(.trailing, 15)
                    .foregroundStyle(Theme.muted)
                RoundedRectangle(cornerRadius: 15)
                    .fill(disabled ? Color.oklch(0.40, 0.025, 255) : Theme.accent)
                    .frame(width: thumbSize, height: thumbSize)
                    .overlay(Image(systemName: "arrow.right").foregroundStyle(.black))
                    .accessibilityElement()
                    .accessibilityLabel("action.start")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.default) { perform() }
                    .focusable()
                    .focused($keyboardFocused)
                    .onKeyPress(.return) {
                        perform()
                        return .handled
                    }
                    .onKeyPress(.space) {
                        perform()
                        return .handled
                    }
                    .accessibilityIdentifier("slide.start.handle")
                    .offset(x: 4 + gesture.offset)
                    .onTapGesture { keyboardFocused = true }
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                guard !disabled else { return }
                                gesture.update(translation: value.translation.width, maxOffset: maxOffset)
                            }
                            .onEnded { value in
                                var shouldStart = false
                                withAnimation(.spring) {
                                    shouldStart = gesture.release(
                                        finalTranslation: value.translation.width,
                                        maxOffset: maxOffset,
                                        isEnabled: !disabled
                                    )
                                }
                                if shouldStart {
                                    completed.toggle()
                                    action()
                                }
                            },
                        including: disabled ? .none : .all
                    )
                    .disabled(disabled)
            }
        }
        .frame(height: thumbSize + 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("slide.start.track")
        .sensoryFeedback(.success, trigger: completed)
    }

    private func perform() {
        guard !disabled else { return }
        completed.toggle()
        action()
    }
}
