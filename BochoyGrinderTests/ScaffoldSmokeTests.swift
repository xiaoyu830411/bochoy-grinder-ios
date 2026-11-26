import XCTest
@testable import BochoyGrinder

/// M0 工程连通性冒烟测试：验证 App target 可编译、可实例化根视图。
/// 真实单元测试从 M1 的业务模型开始（TDD 红绿规则）。
final class ScaffoldSmokeTests: XCTestCase {

    @MainActor
    func test_rootTabView_instantiates() {
        _ = RootTabView(model: AppModel())
    }
}
