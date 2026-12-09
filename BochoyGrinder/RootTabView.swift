import SwiftUI
import SwiftData

/// 根容器：自定义底部导航（原型 .bottom-nav）+ 会话页/快捷补录/Toast 的全局呈现。
struct RootTabView: View {

    @Bindable var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .drinks
    @State private var hidesBottomNav = false
    @State private var openedRecord: GrindRecord?
    @State private var onboarding = FirstPairingOnboardingStore.makeDefault()
    @State private var reconnect = ReconnectPromptState()
    @Query(sort: \Grinder.createdAt) private var pairedGrinders: [Grinder]
    @Query(sort: \GrindRecord.startedAt, order: .reverse)
    private var records: [GrindRecord]

    private var pendingCount: Int { records.filter(\.pending).count }
    private var shouldPresentOnboarding: Bool {
        if CommandLine.arguments.contains("-ui-testing-onboarding") {
            return !onboarding.isResolved
        }
        return onboarding.shouldShow(mode: model.mode, pairedCount: pairedGrinders.count)
    }

    private var shouldPresentReconnect: Bool {
        let mode: AppModel.Mode = CommandLine.arguments.contains("-ui-testing-reconnect") ? .real : model.mode
        return reconnect.shouldShow(
            mode: mode, pendingCount: pendingGrinders.count,
            automaticReconnectTimedOut: model.automaticReconnectTimedOut
        )
    }

    private var pendingGrinders: [Grinder] {
        pairedGrinders.filter { !model.isConnected(to: $0.id) }
    }

    private var showsSessionCover: Bool {
        if model.coordinator.multiStepRun?.hasStarted == true { return true }
        switch model.coordinator.phase {
        case .grinding, .completedWithoutRecord: return true
        default: return false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch tab {
                case .drinks: DrinksView(
                    model: model,
                    onShowRecords: { tab = .records },
                    onAddGrinder: { tab = .settings }
                )
                case .beans: BeansView(model: model)
                case .records: RecordsView(
                    isRecordingEnabled: model.controlPreferences.isRecordingEnabled,
                    openedRecord: $openedRecord
                )
                case .settings: SettingsView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !hidesBottomNav {
                BottomNav(selection: $tab, pendingCount: pendingCount)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onPreferenceChange(PrototypeBottomNavVisibilityKey.self) { hidesBottomNav = $0 }
        .onAppear { model.setForeground(scenePhase == .active) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { reconnect.reset() }
            model.setForeground(phase == .active)
        }
        .onChange(of: model.quickCaptureRecord?.id) { _, recordID in
            if recordID != nil, let record = model.quickCaptureRecord {
                tab = .records
                openedRecord = record
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(Theme.accentDark)
        .fullScreenCover(isPresented: Binding(
            get: { showsSessionCover },
            set: { _ in }
        )) {
            if let run = model.coordinator.multiStepRun, run.hasStarted {
                switch model.coordinator.phase {
                case .grinding(let startedAt):
                    SessionView(model: model, startedAt: startedAt)
                case .completedWithoutRecord:
                    SessionCompletionView(run: run, onBack: model.coordinator.dismissCompletedSession)
                default:
                    MultiStepRunView(model: model)
                }
            } else {
                switch model.coordinator.phase {
                case .grinding(let startedAt):
                    SessionView(model: model, startedAt: startedAt)
                case .completedWithoutRecord:
                    SessionCompletionView(onBack: model.coordinator.dismissCompletedSession)
                default:
                    EmptyView()
                }
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { shouldPresentOnboarding },
            set: { _ in }
        )) {
            OnboardingView(model: model, store: onboarding)
        }
        .sheet(isPresented: Binding(
            get: { shouldPresentReconnect },
            set: { if !$0 { reconnect.dismiss() } }
        )) {
            ReconnectPromptView(model: model, grinders: pendingGrinders) {
                reconnect.dismiss()
            }
        }
        .sheet(isPresented: Binding(
            get: { model.showsQuickCapture },
            set: { if !$0 { model.dismissQuickCapture() } }
        )) {
            if let record = model.quickCaptureRecord {
                QuickCaptureView(record: record)
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toastMessage {
                ToastView(text: toast)
                    .padding(.bottom, 100)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: model.toastMessage)
    }
}

private struct ReconnectPromptView: View {
    let model: AppModel
    let grinders: [Grinder]
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Text("reconnect.title")
                        .font(.system(size: 24, weight: .bold))
                        .padding(.top, 12)
                    Text("reconnect.description")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)

                    VStack(spacing: 10) {
                        ForEach(grinders) { grinder in
                            HStack(spacing: 12) {
                                Image(systemName: "antenna.radiowaves.left.and.right")
                                    .foregroundStyle(Theme.accent)
                                Text(grinder.name).font(.system(size: 16, weight: .semibold))
                                Spacer()
                                if model.isConnected(to: grinder.id) {
                                    Text("state.connected").font(.system(size: 13)).foregroundStyle(Theme.accent)
                                } else {
                                    Button {
                                        Task { await connect(grinder.id) }
                                    } label: {
                                        if model.isConnecting(to: grinder.id) {
                                            ProgressView().controlSize(.small)
                                        } else {
                                            Text("action.connect")
                                        }
                                    }
                                    .disabled(model.isConnecting(to: grinder.id))
                                    .accessibilityLabel(Text(verbatim: "\(L10n.string("action.connect", language: model.appLanguage))\(grinder.name)"))
                                }
                            }
                            .padding(14)
                            .background(Theme.bg, in: RoundedRectangle(cornerRadius: 13))
                        }
                    }

                    Button("reconnect.connectAll") {
                        Task {
                            for grinder in grinders where !model.isConnected(to: grinder.id) {
                                await connect(grinder.id)
                            }
                            if grinders.allSatisfy({ model.isConnected(to: $0.id) }) { onDismiss() }
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(grinders.contains { model.isConnecting(to: $0.id) })
                    Button("reconnect.ignore") { onDismiss() }
                        .buttonStyle(SecondaryButtonStyle())
                    Text("reconnect.note")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                }
                .padding(22)
            }
            .background(Theme.surface.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("reconnect.prompt")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reconnect.sheet")
        .presentationDetents([.fraction(0.6)])
        .prototypeSheet()
    }

    private func connect(_ id: UUID) async {
        do {
            try await model.connectGrinder(id: id)
            if grinders.allSatisfy({ model.isConnected(to: $0.id) }) { onDismiss() }
        } catch {
            model.connectionError = "error.connect"
        }
    }
}

#Preview {
    RootTabView(model: AppModel())
}
