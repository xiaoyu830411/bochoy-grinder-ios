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
            get: { model.showsQuickCapture },
            set: { if !$0 { model.dismissQuickCapture() } }
        )) {
            if let record = model.quickCaptureRecord {
                QuickCaptureView(record: record)
            }
        }
        .sheet(item: Binding(
            get: { model.profileAssociationOffer },
            set: { if $0 == nil { model.dismissProfileAssociationOffer() } }
        )) { offer in
            ProfileAssociationOfferView(model: model, offer: offer)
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

private struct ProfileAssociationOfferView: View {
    let model: AppModel
    let offer: ProfileAssociationOffer

    var body: some View {
        VStack(spacing: 18) {
            Text("profiles.associate.new.title")
                .font(.system(size: 24, weight: .bold))
                .padding(.top, 12)
            Text(offer.grinderName)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text("profiles.associate.new.count \(offer.profileCount)")
                .font(.system(size: 14))
            Text("profiles.associate.new.note")
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            Button("profiles.associate.new.accept") { model.acceptProfileAssociationOffer() }
                .buttonStyle(PrimaryButtonStyle())
            Button("profiles.associate.new.dismiss") { model.dismissProfileAssociationOffer() }
                .buttonStyle(SecondaryButtonStyle())
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.surface.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profiles.association.offer")
        .presentationDetents([.fraction(0.45)])
        .prototypeSheet()
    }
}

#Preview {
    RootTabView(model: AppModel())
}
