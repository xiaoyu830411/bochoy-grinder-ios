import Foundation

/// M2c 豆子新建表单状态：保存即落库、清空草稿并关闭表单。
@MainActor
@Observable
final class BeanFormState {

    var draftName = ""
    var draftRoaster = ""
    var draftPhotoData: Data?
    var isPresented = false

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
            roaster: draftRoaster.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        if let draftPhotoData {
            store.updateBeanPhoto(bean, data: draftPhotoData, in: photoDirectory)
        }
        draftName = ""
        draftRoaster = ""
        draftPhotoData = nil
        isPresented = false
        return bean
    }

    func dismiss() {
        isPresented = false
        draftName = ""
        draftRoaster = ""
        draftPhotoData = nil
    }
}
