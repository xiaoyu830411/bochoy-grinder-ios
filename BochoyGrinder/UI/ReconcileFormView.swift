import SwiftUI
import SwiftData

/// 对账补记：选择饮品与配置，参数默认取配置快照、可编辑（CONTEXT 对账）。
struct ReconcileFormView: View {

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Drink.sortOrder) private var drinks: [Drink]
    @Query(sort: \GrindProfile.createdAt) private var allProfiles: [GrindProfile]
    @Query private var beans: [Bean]

    @State private var drink: Drink?
    @State private var profile: GrindProfile?
    @State private var grind = 830
    @State private var motor = 1200
    @State private var feed = 88
    @State private var startedAt = Date().addingTimeInterval(-60)
    @State private var endedAt = Date()

    private var profilesForDrink: [GrindProfile] {
        allProfiles.filter { $0.drinkId == drink?.id }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("record.drink", selection: $drink) {
                        Text("record.select").tag(Drink?.none)
                        ForEach(drinks) { drink in
                            Text(drink.name).tag(Drink?.some(drink))
                        }
                    }
                    Picker("record.config", selection: $profile) {
                        Text("record.select").tag(GrindProfile?.none)
                        ForEach(profilesForDrink) { profile in
                            Text(profile.name).tag(GrindProfile?.some(profile))
                        }
                    }
                    .disabled(drink == nil)
                }
                Section("params.section") {
                    Stepper(value: $grind, in: 0...1500) {
                        HStack { Text("params.grind"); Spacer(); Text("\(grind)") }
                    }
                    Stepper(value: $motor, in: 0...1500) {
                        HStack { Text("params.motor"); Spacer(); Text("\(motor)") }
                    }
                    Stepper(value: $feed, in: 0...150) {
                        HStack { Text("params.feed"); Spacer(); Text("\(feed)") }
                    }
                }
                .disabled(profile == nil)
                Section {
                    DatePicker("record.startedAt", selection: $startedAt)
                    DatePicker("record.endedAt", selection: $endedAt)
                }
                Section {
                    Button("action.save") { save() }
                        .disabled(profile == nil)
                }
            }
            .navigationTitle("record.reconcileNew")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("action.cancel") { dismiss() }
                }
            }
            .onChange(of: drink) { _, _ in profile = nil }
            .onChange(of: profile) { _, newProfile in
                guard let newProfile else { return }
                grind = newProfile.grind
                motor = newProfile.motor
                feed = newProfile.feed
            }
        }
    }

    private func save() {
        guard let drink, let profile else { return }
        let beanNames = profile.beanIds.compactMap { id in
            beans.first(where: { $0.id == id })?.name
        }
        let context = RecordFactory.ConfigContext(
            configId: profile.id, configName: profile.name, drinkName: drink.name,
            bagIds: profile.beanIds, bagNames: beanNames, grinderName: nil,
            referenceDose: profile.dose
        )
        let record = RecordFactory.makeManualRecord(
            context: context,
            parameters: GrindParameters(
                grind: UInt16(grind), motor: UInt16(motor), feed: UInt16(feed)
            ),
            startedAt: startedAt, endedAt: endedAt
        )
        self.context.insert(record)
        try? self.context.save()
        dismiss()
    }
}
