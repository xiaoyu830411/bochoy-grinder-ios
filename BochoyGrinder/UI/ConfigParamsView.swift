import SwiftUI

/// 配置参数页（M1e 纵切面）：微调 + Dirty 标识 + 打钩保存 + 发送。
struct ConfigParamsView: View {

    @Bindable var model: AppModel
    @State private var showReady = false
    @State private var showFailure = false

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
            .navigationTitle("拿铁 · 拿铁标准")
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
