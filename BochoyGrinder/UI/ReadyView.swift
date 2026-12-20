import SwiftUI

/// 准备页（原型全屏推送）：设备就绪卡、参数回顾、说明与滑动启动。
struct ReadyView: View {

    let model: AppModel
    var onCancel: (() -> Void)? = nil
    var onCompletedWithoutRecord: (() -> Void)? = nil
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    private var startDisabled: Bool { !model.coordinator.isReadyForStart }

    private var awaitingContinuation: Bool {
        if case .awaitingContinuation = model.coordinator.multiStepRun?.transition { return true }
        return false
    }

    private var nextSyncAt: Date? {
        if case .waiting(let date) = model.coordinator.multiStepRun?.transition { return date }
        return nil
    }

    private var failureKey: String? {
        guard case .failure(let key) = model.coordinator.phase else { return nil }
        if model.coordinator.isPhysicalSessionActive, key == "ready.resyncRequired" { return nil }
        return key
    }

    private var showsReadyContent: Bool {
        if case .starting = model.coordinator.phase { return true }
        return model.coordinator.isReadyForStart
    }

    private var heading: LocalizedStringKey {
        if awaitingContinuation { return "multi.continue.heading" }
        if failureKey != nil { return "ready.syncFailedHeading" }
        if model.coordinator.isPhysicalSessionActive { return "ready.physicalGrinding" }
        guard model.coordinator.currentPreparedStep != nil else {
            return showsReadyContent ? "ready.heading" : "ready.syncingHeading"
        }
        let number = (model.coordinator.multiStepRun?.currentStepIndex ?? 0) + 1
        return showsReadyContent ? "ready.stepReady \(number)" : "ready.stepSyncing \(number)"
    }

    private var preparedDose: String {
        guard let grams = model.coordinator.currentPreparedStep?.dose?.grams else { return "—" }
        return "\(String(format: "%g", grams)) g"
    }

    private var showsAlreadyInPlaceHint: Bool {
        showsReadyContent && model.coordinator.parametersAlreadyInPlace
    }

    /// 按需建连发生在进入 `.sending` 之前，准备与同步两个阶段都要显示连接并检查中。
    private var isWaitingForOnDemandConnection: Bool {
        guard !model.coordinator.isConnected else { return false }
        switch model.coordinator.phase {
        case .awaitingSync, .sending: return true
        default: return false
        }
    }

    private var preparationHint: LocalizedStringKey? {
        if awaitingContinuation { return "multi.continue.hint" }
        if failureKey != nil { return "ready.syncFailedHint" }
        if model.coordinator.isPhysicalSessionActive { return nil }
        if showsAlreadyInPlaceHint { return "ready.alreadyInPlace" }
        return showsReadyContent ? "ready.readyHint" : "ready.syncingHint"
    }

    var body: some View {
        VStack(spacing: 0) {
            PrototypeTopBar(
                "ready.title",
                showsBack: onCancel != nil && model.coordinator.preparationBackAction != .hidden,
                onBack: onCancel
            )
                .padding(.horizontal, 22)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("ready.kicker \(model.drink?.name ?? "")")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.accentDark)

                    if let run = model.coordinator.multiStepRun {
                        Label("multi.doNotQuit", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.warm)
                        Text("multi.stepProgress \(run.currentStepIndex + 1) \(run.plan.steps.count)")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.accentDark)
                            .accessibilityIdentifier("multi.stepProgress")
                    }

                    VStack(alignment: .leading, spacing: 9) {
                        Text(heading)
                            .font(.system(size: 28, weight: .bold))
                            .tracking(-0.6)
                        if let preparationHint {
                            Text(preparationHint)
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.muted)
                                .accessibilityIdentifier(
                                    showsAlreadyInPlaceHint ? "ready.alreadyInPlace" : "ready.preparationHint"
                                )
                        }
                    }

                    if let nextSyncAt {
                        VStack(alignment: .leading, spacing: 6) {
                            TimelineView(.periodic(from: .now, by: 0.2)) { context in
                                let seconds = max(0, Int(ceil(nextSyncAt.timeIntervalSince(context.date))))
                                Text("multi.nextCheck \(seconds)")
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.muted)
                                    .accessibilityIdentifier("multi.waiting")
                            }
                            Text("multi.waiting.hint")
                                .font(.system(size: 12))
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
                                if let failureKey {
                                    Text(LocalizedStringKey(failureKey))
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.danger)
                                } else if model.coordinator.isPhysicalSessionActive {
                                    Text("ready.physicalGrinding")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.accent)
                                } else if case .starting = model.coordinator.phase {
                                    Text("state.starting")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.muted)
                                } else if isWaitingForOnDemandConnection {
                                    Text("ready.connectingAndChecking")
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
                            isFailed: false,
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

                    if let step = model.coordinator.currentPreparedStep {
                        HStack {
                            ReadyParam(title: "params.grind", value: "\(step.grind)")
                            ReadyParam(title: "params.motor", value: "\(step.motor)")
                            ReadyParam(title: "params.feed", value: "\(step.feed)")
                            ReadyParam(
                                title: "params.dose", value: preparedDose,
                                identifier: "ready.step.dose.value"
                            )
                        }
                        .padding(.vertical, 17)
                        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
                    } else if let params = model.coordinator.pushedParameters {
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
                if awaitingContinuation {
                    Button("multi.continue") {
                        Task { await model.coordinator.retryPreparation() }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!model.coordinator.isConnected || model.coordinator.systemState != .idle)
                    .accessibilityIdentifier("multi.continue")
                } else if failureKey == "push.unconfirmed" {
                    Button("action.recheck") {
                        Task { await model.coordinator.recheckParameters() }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.coordinator.pushedParameters == nil)
                    .accessibilityIdentifier("ready.recheck")
                } else if failureKey != nil {
                    // 同一恢复动作（retryPreparation 自动按需建连），文案按失败原因区分：
                    // 建连失败叫「重试连接」，参数未到位等仍叫「重新同步」。
                    Button(failureKey == "grinder.not.connected" ? "ready.retryConnection" : "ready.resync") {
                        Task { await model.coordinator.retryPreparation() }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.coordinator.pushedParameters == nil)
                    .accessibilityIdentifier("ready.retry")
                }
                if !model.coordinator.isPhysicalSessionActive, !awaitingContinuation {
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
        .onChange(of: model.coordinator.phase) { _, phase in
            if case .completedWithoutRecord = phase {
                onCompletedWithoutRecord?()
            }
        }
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

struct ReadyCheck: View {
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

struct ReadyParam: View {
    let title: LocalizedStringKey
    let value: String
    var identifier: String? = nil

    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: 12)).foregroundStyle(Theme.muted)
            if let identifier {
                Text(value)
                    .font(.system(size: 21, weight: .semibold)).monospacedDigit()
                    .accessibilityIdentifier(identifier)
            } else {
                Text(value).font(.system(size: 21, weight: .semibold)).monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// 滑动启动：使用共用滑块，手柄占轨道三分之一。
struct SlideToStart: View {
    var disabled = false
    let action: () -> Void

    var body: some View {
        SlideActionControl(
            disabled: disabled,
            tint: Theme.accent,
            progressTint: Theme.blueSoft,
            title: "action.slideToStart",
            disabledTitle: "action.slideWaiting",
            accessibilityLabel: "action.start",
            icon: "arrow.right",
            identifier: "slide.start",
            action: action
        )
    }
}

/// 滑动操作：拖过可用行程的 72% 才触发，否则回弹；保留无障碍与键盘等价路径。
struct SlideActionControl: View {
    var disabled = false
    var tint: Color
    var progressTint: Color
    var title: LocalizedStringKey
    var disabledTitle: LocalizedStringKey? = nil
    var accessibilityLabel: LocalizedStringKey
    var icon: String
    var identifier: String
    let action: () -> Void

    @State private var gesture = SlideStartGesture()
    @State private var completed = false
    @FocusState private var keyboardFocused: Bool
    private let thumbHeight: CGFloat = 56

    var body: some View {
        GeometryReader { geometry in
            let trackWidth = geometry.size.width
            let thumbWidth = trackWidth / 3
            let maxOffset = trackWidth - thumbWidth - 8
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 19)
                    .fill(Color.oklch(0.23, 0.025, 255))
                    .frame(height: thumbHeight + 8)
                RoundedRectangle(cornerRadius: 19)
                    .fill(progressTint)
                    .frame(width: max(thumbWidth + 8, gesture.offset + thumbWidth + 8), height: thumbHeight + 8)
                Text(disabled ? (disabledTitle ?? title) : title)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.leading, thumbWidth + 14)
                    .padding(.trailing, 15)
                    .foregroundStyle(Theme.muted)
                RoundedRectangle(cornerRadius: 15)
                    .fill(disabled ? Color.oklch(0.40, 0.025, 255) : tint)
                    .frame(width: thumbWidth, height: thumbHeight)
                    .overlay(Image(systemName: icon).foregroundStyle(.black))
                    .accessibilityElement()
                    .accessibilityLabel(accessibilityLabel)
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
                    .accessibilityIdentifier("\(identifier).handle")
                    .offset(x: 4 + gesture.offset)
                    .onTapGesture { keyboardFocused = true }
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                guard !disabled else { return }
                                gesture.update(translation: value.translation.width, maxOffset: maxOffset)
                            }
                            .onEnded { value in
                                var shouldPerform = false
                                withAnimation(.spring) {
                                    shouldPerform = gesture.release(
                                        finalTranslation: value.translation.width,
                                        maxOffset: maxOffset,
                                        isEnabled: !disabled
                                    )
                                }
                                if shouldPerform {
                                    completed.toggle()
                                    action()
                                }
                            },
                        including: disabled ? .none : .all
                    )
                    .disabled(disabled)
            }
        }
        .frame(height: thumbHeight + 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(identifier).track")
        .sensoryFeedback(.success, trigger: completed)
    }

    private func perform() {
        guard !disabled else { return }
        completed.toggle()
        action()
    }
}
