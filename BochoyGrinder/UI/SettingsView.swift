import SwiftUI
import SwiftData

/// 设置页（原型深色卡片风）：可折叠设备分组、逐台连接/断开与重命名。
struct SettingsView: View {

    @Bindable var model: AppModel
    @Environment(\.modelContext) private var context
    @Query(sort: \Grinder.createdAt) private var pairedGrinders: [Grinder]
    @State private var expanded = true
    @State private var editing: Grinder?
    @State private var showPairing = false
    @State private var diagnosticExport: DiagnosticExport?
    @State private var showSafety = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                LargeTitle("tab.settings", subtitle: "settings.hint")
                    .padding(.horizontal, 22)

                List {
                    Section {
                        if expanded {
                            ForEach(Array(pairedGrinders.enumerated()), id: \.element.id) { index, grinder in
                                grinderRow(grinder, isDefault: index == 0)
                            }
                            Button { showPairing = true } label: {
                                Label("settings.pairGrinder", systemImage: "bluetooth")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.accentDark)
                                    .frame(minHeight: 48)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Theme.bg)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 5, leading: 22, bottom: 0, trailing: 22))
                        }
                    } header: {
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
                        } label: {
                            HStack(spacing: 10) {
                                Text("settings.pairedCount \(pairedGrinders.count)")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Theme.muted)
                                Spacer()
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 19))
                                    .rotationEffect(expanded ? .degrees(180) : .zero)
                                    .foregroundStyle(Theme.muted)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings.grinders.toggle")
                        .accessibilityValue(expanded ? "1" : "0")
                        .textCase(nil)
                    }

                    Section {
                        Toggle(isOn: Binding(
                            get: { model.controlPreferences.isAppControlDisabled },
                            set: { model.controlPreferences.isAppControlDisabled = $0 }
                        )) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("settings.appControlDisabled")
                                    .font(.system(size: 14, weight: .semibold))
                                Text("settings.appControlDisabled.hint")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                        .tint(Theme.accent)
                        .accessibilityIdentifier("settings.appControl.toggle")
                        .listRowBackground(Theme.bg)
                        .listRowSeparatorTint(Theme.line)
                        .listRowInsets(EdgeInsets(top: 8, leading: 22, bottom: 8, trailing: 22))
                    } header: {
                        Text("settings.control")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.muted)
                            .textCase(nil)
                    }

                    Section {
                        Toggle(isOn: Binding(
                            get: { model.controlPreferences.isRecordingEnabled },
                            set: { model.controlPreferences.isRecordingEnabled = $0 }
                        )) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("settings.recordNewGrinds")
                                    .font(.system(size: 14, weight: .semibold))
                                Text("settings.recordNewGrinds.hint")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                        .tint(Theme.accent)
                        .accessibilityIdentifier("settings.recording.toggle")
                        .listRowBackground(Theme.bg)
                        .listRowSeparatorTint(Theme.line)
                        .listRowInsets(EdgeInsets(top: 8, leading: 22, bottom: 8, trailing: 22))
                    } header: {
                        Text("settings.records")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.muted)
                            .textCase(nil)
                    }

                    Section {
                        Picker("settings.language", selection: Binding(
                            get: { model.appLanguage },
                            set: { model.appLanguage = $0 }
                        )) {
                            Text("settings.language.system").tag(AppLanguage.system)
                            Text("settings.language.zhHans").tag(AppLanguage.zhHans)
                            Text("settings.language.en").tag(AppLanguage.en)
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("settings.language.picker")
                        .listRowBackground(Theme.bg)
                        .listRowSeparatorTint(Theme.line)
                        .listRowInsets(EdgeInsets(top: 8, leading: 22, bottom: 8, trailing: 22))
                    }

                    Section {
                        Button { showSafety = true } label: {
                            Label("settings.safety", systemImage: "exclamationmark.shield")
                                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        }
                        .accessibilityIdentifier("settings.safety")
                        .listRowBackground(Theme.bg)
                        .listRowSeparatorTint(Theme.line)
                        .listRowInsets(EdgeInsets(top: 0, leading: 22, bottom: 0, trailing: 22))
                    }

                    Section {
                        Button {
                            Task {
                                let text = await model.exportDiagnostics()
                                diagnosticExport = DiagnosticExport(text: text)
                            }
                        } label: {
                            Label("diagnostics.export", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
                        }
                        .accessibilityIdentifier("diagnostics.export")
                        .listRowBackground(Theme.bg)
                        .listRowSeparatorTint(Theme.line)
                        .listRowInsets(EdgeInsets(top: 0, leading: 22, bottom: 0, trailing: 22))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .background(Theme.bg.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
            .accessibilityIdentifier("screen.settings")
            .navigationBarHidden(true)
            .sheet(isPresented: $showPairing) {
                GrinderPairingSheet(model: model)
            }
            .sheet(item: $editing) { grinder in
                GrinderRenameSheet(grinder: grinder) { name in
                    model.renameGrinder(grinder, to: name)
                    editing = nil
                }
            }
            .sheet(isPresented: $showSafety) {
                NavigationStack {
                    SafetyUseContentView()
                        .navigationTitle("safety.title")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("action.done") { showSafety = false }
                            }
                        }
                        .background(Theme.bg.ignoresSafeArea())
                        .foregroundStyle(Theme.ink)
                }
            }
            .sheet(item: $diagnosticExport) { export in
                NavigationStack {
                    VStack(spacing: 18) {
                        Text("diagnostics.description")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.muted)
                        ShareLink(item: export.text) {
                            Label("diagnostics.share", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("diagnostics.share")
                        Spacer()
                    }
                    .padding(22)
                    .background(Theme.bg.ignoresSafeArea())
                    .foregroundStyle(Theme.ink)
                }
                .presentationDetents([.medium])
            }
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

    private func grinderRow(_ grinder: Grinder, isDefault: Bool) -> some View {
        let connected = model.isConnected(to: grinder.id)
        let connecting = model.isConnecting(to: grinder.id)
        let usesPrimaryDemo = model.mode == .demo && pairedGrinders.count == 1
            && pairedGrinders.first?.id == grinder.id
        return HStack(spacing: 13) {
            Image(systemName: "gearshape.2")
                .font(.system(size: 21))
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(grinder.name).font(.system(size: 15, weight: .semibold))
                Text(connecting ? "state.connecting" : connected ? "state.connected" : "state.notConnected")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isDefault { SoftBadge(titleKey: "settings.default") }
            if connecting {
                Button("state.connecting") {}
                    .font(.system(size: 13, weight: .semibold))
                    .frame(minWidth: 60, minHeight: 44)
                    .disabled(true)
            } else {
                Button(connected ? "action.disconnect" : "action.retry") {
                    if connected {
                        model.disconnectGrinder(id: grinder.id)
                    } else if usesPrimaryDemo {
                        model.connectGrinder()
                    } else {
                        Task { @MainActor in
                            do {
                                try await model.connectGrinder(id: grinder.id)
                            } catch {
                                model.connectionError = "error.connect"
                            }
                        }
                    }
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(connected ? Theme.muted : Theme.accentDark)
                .frame(minWidth: 60, minHeight: 44)
                .buttonStyle(.plain)
            }
        }
        .frame(minHeight: 68)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
        .listRowBackground(Theme.bg)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 0, leading: 22, bottom: 0, trailing: 22))
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                model.unpairGrinder(grinder)
            } label: {
                Label("action.unbind", systemImage: "link.badge.plus")
            }
            Button {
                editing = grinder
            } label: {
                Label("action.edit", systemImage: "pencil")
            }
            .tint(Theme.accentDark)
            .accessibilityLabel(Text(verbatim: "\(L10n.string("action.edit", language: model.appLanguage))\(grinder.name)"))
        }
    }
}

private struct GrinderPairingSheet: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                if model.isScanning {
                    Button("action.stopScan") { model.stopScan() }
                        .buttonStyle(SecondaryButtonStyle())
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(Theme.accentDark)
                        Text("settings.scanning")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                    }
                } else {
                    Button("action.scan") { model.startScan() }
                        .buttonStyle(PrimaryButtonStyle())
                }

                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(model.discoveredGrinders) { device in
                            Button {
                                model.connect(to: device)
                                dismiss()
                            } label: {
                                HStack {
                                    Image(systemName: "antenna.radiowaves.left.and.right")
                                        .foregroundStyle(Theme.accentDark)
                                    Text(device.name).font(.system(size: 16, weight: .semibold))
                                    Spacer()
                                    Text("\(device.rssi) dBm")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.muted)
                                }
                                .padding(16)
                                .cardStyle()
                            }
                            .disabled(model.isConnected(to: device.id) || model.isConnecting(to: device.id))
                        }
                    }
                }
            }
            .padding(22)
            .background(Theme.surface.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
            .navigationTitle("settings.pairGrinder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("action.done") { dismiss() }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("settings.pairing.sheet")
            .onDisappear { model.stopScan() }
        }
        .prototypeSheet()
    }
}

private struct DiagnosticExport: Identifiable {
    let id = UUID()
    let text: String
}

private struct GrinderRenameSheet: View {
    let grinder: Grinder
    let save: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String

    init(grinder: Grinder, save: @escaping (String) -> Void) {
        self.grinder = grinder
        self.save = save
        _name = State(initialValue: grinder.name)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Text("grinder.edit").font(.system(size: 21, weight: .bold)).padding(.top, 12)
                VStack(alignment: .leading, spacing: 7) {
                    Text("grinder.name.field").font(.system(size: 13, weight: .semibold))
                    TextField("grinder.name.field", text: $name)
                        .font(.system(size: 16))
                        .padding(15)
                        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 13))
                        .overlay(RoundedRectangle(cornerRadius: 13).stroke(Theme.line))
                        .onChange(of: name) { _, value in name = String(value.prefix(20)) }
                }
                Button("grinder.save") {
                    save(name.trimmingCharacters(in: .whitespacesAndNewlines))
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer()
            }
            .padding(22)
            .background(Theme.surface.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
        }
        .prototypeSheet()
    }
}
