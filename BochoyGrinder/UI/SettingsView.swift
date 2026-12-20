import SwiftUI
import SwiftData
import GrinderBLE

/// 设置页（原型深色卡片风）：可折叠设备分组、逐台连接/断开与重命名。
struct SettingsView: View {

    @Bindable var model: AppModel
    @Environment(\.modelContext) private var context
    @Query(sort: \Grinder.createdAt) private var pairedGrinders: [Grinder]
    @State private var expanded = true
    @State private var editing: Grinder?
    @State private var deleting: Grinder?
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
                            ForEach(pairedGrinders) { grinder in
                                grinderRow(grinder, isDefault: grinder.isDefault)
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
                .id(pairedGrinders.map(\.id))
            }
            .background(Theme.bg.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
            .accessibilityIdentifier("screen.settings")
            .navigationBarHidden(true)
            .sheet(isPresented: $showPairing, onDismiss: {
                model.publishDeferredProfileAssociationOffer()
            }) {
                GrinderPairingSheet(model: model)
            }
            .sheet(item: $editing) { grinder in
                GrinderRenameSheet(grinder: grinder) { name in
                    model.renameGrinder(grinder, to: name)
                    editing = nil
                }
            }
            .sheet(item: $deleting) { grinder in
                GrinderDeletionSheet(model: model, grinder: grinder)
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
                    } else {
                        Task { @MainActor in
                            do {
                                try await model.connectGrinder(id: grinder.id)
                            } catch {
                                model.connectionError = model.connectionErrorKey(for: error)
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
                deleting = grinder
            } label: {
                Label("action.deleteGrinder", systemImage: "trash")
            }
            .disabled(!model.canDeleteGrinder(grinder))
            .accessibilityLabel(Text(verbatim: "\(L10n.string("action.delete", language: model.appLanguage))\(grinder.name)"))
            if !isDefault {
                Button {
                    model.setDefaultGrinder(grinder)
                } label: {
                    Label("settings.setDefault", systemImage: "star")
                }
                .tint(Theme.accent)
                .accessibilityLabel(Text(verbatim: "\(L10n.string("settings.setDefault", language: model.appLanguage))\(grinder.name)"))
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

private struct GrinderDeletionSheet: View {
    let model: AppModel
    let grinder: Grinder
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [GrindProfile]
    @Query(sort: \Grinder.createdAt) private var grinders: [Grinder]
    @State private var transferTargetID: UUID?
    @State private var replacementDefaultID: UUID?

    private var remaining: [Grinder] { grinders.filter { $0.id != grinder.id } }
    private var affectedProfiles: [GrindProfile] { profiles.filter { $0.grinderId == grinder.id } }
    private var requiresDefaultReplacement: Bool { grinder.isDefault && remaining.count > 1 }

    var body: some View {
        VStack(spacing: 18) {
            Text("action.deleteGrinder")
                .font(.system(size: 24, weight: .bold))
                .padding(.top, 12)
            Text(grinder.name)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text("grinder.delete.note")
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            if !affectedProfiles.isEmpty {
                Text("grinder.delete.profiles \(affectedProfiles.count)")
                    .font(.system(size: 13, weight: .semibold))
                Picker(selection: $transferTargetID) {
                    Text("grinder.delete.keepUnassigned").tag(UUID?.none)
                    ForEach(remaining) { candidate in
                        Text(candidate.name).tag(UUID?.some(candidate.id))
                    }
                } label: {
                    Text("grinder.delete.transfer")
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("grinder.delete.transfer.picker")
            }
            if requiresDefaultReplacement {
                Picker(selection: $replacementDefaultID) {
                    Text("grinder.delete.selectDefault").tag(UUID?.none)
                    ForEach(remaining) { candidate in
                        Text(candidate.name).tag(UUID?.some(candidate.id))
                    }
                } label: {
                    Text("grinder.delete.newDefault")
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("grinder.delete.default.picker")
            }
            Button("action.deleteGrinder", role: .destructive) {
                let destination = remaining.first { $0.id == transferTargetID }
                let replacement = remaining.first { $0.id == replacementDefaultID }
                dismiss()
                Task { @MainActor in
                    // 先退出确认 Sheet，再更新正在左滑的 List。
                    model.deleteGrinder(
                        grinder, transferProfilesTo: destination, replacementDefault: replacement
                    )
                }
            }
            .disabled(requiresDefaultReplacement && replacementDefaultID == nil)
            .buttonStyle(PrimaryButtonStyle())
            Button("action.cancel", role: .cancel) { dismiss() }
                .buttonStyle(SecondaryButtonStyle())
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.surface.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("grinder.delete.sheet")
        .presentationDetents([.fraction(0.45)])
        .prototypeSheet()
    }
}

private struct GrinderPairingSheet: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var pairingDeviceID: UUID?
    @State private var pairingErrorKey: String?

    private var isPairing: Bool { pairingDeviceID != nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                if model.isScanning {
                    Button("action.stopScan") { model.stopScan() }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(isPairing)
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(Theme.accentDark)
                        Text("settings.scanning")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                    }
                } else {
                    Button("action.scan") { model.startScan() }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(isPairing)
                }

                if let pairingErrorKey {
                    Text(LocalizedStringKey(pairingErrorKey))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.danger)
                        .accessibilityIdentifier("settings.pairing.error")
                }

                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(model.discoveredGrinders) { device in
                            VStack {
                                Button { pair(device) } label: {
                                    HStack {
                                        Image(systemName: "antenna.radiowaves.left.and.right")
                                            .foregroundStyle(Theme.accentDark)
                                        Text(device.name).font(.system(size: 16, weight: .semibold))
                                        Spacer()
                                        if pairingDeviceID == device.id {
                                            ProgressView().controlSize(.small)
                                            Text("state.connecting")
                                                .font(.system(size: 12))
                                                .foregroundStyle(Theme.muted)
                                        } else {
                                            Text("\(device.rssi) dBm")
                                                .font(.system(size: 12))
                                                .foregroundStyle(Theme.muted)
                                        }
                                    }
                                    .padding(16)
                                    .cardStyle()
                                }
                                .disabled(isPairing || model.isConnected(to: device.id) || model.isConnecting(to: device.id))
                                .accessibilityIdentifier("settings.pairing.device.\(device.name)")
                                .accessibilityValue(
                                    pairingDeviceID == device.id
                                        ? L10n.string("state.connecting", language: model.appLanguage) : ""
                                )
                            }
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("settings.pairing.row.\(device.name)")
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
                        .disabled(isPairing)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("settings.pairing.sheet")
            .interactiveDismissDisabled(isPairing)
            .onDisappear { model.stopScan() }
        }
        .prototypeSheet()
    }

    private func pair(_ device: DiscoveredGrinder) {
        guard !isPairing else { return }
        pairingDeviceID = device.id
        pairingErrorKey = nil
        Task { @MainActor in
            do {
                try await model.pairOnboarding(
                    device, name: device.name, deferAssociationOffer: true, reportsGlobalError: false
                )
                pairingDeviceID = nil
                dismiss()
            } catch {
                pairingDeviceID = nil
                if !Task.isCancelled { pairingErrorKey = model.connectionErrorKey(for: error) }
            }
        }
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
