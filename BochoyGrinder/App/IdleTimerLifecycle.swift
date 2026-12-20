import SwiftUI

@MainActor
struct IdleTimerLifecycle {
    private let setIdleTimerDisabled: (Bool) -> Void

    init(setIdleTimerDisabled: @escaping (Bool) -> Void) {
        self.setIdleTimerDisabled = setIdleTimerDisabled
    }

    func update(scenePhase: ScenePhase) {
        if scenePhase == .active {
            setIdleTimerDisabled(true)
        } else {
            setIdleTimerDisabled(false)
        }
    }
}
