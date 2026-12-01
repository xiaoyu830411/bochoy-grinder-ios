import Foundation
import Observation
import GrinderBLE

/// 首次配对是否已在本地处理；只记录向导选择，不代表设备仍已配对。
@Observable
final class FirstPairingOnboardingStore {
    private static let resolvedKey = "firstPairingOnboarding.resolved"
    private let defaults: UserDefaults
    private(set) var isResolved: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isResolved = defaults.bool(forKey: Self.resolvedKey)
    }

    /// UI 测试使用独立套件，避免跳过状态污染其他测试或真实用户设置。
    static func makeDefault() -> FirstPairingOnboardingStore {
        guard CommandLine.arguments.contains("-ui-testing-onboarding") else {
            return FirstPairingOnboardingStore()
        }
        let suiteName = "FirstPairingOnboardingUITests"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return FirstPairingOnboardingStore(defaults: defaults)
    }

    func shouldShow(mode: AppModel.Mode, pairedCount: Int) -> Bool {
        mode == .real && pairedCount == 0 && !isResolved
    }

    func markSkipped() { markResolved() }
    func markCompleted() { markResolved() }

    private func markResolved() {
        isResolved = true
        defaults.set(true, forKey: Self.resolvedKey)
    }
}

/// 每轮前台自动重连独立的提示状态；忽略不写入持久化，下次冷启动或回前台仍可询问。
@MainActor
@Observable
final class ReconnectPromptState {
    private(set) var isDismissed = false

    func shouldShow(
        mode: AppModel.Mode, pendingCount: Int, automaticReconnectTimedOut: Bool = false
    ) -> Bool {
        mode == .real && pendingCount > 0 && automaticReconnectTimedOut && !isDismissed
    }

    func dismiss() { isDismissed = true }
    func reset() { isDismissed = false }
}

/// 首次配对的设备选择与命名草稿；连接动作由 AppModel 提供。
@MainActor
@Observable
final class OnboardingFlowState {
    private static let nameLimit = 20

    private(set) var selectedDeviceID: UUID?
    private(set) var name: String
    private(set) var isPairing = false
    private(set) var showsPairingError = false

    init(defaultName: String = String(localized: "onboarding.defaultName")) {
        name = defaultName
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var canPair: Bool {
        selectedDeviceID != nil && !trimmedName.isEmpty && !isPairing
    }

    func select(_ device: DiscoveredGrinder) {
        selectedDeviceID = device.id
        showsPairingError = false
    }

    func clearSelection() {
        selectedDeviceID = nil
        showsPairingError = false
    }

    func updateName(_ name: String) {
        self.name = String(name.prefix(Self.nameLimit))
    }

    @discardableResult
    func pair(using connect: (UUID, String) async throws -> Void) async -> Bool {
        guard canPair, let selectedDeviceID else { return false }
        isPairing = true
        showsPairingError = false
        defer { isPairing = false }
        do {
            try await connect(selectedDeviceID, trimmedName)
            return true
        } catch {
            showsPairingError = true
            return false
        }
    }
}
