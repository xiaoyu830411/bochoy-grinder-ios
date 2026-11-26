import Foundation

/// M2c 豆子新建表单状态：支撑「连续添加」（保存后清空表单、弹层保持打开）。
@MainActor
@Observable
final class BeanFormState {

    var draftName = ""
    var draftRoaster = ""
    var isPresented = false

    var canSave: Bool {
        !draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @discardableResult
    func save(using store: LibraryStore) -> Bean? {
        guard canSave else { return nil }
        let bean = store.addBean(
            name: draftName.trimmingCharacters(in: .whitespacesAndNewlines),
            roaster: draftRoaster.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        draftName = ""
        draftRoaster = ""
        return bean
    }

    func dismiss() {
        isPresented = false
        draftName = ""
        draftRoaster = ""
    }
}
