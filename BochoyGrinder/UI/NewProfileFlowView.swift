import SwiftUI

/// 原型 NewConfigFlow：名称 →（有豆子时）选豆 →（多设备时）选磨豆机 → 参数。
struct NewProfileFlowView: View {

    let drink: Drink
    let store: LibraryStore
    var onAddGrinder: () -> Void = {}
    @State private var flow: NewProfileFlowState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var appLanguage

    init(
        drink: Drink, beans: [Bean], grinders: [Grinder], store: LibraryStore,
        onAddGrinder: @escaping () -> Void = {}
    ) {
        self.drink = drink
        self.store = store
        self.onAddGrinder = onAddGrinder
        let flow = NewProfileFlowState(beans: beans, grinders: grinders)
        let suggestion = LibraryStore.defaultParameters()
        flow.parameters = GrindParameters(
            grind: UInt16(suggestion.grind), motor: UInt16(suggestion.motor), feed: UInt16(suggestion.feed)
        )
        flow.dose = suggestion.dose
        _flow = State(initialValue: flow)
    }

    var body: some View {
        VStack(spacing: 0) {
            PrototypeTopBar("profiles.new", onBack: {
                if flow.currentStep == .name { dismiss() } else { flow.goBack() }
            })
            .padding(.horizontal, 22)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    switch flow.currentStep {
                    case .name: nameStep
                    case .beans: beansStep
                    case .grinder: grinderStep
                    case .parameters: parametersStep
                    }
                }
                .padding(22)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .hidesPrototypeBottomNav()
        .navigationBarHidden(true)
    }

    private var nameStep: some View {
        VStack(alignment: .leading, spacing: 22) {
            FlowIntro(title: "profiles.name.heading", subtitle: "profiles.name.hint")
            TextField("profiles.name.placeholder", text: $flow.name)
                .font(.system(size: 20))
                .padding(16)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
            Button("action.continue") { flow.advance() }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!flow.canAdvance)
        }
    }

    private var beansStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            FlowIntro(title: "profiles.linkedBeans", subtitle: "profiles.beans.hint")
            Toggle("profiles.showFinished", isOn: $flow.showsFinishedBeans)
                .font(.system(size: 14, weight: .semibold))
                .tint(Theme.accent)
            ForEach(flow.availableBeans, id: \.id) { bean in
                let selected = flow.selectedBeanIDs.contains(bean.id)
                Button { flow.toggleBean(bean) } label: {
                    HStack(spacing: 13) {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Theme.blueSoft)
                            .frame(width: 48, height: 58)
                            .overlay(Image(systemName: "leaf").foregroundStyle(Theme.accent))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(bean.name).font(.system(size: 16, weight: .semibold))
                            Text(bean.roaster.isEmpty ? L10n.string("beans.noRoaster", language: appLanguage) : bean.roaster)
                                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        if selected { Image(systemName: "checkmark").foregroundStyle(Theme.accentDark) }
                    }
                    .padding(12)
                    .background(selected ? Theme.blueSoft : Theme.surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(selected ? Theme.accent : Theme.line))
                }
                .buttonStyle(.plain)
            }
            Button { flow.advance() } label: {
                HStack {
                    Text("action.continue")
                    if !flow.selectedBeanIDs.isEmpty {
                        Text("profiles.selectedCount \(flow.selectedBeanIDs.count)")
                    }
                }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }

    private var grinderStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            FlowIntro(title: "profiles.grinder.heading", subtitle: "profiles.grinder.hint")
            ForEach(flow.grinders, id: \.id) { grinder in
                Button { flow.selectedGrinderID = grinder.id } label: {
                    HStack(spacing: 13) {
                        Image(systemName: "gearshape").foregroundStyle(Theme.accent)
                        Text(grinder.name).font(.system(size: 16, weight: .semibold))
                        Spacer()
                        if flow.selectedGrinderID == grinder.id {
                            Image(systemName: "checkmark").foregroundStyle(Theme.accentDark)
                        }
                    }
                    .padding(16)
                    .cardStyle()
                }
                .buttonStyle(.plain)
            }
            Button("profiles.grinder.add", action: onAddGrinder)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity, minHeight: 48)
                .buttonStyle(.plain)
            Button("profiles.grinder.use") { flow.advance() }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!flow.canAdvance)
        }
    }

    private var parametersStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Text(flow.name).font(.system(size: 28, weight: .bold))
                SoftBadge(titleKey: "profiles.badge.new")
            }
            Text("params.hint").font(.system(size: 12)).foregroundStyle(Theme.muted)
            GrindStepFields(step: $flow.stepPlan.step(at: 0), index: 0, totalCount: flow.stepPlan.steps.count) {
                flow.stepPlan.removeStep(at: 0)
            }
            if flow.stepPlan.steps.count > 1 {
                ForEach(1..<flow.stepPlan.steps.count, id: \.self) { index in
                    GrindStepFields(
                        step: $flow.stepPlan.step(at: index), index: index, totalCount: flow.stepPlan.steps.count
                    ) {
                        flow.stepPlan.removeStep(at: index)
                    }
                }
            }
            Button {
                flow.stepPlan.appendStep()
            } label: {
                Label("params.addStep", systemImage: "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accentDark)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 13))
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(Theme.line))
            }
            .buttonStyle(.plain)
            .disabled(flow.stepPlan.steps.count >= GrindStepPlan.maximumStepCount)
            .accessibilityIdentifier("parameter.step.add")
            Button {
                store.addProfile(flow.draft, to: drink)
                dismiss()
            } label: {
                Label("profiles.save", systemImage: "checkmark")
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }
}

private struct FlowIntro: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.system(size: 28, weight: .bold)).tracking(-0.6)
            Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.muted)
        }
    }
}
