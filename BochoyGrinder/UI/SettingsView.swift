import SwiftUI
import SwiftData

/// 设置页：磨豆机连接。
/// 演示模式一键连接内置假设备；真实模式扫描 CRYSTAL- 前缀设备并选择连接。
struct SettingsView: View {

    @Bindable var model: AppModel
    @Environment(\.modelContext) private var context
    @Query(sort: \Grinder.createdAt) private var pairedGrinders: [Grinder]

    var body: some View {
        NavigationStack {
            Form {
                Section("settings.grinders") {
                    HStack {
                        Label(model.grinderName.isEmpty ? "—" : model.grinderName, systemImage: "gearshape.2")
                        Spacer()
                        Text(model.coordinator.isConnected ? "state.connected" : "state.notConnected")
                            .foregroundStyle(model.coordinator.isConnected ? .green : .secondary)
                            .font(.subheadline)
                    }
                    if model.mode == .demo {
                        Button("action.connect") {
                            model.connectGrinder()
                        }
                        .disabled(model.coordinator.isConnected)
                    } else {
                        Button(model.isScanning ? "action.stopScan" : "action.scan") {
                            if model.isScanning { model.stopScan() } else { model.startScan() }
                        }
                        .disabled(model.coordinator.isConnected)
                        if model.isScanning {
                            HStack {
                                ProgressView()
                                    .controlSize(.small)
                                Text("settings.scanning")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        ForEach(model.discoveredGrinders) { device in
                            Button {
                                model.connect(to: device)
                            } label: {
                                HStack {
                                    Label(device.name, systemImage: "antenna.radiowaves.left.and.right")
                                    Spacer()
                                    Text("\(device.rssi) dBm")
                                        .foregroundStyle(.secondary)
                                        .font(.footnote)
                                }
                            }
                            .disabled(model.coordinator.isConnected)
                        }
                    }
                }
                if !pairedGrinders.isEmpty {
                    Section("settings.paired") {
                        ForEach(pairedGrinders) { grinder in
                            Label(grinder.name, systemImage: "checkmark.seal")
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        LibraryStore(context: context).deleteGrinder(grinder)
                                    } label: {
                                        Label("action.unbind", systemImage: "link.badge.plus")
                                    }
                                }
                        }
                    }
                }
            }
            .navigationTitle("tab.settings")
            .alert("error.title", isPresented: Binding(
                get: { model.connectionError != nil },
                set: { if !$0 { model.connectionError = nil } }
            )) {
                Button("action.ok", role: .cancel) {}
            } message: {
                Text(LocalizedStringKey(model.connectionError ?? ""))
            }
        }
    }
}
