import SwiftUI

@main
struct BochoyGrinderApp: App {

    @State private var model: AppModel? = nil
    @State private var languagePreferences = LanguagePreferenceStore.makeDefault()
    @State private var safety = SafetyUseAcknowledgmentStore.makeDefault()

    private var safetyMode: AppModel.Mode {
        CommandLine.arguments.contains("-ui-testing-safety") ? .real : .default
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if safety.shouldShow(mode: safetyMode) {
                    SafetyUseView(store: safety)
                } else if let model {
                    RootTabView(model: model)
                        .modelContainer(model.container)
                } else {
                    Theme.bg.ignoresSafeArea()
                        .task {
                            // 安全确认前不创建 AppModel，避免初始化 CoreBluetooth 触发系统授权。
                            model = AppModel(languagePreferences: languagePreferences)
                        }
                }
            }
            .environment(\.locale, languagePreferences.appLanguage.locale ?? .current)
            .environment(\.appLanguage, languagePreferences.appLanguage)
        }
    }
}
