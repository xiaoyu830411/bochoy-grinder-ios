import XCTest
import SwiftData
import UIKit
@testable import BochoyGrinder

/// M2c 豆子表单：名称必填、保存即落库，成功后清空草稿并关闭表单。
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

    func test_newForm_usesColorSelectedAtCreation() {
        let form = BeanFormState(colorProvider: { "#123456" })

        XCTAssertEqual(form.draftColor, "#123456")
    }

    func test_save_persistsSelectedDraftColor() throws {
        form.draftName = "瑰夏"
        form.draftColor = "#123456"

        let bean = try XCTUnwrap(form.save(using: store))

        XCTAssertEqual(bean.color, "#123456")
    }

    func test_dismiss_selectsFreshColorForNextNewBean() {
        var colors = ["#4a6fa5", "#a6533f"].makeIterator()
        let form = BeanFormState(colorProvider: { colors.next()! })
        XCTAssertEqual(form.draftColor, "#4a6fa5")

        form.dismiss()

        XCTAssertEqual(form.draftColor, "#a6533f")
    }

    func test_save_selectsFreshColorForNextNewBean() {
        var colors = ["#4a6fa5", "#a6533f"].makeIterator()
        let form = BeanFormState(colorProvider: { colors.next()! })
        form.draftName = "瑰夏"
        XCTAssertEqual(form.draftColor, "#4a6fa5")

        _ = form.save(using: store)

        XCTAssertEqual(form.draftColor, "#a6533f")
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

    func test_save_clearsDraftAndClosesSheet() {
        form.isPresented = true
        form.draftName = "瑰夏"
        form.draftRoaster = "某烘焙商"
        _ = form.save(using: store)

        XCTAssertEqual(form.draftName, "")
        XCTAssertEqual(form.draftRoaster, "")
        XCTAssertFalse(form.isPresented, "保存成功后关闭表单并返回豆子列表")
    }

    func test_save_withPhoto_persistsLocalPhoto() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        form.draftName = "瑰夏"
        form.draftPhotoData = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }.pngData()

        let bean = try XCTUnwrap(form.save(using: store, photoDirectory: directory))

        let path = try XCTUnwrap(bean.photoPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent(path).path))
    }

    func test_save_clearsPhotoDraft() throws {
        form.draftName = "瑰夏"
        form.draftPhotoData = Data([0x01])

        _ = form.save(using: store)

        XCTAssertNil(form.draftPhotoData)
    }

    func test_dismiss_clearsPhotoDraft() {
        form.draftPhotoData = Data([0x01])

        form.dismiss()

        XCTAssertNil(form.draftPhotoData)
    }

    func test_dismiss_resetsDraftAndCloses() {
        form.isPresented = true
        form.draftName = "未完成的输入"
        form.dismiss()
        XCTAssertFalse(form.isPresented)
        XCTAssertEqual(form.draftName, "")
    }
}
