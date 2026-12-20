import SwiftUI
import SwiftData

/// 原型顶栏右侧“记录”：跳到全局记录页，不过滤当前饮品。
struct PrototypeRecordsAction: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("tab.records")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(minWidth: 48, minHeight: 48)
        }
        .buttonStyle(.plain)
    }
}

/// 参数页（原型大数字控件 + 关联豆子子页）。
/// 普通入口保留标题旁保存与发送主按钮；结构编辑入口只显示底部保存按钮。
/// 数值仍使用 DECISIONS.md 确认的设备原生刻度，不套用原型旧时间参数。
struct ConfigParamsView: View {

    @Bindable var model: AppModel
    var onShowRecords: (() -> Void)? = nil
    var onCancelReady: (() -> Void)? = nil
    var allowsStepStructureEditing = false
    @State private var showReady = false
    @Query private var beans: [Bean]
    @Query(sort: \Grinder.createdAt) private var grinders: [Grinder]

    private var editingGrinderName: String {
        guard let id = model.editState.editingGrinderID,
              let grinder = grinders.first(where: { $0.id == id }) else {
            return L10n.string("params.grinder.unassigned", language: model.appLanguage)
        }
        return grinder.name
    }
    private var linkedCount: Int {
        model.profile.beanIds.count
    }

    private var editingStepPlan: Binding<GrindStepPlan> {
        Bindable(model.editState).editingStepPlan
    }

    private var editingStepCount: Int {
        editingStepPlan.wrappedValue.steps.count
    }

    private func cancelPreparation() {
        guard model.coordinator.preparationBackAction == .cancelPreparation else { return }
        model.coordinator.cancelPreparation()
        dismissReady()
    }

    private func dismissReady() {
        showReady = false
        onCancelReady?()
    }

    private var readyNavigation: Binding<Bool> {
        Binding(
            get: {
                showReady && model.coordinator.pushedParameters != nil &&
                    model.coordinator.multiStepRun?.hasStarted != true
            },
            set: { showReady = $0 }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            PrototypeTopBar(
                LocalizedStringKey(model.profile.name),
                trailing: onShowRecords.map { AnyView(PrototypeRecordsAction(action: $0)) }
            )
                .padding(.horizontal, 22)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        Text("params.title")
                            .font(.system(size: 28, weight: .bold))
                            .tracking(-0.6)
                        if !allowsStepStructureEditing {
                            Button { model.saveConfig() } label: {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 48, height: 48)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("action.save")
                            .disabled(model.coordinator.phase == .sending)
                        }
                    }
                    Text("params.hint")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                        .padding(.top, -12)

                    GrindStepFields(
                        step: editingStepPlan.step(at: 0), index: 0, totalCount: editingStepCount,
                        onDelete: allowsStepStructureEditing ? {
                            editingStepPlan.wrappedValue.removeStep(at: 0)
                        } : nil
                    )
                    .disabled(model.coordinator.phase == .sending)

                    if editingStepCount > 1 {
                        ForEach(1..<editingStepCount, id: \.self) { index in
                            GrindStepFields(
                                step: editingStepPlan.step(at: index), index: index, totalCount: editingStepCount,
                                onDelete: allowsStepStructureEditing ? {
                                    editingStepPlan.wrappedValue.removeStep(at: index)
                                } : nil
                            )
                            .disabled(model.coordinator.phase == .sending)
                            .padding(.top, 4)
                        }
                    }

                    if allowsStepStructureEditing {
                        Button {
                            editingStepPlan.wrappedValue.appendStep()
                        } label: {
                            Label("params.addStep", systemImage: "plus")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.accentDark)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 13))
                                .overlay(RoundedRectangle(cornerRadius: 13).stroke(Theme.line))
                        }
                        .buttonStyle(.plain)
                        .disabled(editingStepCount >= GrindStepPlan.maximumStepCount || model.coordinator.phase == .sending)
                        .accessibilityIdentifier("parameter.step.add")
                    }

                    if allowsStepStructureEditing {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("params.grinder.label")
                                .font(.system(size: 14, weight: .semibold))
                            Picker(selection: Bindable(model.editState).editingGrinderID) {
                                Text("params.grinder.unassigned").tag(UUID?.none)
                                ForEach(grinders) { grinder in
                                    Text(grinder.name).tag(UUID?.some(grinder.id))
                                }
                            } label: {
                                Text(editingGrinderName)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .pickerStyle(.menu)
                            .accessibilityIdentifier("parameter.grinder.picker")
                            .accessibilityValue(editingGrinderName)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .cardStyle()
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("parameter.grinder.card")
                        .disabled(model.coordinator.phase == .sending)
                    }

                    NavigationLink {
                        ConfigBeanLinksView(model: model)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("profiles.linkedBeans")
                                    .font(.system(size: 15, weight: .semibold))
                                Text("profiles.linkedCount \(linkedCount)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundStyle(Theme.muted)
                        }
                        .frame(minHeight: 54)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if allowsStepStructureEditing {
                        Button { model.saveConfig() } label: {
                            Text("action.save")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(model.coordinator.phase == .sending)
                        .accessibilityIdentifier("parameter.save")
                        .padding(.top, 4)
                    } else {
                        VStack(spacing: 10) {
                            Button {
                                if model.beginCurrentProfilePreparation() { showReady = true }
                            } label: {
                                HStack(spacing: 9) {
                                    if model.coordinator.phase == .sending {
                                        ProgressView().controlSize(.small).tint(.black)
                                    } else {
                                        Image(systemName: "antenna.radiowaves.left.and.right")
                                    }
                                    Text(model.coordinator.phase == .sending ? "params.sending" : "action.send")
                                }
                            }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(!model.canPrepareCurrentProfile || model.coordinator.phase == .sending)

                            Text(!model.canPrepareCurrentProfile ? "params.grinder.required" : "params.send.notice")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 30)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .hidesPrototypeBottomNav()
        .navigationBarHidden(true)
        .onChange(of: model.coordinator.phase) { _, phase in
            switch phase {
            case .awaitingSync, .sending, .readyToStart, .starting:
                showReady = model.coordinator.multiStepRun?.hasStarted != true
            case .failure:
                showReady = model.coordinator.pushedParameters != nil
                    && model.coordinator.multiStepRun?.hasStarted != true
            case .grinding, .completedWithoutRecord, .idle:
                showReady = false
            }
        }
        .navigationDestination(isPresented: readyNavigation) {
            ReadyView(
                model: model,
                onCancel: cancelPreparation,
                onCompletedWithoutRecord: dismissReady
            )
        }
    }
}

/// 新建与编辑共用同一组步骤控件；第一步保留既有 UI 测试标识。
struct GrindStepFields: View {
    @Binding var step: GrindStep
    let index: Int
    let totalCount: Int
    var onDelete: (() -> Void)? = nil

    private func identifier(for parameter: String) -> String {
        index == 0 ? "parameter.\(parameter).value" : "parameter.step.\(index + 1).\(parameter).value"
    }

    private var dose: Binding<Double?> {
        Binding(
            get: { step.dose?.grams },
            set: { step.dose = StepDose(grams: $0) }
        )
    }

    var body: some View {
        VStack(spacing: 4) {
            if totalCount > 1 {
                HStack {
                    Text("params.step \(index + 1)")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.accentDark)
                    Spacer()
                    if let onDelete {
                        Button(action: onDelete) {
                            Image(systemName: "trash")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.danger)
                                .frame(width: 44, height: 40)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("params.deleteStep")
                        .accessibilityIdentifier("parameter.step.\(index + 1).delete")
                    }
                }
            }
            ParameterRow(
                title: "params.grind", identifier: identifier(for: "grind"),
                value: $step.grind, range: 0...1500
            )
            ParameterRow(
                title: "params.motor", identifier: identifier(for: "motor"),
                value: $step.motor, range: 0...1500
            )
            ParameterRow(
                title: "params.feed", identifier: identifier(for: "feed"),
                value: $step.feed, range: 0...150
            )
            StepDoseRow(dose: dose, identifier: identifier(for: "dose"))
                .padding(.top, 8)
        }
    }
}

private struct StepDoseRow: View {
    @Binding var dose: Double?
    let identifier: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "scalemass")
                .font(.system(size: 22))
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text("params.dose").font(.system(size: 14, weight: .semibold))
                Text("params.dose.saved").font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            Spacer()
            TextField("", value: $dose, format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 70)
                .font(.system(size: 24, weight: .bold))
                .accessibilityIdentifier(identifier)
            Text("g").foregroundStyle(Theme.muted)
        }
        .padding(16)
        .cardStyle()
    }
}

extension Binding where Value == GrindStepPlan {
    func step(at index: Int) -> Binding<GrindStep> {
        Binding<GrindStep>(
            get: { wrappedValue.steps[index] },
            set: { wrappedValue.updateStep($0, at: index) }
        )
    }
}

/// .parameter-control：44 / 82(32pt 大数字) / 44
struct ParameterRow: View {
    let title: LocalizedStringKey
    let identifier: String
    @Binding var value: UInt16
    let range: ClosedRange<UInt16>

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 14))
                .foregroundStyle(Theme.muted)
            Spacer()
            HStack(spacing: 0) {
                Button { if value > range.lowerBound { value -= 1 } } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.accentDark)
                        .frame(minWidth: 44, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                TextField("", value: $value, format: .number.grouping(.never))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .frame(width: 82)
                    .font(.system(size: 32, weight: .semibold))
                    .monospacedDigit()
                    .tracking(-1)
                    .accessibilityIdentifier(identifier)
                    .onChange(of: value) { _, newValue in
                        value = min(max(newValue, range.lowerBound), range.upperBound)
                    }
                Button { if value < range.upperBound { value += 1 } } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.accentDark)
                        .frame(minWidth: 44, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(minHeight: 56)
        .sensoryFeedback(.impact(weight: .light), trigger: value)
    }
}

/// 关联豆子子页：左滑解除并确认，连续添加选择器保持打开。
private struct ConfigBeanLinksView: View {
    @Bindable var model: AppModel
    @Query private var beans: [Bean]
    @State private var showPicker = false
    @State private var unlinking: Bean?

    private var linkedBeans: [Bean] {
        model.profile.beanIds.compactMap { id in beans.first(where: { $0.id == id }) }
    }

    private var availableBeans: [Bean] {
        beans.filter { !model.profile.beanIds.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            PrototypeTopBar("profiles.linkedBeans")
                .padding(.horizontal, 22)
            List {
                ForEach(linkedBeans) { bean in
                    HStack(spacing: 12) {
                        Image(systemName: "leaf").foregroundStyle(Theme.accentDark)
                        Text(bean.name).font(.system(size: 16, weight: .semibold))
                        if bean.isFinished { SoftBadge(titleKey: "beans.finished", warm: true) }
                    }
                    .frame(minHeight: 56)
                    .listRowBackground(Theme.bg)
                    .listRowSeparatorTint(Theme.line)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { unlinking = bean } label: {
                            Label("action.unlink", systemImage: "link.badge.plus")
                        }
                    }
                }
                Button { showPicker = true } label: {
                    Label("profiles.addBean", systemImage: "plus")
                        .foregroundStyle(Theme.accentDark)
                        .frame(minHeight: 52)
                }
                .listRowBackground(Theme.bg)
                .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .overlay {
                if linkedBeans.isEmpty {
                    PrototypeEmptyState(icon: "leaf", titleKey: "profiles.noBeans", messageKey: "profiles.addBean.hint")
                }
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .hidesPrototypeBottomNav()
        .navigationBarHidden(true)
        .sheet(isPresented: $showPicker) {
            BeanPickerSheet(availableBeans: availableBeans) { bean in
                model.linkBeanToCurrentProfile(bean)
            } onDone: {
                showPicker = false
            }
        }
        .sheet(isPresented: Binding(
            get: { unlinking != nil }, set: { if !$0 { unlinking = nil } }
        )) {
            PrototypeConfirmationSheet(
                title: "profiles.unlink.title", message: "profiles.unlink.message", confirmation: "action.unlink"
            ) {
                if let unlinking { model.unlinkBeanFromCurrentProfile(unlinking) }
            }
        }
    }
}

/// 关联豆子选择弹层（原型 .picker-list：点选即关联，可连续添加）。
private struct BeanPickerSheet: View {
    let availableBeans: [Bean]
    let onSelect: (Bean) -> Void
    let onDone: () -> Void
    @Environment(\.appLanguage) private var appLanguage

    var body: some View {
        NavigationStack {
            List(availableBeans) { bean in
                Button { onSelect(bean) } label: {
                    HStack(spacing: 13) {
                        Image(systemName: "leaf").foregroundStyle(Theme.accentDark)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(bean.name).font(.system(size: 16, weight: .semibold))
                            Text(bean.roaster.isEmpty ? L10n.string("beans.noRoaster", language: appLanguage) : bean.roaster)
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Image(systemName: "plus").foregroundStyle(Theme.accentDark)
                    }
                    .frame(minHeight: 60)
                    .contentShape(Rectangle())
                }
                .listRowBackground(Theme.surface)
                .listRowSeparatorTint(Theme.line)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.surface)
            .foregroundStyle(Theme.ink)
            .overlay {
                if availableBeans.isEmpty {
                    PrototypeEmptyState(
                        icon: "checkmark.circle", titleKey: "profiles.allLinked.title", messageKey: "profiles.allLinked"
                    )
                }
            }
            .navigationTitle("profiles.addBean")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("action.done", action: onDone)
                }
            }
        }
        .prototypeSheet()
    }
}
