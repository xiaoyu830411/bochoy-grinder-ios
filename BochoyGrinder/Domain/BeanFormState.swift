import Foundation

/// M2c 豆子新建表单状态：新增时选色，保存即落库；结束后为下一次新增重置草稿和颜色。
@MainActor
@Observable
final class BeanFormState {

    private let colorProvider: () -> String
    var draftColor: String
    var draftName = ""
    var draftRoaster = ""
    var draftPhotoData: Data?
    var isPresented = false

    init(colorProvider: @escaping () -> String = { LibraryStore.randomBeanColor() }) {
        self.colorProvider = colorProvider
        draftColor = colorProvider()
    }

    var canSave: Bool {
        !draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @discardableResult
    func save(
        using store: LibraryStore,
        photoDirectory: URL = BeanPhotoStore.defaultDirectory
    ) -> Bean? {
        guard canSave else { return nil }
        let bean = store.addBean(
            name: draftName.trimmingCharacters(in: .whitespacesAndNewlines),
            roaster: draftRoaster.trimmingCharacters(in: .whitespacesAndNewlines),
            color: draftColor
        )
        if let draftPhotoData {
            store.updateBeanPhoto(bean, data: draftPhotoData, in: photoDirectory)
        }
        draftName = ""
        draftRoaster = ""
        draftPhotoData = nil
        draftColor = colorProvider()
        isPresented = false
        return bean
    }

    func dismiss() {
        isPresented = false
        draftName = ""
        draftRoaster = ""
        draftPhotoData = nil
        draftColor = colorProvider()
    }
}
