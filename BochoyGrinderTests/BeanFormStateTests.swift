import XCTest
import SwiftData
@testable import BochoyGrinder

/// M2c 豆子表单：名称必填、保存即落库、连续添加（保存后清空表单、弹层保持打开）。
@MainActor
final class BeanFormStateTests: XCTestCase {

    private var container: ModelContainer!
    private var store: LibraryStore!
    private var form: BeanFormState!

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self, Bean.self, Grinder.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        store = LibraryStore(context: ModelContext(container))
        form = BeanFormState()
    }

    func test_blankName_cannotSave() {
        form.draftName = ""
        XCTAssertFalse(form.canSave)
        form.draftName = "   "
        XCTAssertFalse(form.canSave, "纯空白不算名称")
    }

    func test_save_trimsNameAndRoaster() throws {
        form.draftName = "  耶加雪菲  "
        form.draftRoaster = " 治光师 "
        let bean = try XCTUnwrap(form.save(using: store))
        XCTAssertEqual(bean.name, "耶加雪菲")
        XCTAssertEqual(bean.roaster, "治光师")
        XCTAssertEqual(try store.context.fetchCount(FetchDescriptor<Bean>()), 1)
    }

    func test_save_cannotSaveWhenNameBlank_returnsNil() {
        form.draftName = "  "
        XCTAssertNil(form.save(using: store))
    }

    func test_save_clearsDraftAndKeepsSheetOpen_forContinuousAdding() {
        form.isPresented = true
        form.draftName = "瑰夏"
        form.draftRoaster = "某烘焙商"
        _ = form.save(using: store)

        XCTAssertEqual(form.draftName, "", "保存后清空表单（DECISIONS §3 连续添加）")
        XCTAssertEqual(form.draftRoaster, "")
        XCTAssertTrue(form.isPresented, "弹层保持打开，可继续添加下一款")
    }

    func test_dismiss_resetsDraftAndCloses() {
        form.isPresented = true
        form.draftName = "未完成的输入"
        form.dismiss()
        XCTAssertFalse(form.isPresented)
        XCTAssertEqual(form.draftName, "")
    }
}
