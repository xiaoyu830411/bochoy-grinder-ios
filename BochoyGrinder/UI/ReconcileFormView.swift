import SwiftUI
import SwiftData

/// 对账补记（原型深色弹层）：选择饮品与配置，参数取配置快照、可编辑（CONTEXT 对账）。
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
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("record.reconcileNew").font(.system(size: 21, weight: .bold)).padding(.top, 10)

                    VStack(spacing: 12) {
                        Picker("record.drink", selection: $drink) {
                            Text("record.select").tag(Drink?.none)
                            ForEach(drinks) { drink in Text(drink.name).tag(Drink?.some(drink)) }
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(15)
                        .cardStyle()
                        .accessibilityIdentifier("record.drink.picker")

                        Picker("record.config", selection: $profile) {
                            Text("record.select").tag(GrindProfile?.none)
                            ForEach(profilesForDrink) { profile in
                                Text(profile.name)
                                    .tag(GrindProfile?.some(profile))
                                    .selectionDisabled(profile.steps.count > 1)
                            }
                        }
                        .pickerStyle(.menu)
                        .disabled(drink == nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(15)
                        .cardStyle()
                        .accessibilityIdentifier("record.config.picker")

                        if profilesForDrink.contains(where: { $0.steps.count > 1 }) {
                            Text("record.multiStepManualHint")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)
                                .accessibilityIdentifier("record.multiStepManualHint")
                        }
                    }

                    VStack(spacing: 4) {
                        Text("params.section").font(.system(size: 17, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                        ReconcileParamRow(title: "params.grind", value: $grind, range: 0...1500)
                        ReconcileParamRow(title: "params.motor", value: $motor, range: 0...1500)
                        ReconcileParamRow(title: "params.feed", value: $feed, range: 0...150)
                    }
                    .disabled(profile == nil)

                    VStack(spacing: 12) {
                        DatePicker("record.startedAt", selection: $startedAt)
                        DatePicker("record.endedAt", selection: $endedAt)
                    }
                    .font(.system(size: 14))
                    .padding(15)
                    .cardStyle()

                    Button("action.save") { save() }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(profile == nil || profile?.steps.count != 1)
                }
                .padding(22)
            }
            .background(Theme.surface.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("action.cancel") { dismiss() } }
            }
            .onChange(of: drink) { _, _ in profile = nil }
            .onChange(of: profile) { _, newProfile in
                guard let newProfile else { return }
                grind = newProfile.grind
                motor = newProfile.motor
                feed = newProfile.feed
            }
        }
        .prototypeSheet()
    }

    private func save() {
        guard let drink, let profile else { return }
        let beanNames = profile.beanIds.compactMap { id in beans.first(where: { $0.id == id })?.name }
        let context = RecordFactory.ConfigContext(
            configId: profile.id, configName: profile.name, drinkName: drink.name,
            bagIds: profile.beanIds, bagNames: beanNames, grinderName: nil,
            referenceDose: profile.dose
        )
        guard let record = RecordFactory.makeManualRecord(
            context: context,
            parameters: GrindParameters(grind: UInt16(grind), motor: UInt16(motor), feed: UInt16(feed)),
            startedAt: startedAt, endedAt: endedAt,
            plannedStepCount: profile.steps.count
        ) else { return }
        self.context.insert(record)
        try? self.context.save()
        dismiss()
    }
}

private struct ReconcileParamRow: View {
    let title: LocalizedStringKey
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack {
            Text(title).font(.system(size: 14)).foregroundStyle(Theme.muted)
            Spacer()
            Button { if value > range.lowerBound { value -= 1 } } label: {
                Image(systemName: "minus").frame(width: 40, height: 40)
            }
            Text("\(value)").font(.system(size: 24, weight: .semibold)).frame(width: 76)
            Button { if value < range.upperBound { value += 1 } } label: {
                Image(systemName: "plus").frame(width: 40, height: 40)
            }
        }
        .foregroundStyle(Theme.accentDark)
    }
}
