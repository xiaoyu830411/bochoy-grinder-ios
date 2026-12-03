import SwiftUI
import UIKit
import GrinderBLE

/// 首次真实设备配对：逐项对应原型 Onboarding / .pairing-step。
struct OnboardingView: View {
    @Bindable var model: AppModel
    let store: FirstPairingOnboardingStore

    @State private var flow: OnboardingFlowState
    @State private var isScanning = true
    @State private var scanSettlingTask: Task<Void, Never>?
    @FocusState private var nameFocused: Bool

    init(model: AppModel, store: FirstPairingOnboardingStore) {
        self.model = model
        self.store = store
        _flow = State(initialValue: OnboardingFlowState(
            defaultName: L10n.string("onboarding.defaultName", language: model.appLanguage)
        ))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    Text("onboarding.firstSetup")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                    HStack {
                        Button("onboarding.skip") { store.markSkipped() }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.accentDark)
                            .frame(minWidth: 44, minHeight: 44)
                        Spacer()
                        Color.clear.frame(width: 44, height: 44)
                    }
                }
                .frame(minHeight: 48)

                Text("onboarding.bluetooth")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.accentDark)
                    .padding(.bottom, 10)
                Text("onboarding.title")
                    .font(.system(size: 30, weight: .bold))
                    .tracking(-0.9)
                Text("onboarding.subtitle")
                    .font(.system(size: 14))
                    .lineSpacing(9)
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 10)

                HStack(spacing: 12) {
                    scanIcon

                    VStack(alignment: .leading, spacing: 5) {
                        Text(isScanning
                             ? "onboarding.scanning"
                             : "onboarding.found \(model.discoveredGrinders.count)")
                            .font(.system(size: 14, weight: .semibold))
                        Text(isScanning ? "onboarding.scanningHint" : "onboarding.selectHint")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if !isScanning {
                        Button("onboarding.rescan") { rescan() }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.accentDark)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                }
                .frame(minHeight: 48)
                .padding(.top, 28)
                .padding(.bottom, 16)

                VStack(spacing: 12) {
                    ForEach(model.discoveredGrinders) { device in
                        deviceButton(device)
                    }
                }

                if flow.selectedDeviceID != nil {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("onboarding.nameLabel")
                            .font(.system(size: 13, weight: .semibold))
                        TextField("onboarding.namePlaceholder", text: Binding(
                            get: { flow.name },
                            set: { flow.updateName($0) }
                        ))
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 11)
                        .frame(minHeight: 49)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .accessibilityIdentifier("onboarding.name")
                    }
                    .padding(.top, 24)

                    Text("onboarding.nameHint")
                        .font(.system(size: 12))
                        .lineSpacing(6)
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, 2)
                        .padding(.top, 9)
                }

                Button { pair() } label: {
                    HStack(spacing: 8) {
                        PrototypeBluetoothIcon(color: .black, size: 20)
                        Text(flow.isPairing ? "onboarding.connecting" : "onboarding.connectHome")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!flow.canPair)
                .opacity(flow.canPair ? 1 : 0.4)
                .padding(.top, 28)
                .accessibilityIdentifier("onboarding.pair")

                if flow.showsPairingError {
                    Text("onboarding.connectFailed")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.danger)
                        .padding(.top, 10)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 25)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .accessibilityIdentifier("screen.onboarding")
        .interactiveDismissDisabled()
        .task { beginScan() }
        .onDisappear {
            scanSettlingTask?.cancel()
            model.stopScan()
        }
        .onChange(of: flow.selectedDeviceID) { _, selected in
            nameFocused = selected != nil
        }
    }

    @ViewBuilder
    private var scanIcon: some View {
        let icon = PrototypeBluetoothIcon(color: Theme.accentDark, size: 19)
            .frame(width: 40, height: 40)
            .background(Theme.blueSoft, in: RoundedRectangle(cornerRadius: 12))
        if isScanning {
            icon
                .phaseAnimator([false, true]) { content, pulsing in
                    content
                        .opacity(pulsing ? 0.45 : 1)
                        .scaleEffect(pulsing ? 0.94 : 1)
                } animation: { _ in
                    .easeInOut(duration: 0.6)
                }
        } else {
            icon
        }
    }

    private func deviceButton(_ device: DiscoveredGrinder) -> some View {
        let selected = flow.selectedDeviceID == device.id
        let signal = L10n.string(
            device.rssi >= -55 ? "onboarding.signal.strong" : "onboarding.signal.good",
            language: model.appLanguage
        )
        return Button {
            flow.select(device)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(selected ? Theme.accent : Color.oklch(0.72, 0.015, 60), lineWidth: 1.5)
                        .frame(width: 20, height: 20)
                    if selected {
                        Circle().fill(Theme.accent).frame(width: 10, height: 10)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(device.name).font(.system(size: 15, weight: .semibold))
                    Text("onboarding.grinderKind \(signal)")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                PrototypeBluetoothIcon(color: Theme.muted, size: 18)
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 15)
            .frame(maxWidth: .infinity, minHeight: 78)
            .background(selected ? Theme.blueSoft : Theme.surface, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(selected ? Theme.accent : Theme.line, lineWidth: selected ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 15))
        }
        .buttonStyle(.plain)
        .disabled(isScanning || flow.isPairing)
        .opacity(isScanning || flow.isPairing ? 0.5 : 1)
        .accessibilityIdentifier("onboarding.device.\(device.name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func beginScan() {
        isScanning = true
        model.startScan()
        scanSettlingTask?.cancel()
        scanSettlingTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            isScanning = false
        }
    }

    private func rescan() {
        flow.clearSelection()
        model.stopScan()
        beginScan()
    }

    private func pair() {
        nameFocused = false
        Task { @MainActor in
            let succeeded = await flow.pair { id, name in
                guard let device = model.discoveredGrinders.first(where: { $0.id == id }) else {
                    throw TransportError.deviceNotFound
                }
                try await model.pairOnboarding(device, name: name)
            }
            if succeeded {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                store.markCompleted()
            }
        }
    }
}

/// 原型使用 Lucide bluetooth（24 视图框）；SF Symbols 没有同名图标，不能留空替代。
private struct PrototypeBluetoothIcon: View {
    let color: Color
    var size: CGFloat = 20

    var body: some View {
        Canvas { context, canvasSize in
            let scale = min(canvasSize.width, canvasSize.height) / 24
            var path = Path()
            path.move(to: CGPoint(x: 7 * scale, y: 7 * scale))
            path.addLine(to: CGPoint(x: 17 * scale, y: 17 * scale))
            path.addLine(to: CGPoint(x: 12 * scale, y: 22 * scale))
            path.addLine(to: CGPoint(x: 12 * scale, y: 2 * scale))
            path.addLine(to: CGPoint(x: 17 * scale, y: 7 * scale))
            path.addLine(to: CGPoint(x: 7 * scale, y: 17 * scale))
            context.stroke(
                path,
                with: .color(color),
                style: StrokeStyle(lineWidth: 2 * scale, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(width: size, height: size)
        .accessibilityIdentifier("onboarding.bluetoothIcon")
    }
}

#Preview {
    OnboardingView(model: AppModel(), store: FirstPairingOnboardingStore())
}
