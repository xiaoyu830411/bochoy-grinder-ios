import SwiftUI
import SwiftData

/// 配置参数页（M1e 纵切面）：微调 + Dirty 标识 + 打钩保存 + 发送。
struct ConfigParamsView: View {

    @Bindable var model: AppModel
    @State private var showReady = false
    @State private var showFailure = false
    @State private var showBeanPicker = false
    @Query private var beans: [Bean]

    private var linkedBeans: [Bean] {
        model.profile.beanIds.compactMap { id in beans.first(where: { $0.id == id }) }
    }

    private var availableBeans: [Bean] {
        beans.filter { !model.profile.beanIds.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("params.section") {
                    ParameterRow(title: "params.grind", value: Bindable(model.editState).editingParameters.grind, range: 0...1500)
                    ParameterRow(title: "params.motor", value: Bindable(model.editState).editingParameters.motor, range: 0...1500)
                    ParameterRow(title: "params.feed", value: Bindable(model.editState).editingParameters.feed, range: 0...150)
                }
                Section {
                    HStack {
                        Text("params.dose")
                        Spacer()
                        TextField("g", value: Bindable(model.editState).editingDose, format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                    }
                }
                Section("profiles.linkedBeans") {
                    ForEach(linkedBeans) { bean in
                        HStack {
                            Text(bean.name)
                            if bean.isFinished {
                                Text("beans.finished").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                model.unlinkBeanFromCurrentProfile(bean)
                            } label: {
                                Label("action.delete", systemImage: "trash")
                            }
                        }
                    }
                    Button("profiles.addBean") { showBeanPicker = true }
                }
                Section {
                    Button("action.send") {
                        Task { await model.coordinator.send(model.editState.parametersToPush) }
                    }
                    .disabled(!model.coordinator.isConnected || model.coordinator.phase == .sending)
                    if !model.coordinator.isConnected {
                        Text("state.notConnected")
                            .foregroundStyle(.secondary)
                            .font(.footnote)
                    }
                    if model.coordinator.phase == .sending {
                        ProgressView()
                    }
                }
            }
            .navigationTitle(model.currentTitle)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.saveConfig() } label: {
                        Image(systemName: "checkmark")
                    }
                    .disabled(!model.editState.isDirty)
                }
                ToolbarItem(placement: .topBarLeading) {
                    if model.editState.isDirty {
                        Text("state.dirty")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .onChange(of: model.coordinator.phase) { _, phase in
                if case .readyToStart = phase { showReady = true }
                if case .failure = phase { showFailure = true }
            }
            .sheet(isPresented: $showReady) {
                ReadyView(model: model)
            }
            .sheet(isPresented: $showBeanPicker) {
                NavigationStack {
                    List(availableBeans) { bean in
                        Button {
                            model.linkBeanToCurrentProfile(bean)
                        } label: {
                            HStack {
                                Text(bean.name)
                                Spacer()
                                Image(systemName: "plus.circle")
                            }
                        }
                    }
                    .overlay {
                        if availableBeans.isEmpty {
                            ContentUnavailableView("profiles.allLinked", systemImage: "checkmark.circle")
                        }
                    }
                    .navigationTitle("profiles.addBean")
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("action.done") { showBeanPicker = false }
                        }
                    }
                }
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
}

private struct ParameterRow: View {
    let title: String
    @Binding var value: UInt16
    let range: ClosedRange<UInt16>

    var body: some View {
        HStack {
            Text(LocalizedStringKey(title))
            Spacer()
            Button { if value > range.lowerBound { value -= 1 } } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            TextField("", value: $value, format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .frame(width: 70)
                .onChange(of: value) { _, newValue in
                    value = min(max(newValue, range.lowerBound), range.upperBound)
                }
            Button { if value < range.upperBound { value += 1 } } label: {
                Image(systemName: "plus.circle")
            }
            .buttonStyle(.borderless)
        }
    }
}
