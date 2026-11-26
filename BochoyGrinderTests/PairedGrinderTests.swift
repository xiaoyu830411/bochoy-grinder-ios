import XCTest
import SwiftData
@testable import BochoyGrinder

/// M2c 配对登记：连接成功登记的磨豆机去重保存，供设置页管理与解绑。
@MainActor
final class PairedGrinderTests: XCTestCase {

    private var model: AppModel!

    override func setUpWithError() throws {
        let container = try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self, Bean.self, Grinder.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        model = AppModel(mode: .demo, container: container)
    }

    func test_registerPairedGrinder_insertsOnce() throws {
        let id = UUID()
        model.registerPairedGrinder(id: id, name: "吧台磨")
        model.registerPairedGrinder(id: id, name: "吧台磨")

        let grinders = try model.context.fetch(FetchDescriptor<Grinder>())
        XCTAssertEqual(grinders.count, 1, "同一系统标识只登记一次")
        XCTAssertEqual(grinders.first?.name, "吧台磨")
    }

    func test_registerPairedGrinder_distinctDevicesBothKept() throws {
        model.registerPairedGrinder(id: UUID(), name: "吧台磨")
        model.registerPairedGrinder(id: UUID(), name: "手冲磨")

        XCTAssertEqual(try model.context.fetchCount(FetchDescriptor<Grinder>()), 2)
    }
}
