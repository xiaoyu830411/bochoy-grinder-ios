import SwiftUI
import SwiftData

/// 记录详情（原型自定义页）：只读快照、可编辑现场数据、评分与保存/删除。
struct RecordDetailView: View {

    @Bindable var record: GrindRecord
    @Query private var allRecords: [GrindRecord]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false

    var body: some View {
        VStack(spacing: 0) {
            PrototypeTopBar("record.detail", trailing: AnyView(
                Button { confirmingDelete = true } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(Theme.danger)
                        .font(.system(size: 17))
                }
                .buttonStyle(IconButtonStyle())
                .accessibilityLabel("action.delete")
            ))
            .padding(.horizontal, 22)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text(record.startedAt, format: .dateTime.month().day().hour().minute())
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.muted)
                            Spacer()
                            if RecordCurrency.currentIDs(in: allRecords).contains(record.id) {
                                SoftBadge(titleKey: "record.current")
                            }
                        }
                        Text(record.drinkName ?? String(localized: "record.reconcile"))
                            .font(.system(size: 28, weight: .bold))
                        if !record.bagNames.isEmpty {
                            Text(record.bagNames.joined(separator: " · "))
                                .font(.system(size: 15))
                        }
                        Text([record.configName, record.grinderName].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.muted)
                        if record.manuallyStopped {
                            Label("record.manualStop", systemImage: "hand.raised")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)
                        }
                    }

                    if let grind = record.grind, let motor = record.motor, let feed = record.feed {
                        VStack(spacing: 0) {
                            HStack(spacing: 0) {
                                SnapshotParam(id: "record.grind.value", title: "params.grind", value: "\(grind)")
                                SnapshotSeparator()
                                SnapshotParam(id: "record.motor.value", title: "params.motor", value: "\(motor)")
                                SnapshotSeparator()
                                SnapshotParam(id: "record.feed.value", title: "params.feed", value: "\(feed)")
                            }
                            .padding(.vertical, 17)
                            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                            .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }

                            if let countdown = record.localCountdownSeconds {
                                HStack {
                                    Label("session.countdown", systemImage: "timer")
                                    Spacer()
                                    HStack(spacing: 4) {
                                        Text(verbatim: countdown.formatted(.number.precision(.fractionLength(0...1))))
                                            .monospacedDigit()
                                            .accessibilityIdentifier("record.countdown.value")
                                        Text("unit.second.short")
                                    }
                                }
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.muted)
                                .padding(.vertical, 13)
                            }
                        }
                    }

                    RecordSection(title: "capture.section", subtitle: "capture.editable") {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                            NumberField(title: "capture.beanWeight", value: $record.beanWeight, unit: "g")
                            NumberField(title: "capture.groundWeight", value: $record.groundWeight, unit: "g")
                            NumberField(title: "capture.temperature", value: $record.temperature, unit: "°C")
                            NumberField(title: "capture.humidity", value: $record.humidity, unit: "%")
                        }
                    }

                    RecordSection(title: "record.after", subtitle: "record.after.hint") {
                        VStack(alignment: .leading, spacing: 17) {
                            HStack(spacing: 9) {
                                ForEach(1...5, id: \.self) { star in
                                    Button { record.rating = star } label: {
                                        Image(systemName: star <= (record.rating ?? 0) ? "star.fill" : "star")
                                            .font(.system(size: 28))
                                            .foregroundStyle(star <= (record.rating ?? 0) ? Theme.star : Theme.muted)
                                            .frame(width: 38, height: 38)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("record.rating.\(star)")
                                }
                                if let rating = record.rating {
                                    Text("\(rating).0")
                                        .font(.system(size: 24, weight: .bold))
                                        .padding(.leading, 6)
                                }
                            }
                            HStack(spacing: 12) {
                                NumberField(title: "record.liquidWeight", value: $record.liquidWeight, unit: "g")
                                NumberField(title: "record.brewTime", value: $record.brewTime, unit: "s")
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                Text("record.notes")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.muted)
                                TextEditor(text: Binding(
                                    get: { record.notes ?? "" },
                                    set: { record.notes = $0.isEmpty ? nil : $0 }
                                ))
                                .frame(minHeight: 100)
                                .padding(10)
                                .scrollContentBackground(.hidden)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
                            }
                        }
                    }

                    Button("record.save") {
                        record.recomputePending()
                        try? record.modelContext?.save()
                        let listRecord = context.model(for: record.persistentModelID) as? GrindRecord
                        if let listRecord, listRecord !== record {
                            listRecord.beanWeight = record.beanWeight
                            listRecord.groundWeight = record.groundWeight
                            listRecord.temperature = record.temperature
                            listRecord.humidity = record.humidity
                            listRecord.liquidWeight = record.liquidWeight
                            listRecord.brewTime = record.brewTime
                            listRecord.rating = record.rating
                            listRecord.notes = record.notes
                            listRecord.recomputePending()
                        }
                        try? context.save()
                        dismiss()
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 30)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .hidesPrototypeBottomNav()
        .navigationBarHidden(true)
        .sheet(isPresented: $confirmingDelete) {
            PrototypeConfirmationSheet(
                title: "record.delete.title", message: "record.delete.message", confirmation: "action.delete"
            ) {
                LibraryStore(context: context).deleteRecord(record)
                dismiss()
            }
        }
    }
}

private struct SnapshotSeparator: View {
    var body: some View {
        Rectangle()
            .fill(Theme.line)
            .frame(width: 1, height: 44)
            .accessibilityElement()
            .accessibilityIdentifier("record.param.separator")
    }
}

private struct SnapshotParam: View {
    let id: String
    let title: LocalizedStringKey
    let value: String

    var body: some View {
        VStack(spacing: 5) {
            Text(title).font(.system(size: 11)).foregroundStyle(Theme.muted)
            Text(value)
                .font(.system(size: 25, weight: .bold))
                .monospacedDigit()
                .accessibilityIdentifier(id)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct RecordSection<Content: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 17, weight: .semibold))
                Spacer()
                Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            content
        }
    }
}

/// 可选数值输入：留空 = nil（不预填、不猜值）。
private struct NumberField: View {
    let title: LocalizedStringKey
    @Binding var value: Double?
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
            HStack(spacing: 4) {
                TextField("", value: $value, format: .number)
                    .keyboardType(.decimalPad)
                    .font(.system(size: 18, weight: .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(unit)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 46)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
