import SwiftUI
import SwiftData

/// 豆子页：列表（已喝完沉底）、喜欢/已喝完标记、左滑删除（需确认）、连续添加。
struct BeansView: View {

    @Environment(\.modelContext) private var context
    @Query(sort: \Bean.createdAt) private var beans: [Bean]
    @State private var form = BeanFormState()
    @State private var deleting: Bean?

    private var store: LibraryStore { LibraryStore(context: context) }

    var body: some View {
        NavigationStack {
            List {
                ForEach(LibraryStore.sortedBeans(beans)) { bean in
                    BeanRow(bean: bean) {
                        store.toggleFavorite(bean)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { deleting = bean } label: {
                            Label("action.delete", systemImage: "trash")
                        }
                        Button { store.toggleFinished(bean) } label: {
                            Label(
                                bean.isFinished ? "action.reactivate" : "action.finish",
                                systemImage: bean.isFinished ? "arrow.uturn.backward" : "checkmark.circle"
                            )
                        }
                        .tint(.orange)
                    }
                }
            }
            .overlay {
                if beans.isEmpty {
                    ContentUnavailableView("beans.empty", systemImage: "leaf")
                }
            }
            .navigationTitle("tab.beans")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { form.isPresented = true } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: Bindable(form).isPresented) {
                BeanFormView(form: form, store: store)
            }
            .alert("beans.delete.title", isPresented: Binding(
                get: { deleting != nil },
                set: { if !$0 { deleting = nil } }
            )) {
                Button("action.delete", role: .destructive) {
                    if let deleting { store.deleteBean(deleting) }
                }
                Button("action.cancel", role: .cancel) {}
            } message: {
                Text("beans.delete.message")
            }
        }
    }
}

private struct BeanRow: View {
    let bean: Bean
    let onToggleFavorite: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color(hex: bean.color))
                .frame(width: 12, height: 12)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(bean.name).font(.body.bold())
                    if bean.isFinished {
                        Text("beans.finished")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                }
                Text(bean.roaster.isEmpty ? String(localized: "beans.noRoaster") : bean.roaster)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: onToggleFavorite) {
                Image(systemName: bean.isFavorite ? "star.fill" : "star")
                    .foregroundStyle(bean.isFavorite ? .yellow : .secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(bean.isFavorite ? "取消喜欢" : "标记喜欢")
        }
        .opacity(bean.isFinished ? 0.55 : 1)
    }
}

private struct BeanFormView: View {
    @Bindable var form: BeanFormState
    let store: LibraryStore

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("beans.name.placeholder", text: $form.draftName)
                    TextField("beans.roaster.placeholder", text: $form.draftRoaster)
                }
                Section {
                    Button("action.save") { form.save(using: store) }
                        .disabled(!form.canSave)
                    Text("beans.continuous.hint")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("beans.new")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("action.done") { form.dismiss() }
                }
            }
        }
    }
}

private extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
