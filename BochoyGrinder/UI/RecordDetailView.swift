import SwiftUI
import SwiftData

/// 记录详情：快照只读（ADR 0006），补录区可编辑；保存后按规则重算待补状态。
struct RecordDetailView: View {

    @Bindable var record: GrindRecord
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("record.snapshot") {
                if let drinkName = record.drinkName { LabeledContent("record.drink", value: drinkName) }
                if let configName = record.configName { LabeledContent("record.config", value: configName) }
                if !record.bagNames.isEmpty {
                    LabeledContent("record.beans", value: record.bagNames.joined(separator: " / "))
                }
                if let grinderName = record.grinderName {
                    LabeledContent("record.grinder", value: grinderName)
                }
                LabeledContent("record.startedAt", value: record.startedAt.formatted(date: .abbreviated, time: .shortened))
                if let grind = record.grind, let motor = record.motor, let feed = record.feed {
                    LabeledContent("params.section", value: "\(grind) / \(motor) / \(feed)")
                }
                if record.manuallyStopped {
                    Label("record.manualStop", systemImage: "hand.raised")
                        .foregroundStyle(.secondary)
                }
            }

            Section("capture.section") {
                NumberField(title: "capture.beanWeight", value: $record.beanWeight, unit: "g")
                NumberField(title: "capture.groundWeight", value: $record.groundWeight, unit: "g")
                NumberField(title: "capture.temperature", value: $record.temperature, unit: "°C")
                NumberField(title: "capture.humidity", value: $record.humidity, unit: "%")
            }

            Section("record.annotation") {
                Picker("record.rating", selection: $record.rating) {
                    Text("record.unrated").tag(Int?.none)
                    ForEach(1...5, id: \.self) { star in
                        Text(String(repeating: "★", count: star)).tag(Int?.some(star))
                    }
                }
                NumberField(title: "record.liquidWeight", value: $record.liquidWeight, unit: "g")
                NumberField(title: "record.brewTime", value: $record.brewTime, unit: "s")
                TextField("record.notes", text: Binding(
                    get: { record.notes ?? "" },
                    set: { record.notes = $0.isEmpty ? nil : $0 }
                ), axis: .vertical)
                .lineLimit(3...6)
            }

            Section {
                Button("action.save") {
                    record.recomputePending()
                    try? context.save()
                    dismiss()
                }
            }
        }
        .navigationTitle("record.detail")
    }
}

/// 可选数值输入行：留空 = nil（不预填、不猜值）。
private struct NumberField: View {
    let title: LocalizedStringKey
    @Binding var value: Double?
    let unit: String

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("", value: $value, format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
            Text(unit).foregroundStyle(.secondary)
        }
    }
}
