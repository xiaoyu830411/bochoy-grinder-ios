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

/// 参数页（原型大数字控件 + 标题旁打钩保存 + 关联豆子子页 + 发送主按钮）。
/// 数值仍使用 DECISIONS.md 确认的设备原生刻度，不套用原型旧时间参数。
struct ConfigParamsView: View {

    @Bindable var model: AppModel
    var onShowRecords: (() -> Void)? = nil
    @State private var showReady = false
    @State private var showFailure = false
    @Query private var beans: [Bean]

    private var linkedCount: Int {
        model.profile.beanIds.count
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
                    Text("params.hint")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                        .padding(.top, -12)

                    VStack(spacing: 4) {
                        ParameterRow(
                            title: "params.grind", identifier: "parameter.grind.value",
                            value: Bindable(model.editState).editingParameters.grind,
                            range: 0...1500
                        )
                        ParameterRow(
                            title: "params.motor", identifier: "parameter.motor.value",
                            value: Bindable(model.editState).editingParameters.motor,
                            range: 0...1500
                        )
                        ParameterRow(
                            title: "params.feed", identifier: "parameter.feed.value",
                            value: Bindable(model.editState).editingParameters.feed,
                            range: 0...150
                        )
                        LocalCountdownRow(value: Bindable(model.editState).editingCountdownSeconds)
                    }
                    .disabled(model.coordinator.phase == .sending)

                    HStack(spacing: 12) {
                        Image(systemName: "scalemass")
                            .font(.system(size: 22))
                            .foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("params.dose").font(.system(size: 14, weight: .semibold))
                            Text("params.dose.saved").font(.system(size: 11)).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        TextField("", value: Bindable(model.editState).editingDose, format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 70)
                            .font(.system(size: 24, weight: .bold))
                        Text("g").foregroundStyle(Theme.muted)
                    }
                    .padding(16)
                    .cardStyle()
                    .disabled(model.coordinator.phase == .sending)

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

                    VStack(spacing: 10) {
                        Button {
                            Task {
                                await model.coordinator.send(
                                    model.editState.parametersToPush,
                                    localCountdownSeconds: model.editState.countdownSecondsToUse
                                )
                            }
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
                        .disabled(!model.coordinator.isConnected || model.coordinator.phase == .sending)

                        Text(model.coordinator.isConnected ? "params.send.notice" : "state.notConnected")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                    }
                    .padding(.top, 4)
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
            case .readyToStart:
                showReady = true
            case .sending, .grinding, .idle:
                showReady = false
            case .starting:
                showReady = true
            case .failure:
                showReady = false
                showFailure = true
            }
        }
        .navigationDestination(isPresented: $showReady) {
            ReadyView(model: model)
        }
        .alert("error.title", isPresented: $showFailure) {
            Button("action.ok", role: .cancel) {}
        } message: {
            if case .failure(let key) = model.coordinator.phase {
                Text(LocalizedStringKey(key))
            }
        }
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

/// 本机倒计时：仅用于 App 圆环提示，不随 BLE 参数发送。
struct LocalCountdownRow: View {
    @Binding var value: Double
    @FocusState private var isEditing: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("params.countdown")
                    Text("unit.second.short")
                        .font(.system(size: 11))
                }
                .font(.system(size: 14))
                .foregroundStyle(Theme.muted)
                Text("params.countdown.local")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.muted)
            }
            Spacer()
            HStack(spacing: 0) {
                Button { value = LocalCountdown.normalizedDuration(value - 0.5) } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.accentDark)
                        .frame(minWidth: 44, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("countdown.minus")
                TextField("", value: $value, format: .number)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.center)
                    .frame(width: 82)
                    .font(.system(size: 32, weight: .semibold))
                    .monospacedDigit()
                    .tracking(-1)
                    .accessibilityIdentifier("countdown.value")
                    .focused($isEditing)
                    .onSubmit { value = LocalCountdown.normalizedDuration(value) }
                    .onChange(of: isEditing) { _, editing in
                        if !editing { value = LocalCountdown.normalizedDuration(value) }
                    }
                Button { value = LocalCountdown.normalizedDuration(value + 0.5) } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.accentDark)
                        .frame(minWidth: 44, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("countdown.plus")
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

    var body: some View {
        NavigationStack {
            List(availableBeans) { bean in
                Button { onSelect(bean) } label: {
                    HStack(spacing: 13) {
                        Image(systemName: "leaf").foregroundStyle(Theme.accentDark)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(bean.name).font(.system(size: 16, weight: .semibold))
                            Text(bean.roaster.isEmpty ? String(localized: "beans.noRoaster") : bean.roaster)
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
