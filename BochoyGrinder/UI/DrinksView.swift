import SwiftUI
import SwiftData

/// 饮品首页：饮品列表（显式类型图标）→ 配置列表 → 参数页。
struct DrinksView: View {

    @Bindable var model: AppModel
    @Environment(\.modelContext) private var context
    @Query(sort: \Drink.sortOrder) private var drinks: [Drink]
    @State private var addingDrink = false
    @State private var deleting: Drink?

    private var store: LibraryStore { LibraryStore(context: context) }

    var body: some View {
        NavigationStack {
            List {
                ForEach(drinks) { drink in
                    NavigationLink(value: drink) {
                        Label(drink.name, systemImage: drink.type.iconName)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { deleting = drink } label: {
                            Label("action.delete", systemImage: "trash")
                        }
                    }
                }
            }
            .overlay {
                if drinks.isEmpty {
                    ContentUnavailableView("drinks.empty", systemImage: "cup.and.saucer")
                }
            }
            .navigationTitle("tab.drinks")
            .navigationDestination(for: Drink.self) { drink in
                DrinkDetailView(model: model, drink: drink)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { addingDrink = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $addingDrink) {
                DrinkFormView(store: store)
            }
            .alert("drinks.delete.title", isPresented: Binding(
                get: { deleting != nil },
                set: { if !$0 { deleting = nil } }
            )) {
                Button("action.delete", role: .destructive) {
                    if let deleting { store.deleteDrink(deleting) }
                }
                Button("action.cancel", role: .cancel) {}
            } message: {
                Text("drinks.delete.message")
            }
        }
    }
}

/// 配置列表：属于一款饮品的 0…N 份研磨配置。
private struct DrinkDetailView: View {

    @Bindable var model: AppModel
    let drink: Drink
    @Environment(\.modelContext) private var context
    @Query(sort: \GrindProfile.createdAt) private var allProfiles: [GrindProfile]
    @State private var addingProfile = false

    private var store: LibraryStore { LibraryStore(context: context) }
    private var profiles: [GrindProfile] { allProfiles.filter { $0.drinkId == drink.id } }

    var body: some View {
        List {
            ForEach(profiles) { profile in
                Button {
                    model.selectProfile(profile, drink: drink)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profile.name)
                            Text("\(profile.grind) · \(profile.motor) · \(profile.feed)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.profile.id == profile.id {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        store.deleteProfile(profile)
                    } label: {
                        Label("action.delete", systemImage: "trash")
                    }
                }
            }

            if let selected = profiles.first(where: { $0.id == model.profile.id }) {
                NavigationLink {
                    ConfigParamsView(model: model)
                } label: {
                    Label("profiles.editCurrent", systemImage: "slider.horizontal.3")
                }
            }
        }
        .navigationTitle(drink.name)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { addingProfile = true } label: { Image(systemName: "plus") }
            }
        }
        .sheet(isPresented: $addingProfile) {
            ProfileFormView(store: store, drink: drink)
        }
        .overlay {
            if profiles.isEmpty {
                ContentUnavailableView("profiles.empty", systemImage: "doc.text")
            }
        }
    }
}

private struct DrinkFormView: View {
    let store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var type: DrinkType = .espresso

    var body: some View {
        NavigationStack {
            Form {
                TextField("drinks.name.placeholder", text: $name)
                Picker("drinks.type", selection: $type) {
                    ForEach(DrinkType.allCases, id: \.self) { type in
                        Text(type.displayNameKey).tag(type)
                    }
                }
                Button("action.save") {
                    store.addDrink(
                        name: name.trimmingCharacters(in: .whitespacesAndNewlines), type: type
                    )
                    dismiss()
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .navigationTitle("drinks.new")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("action.cancel") { dismiss() }
                }
            }
        }
    }
}

private struct ProfileFormView: View {
    let store: LibraryStore
    let drink: Drink
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("profiles.name.placeholder", text: $name)
                Button("action.save") {
                    store.addProfile(
                        name: name.trimmingCharacters(in: .whitespacesAndNewlines), to: drink
                    )
                    dismiss()
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .navigationTitle("profiles.new")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("action.cancel") { dismiss() }
                }
            }
        }
    }
}

extension DrinkType {
    var iconName: String {
        switch self {
        case .espresso: "cup.and.saucer"
        case .pourover: "drop"
        case .coldBrew: "snowflake"
        case .other: "mug"
        }
    }

    var displayNameKey: LocalizedStringKey {
        switch self {
        case .espresso: "drink.type.espresso"
        case .pourover: "drink.type.pourover"
        case .coldBrew: "drink.type.coldBrew"
        case .other: "drink.type.other"
        }
    }
}

