import SwiftUI

/// 快捷补录（DECISIONS.md §3）：10 秒无操作自动保存，任何输入重新计时；现场数据不清待补。
struct QuickCaptureView: View {

    @Bindable var record: GrindRecord
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var lastInteraction = Date()
    @State private var remaining = 10

    var body: some View {
        NavigationStack {
            Form {
                Section("capture.section") {
                    CaptureField(title: "capture.beanWeight", value: $record.beanWeight)
                    CaptureField(title: "capture.groundWeight", value: $record.groundWeight)
                    CaptureField(title: "capture.temperature", value: $record.temperature)
                    CaptureField(title: "capture.humidity", value: $record.humidity)
                }
                Section {
                    Text("capture.autosave \(remaining)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("capture.title")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("action.save") { save() }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("action.skip") { dismiss() }
                }
            }
            .onTapGesture { lastInteraction = Date() }
            .onChange(of: record.beanWeight) { lastInteraction = Date() }
            .onChange(of: record.groundWeight) { lastInteraction = Date() }
            .onChange(of: record.temperature) { lastInteraction = Date() }
            .onChange(of: record.humidity) { lastInteraction = Date() }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    let elapsed = Int(Date().timeIntervalSince(lastInteraction))
                    remaining = max(10 - elapsed, 0)
                    if elapsed >= 10 {
                        save()
                        return
                    }
                }
            }
        }
    }

    private func save() {
        record.recomputePending() // 现场数据不影响待补（DECISIONS §3）
        try? modelContext.save()
        dismiss()
    }
}

private struct CaptureField: View {
    let title: String
    @Binding var value: Double?

    var body: some View {
        HStack {
            Text(LocalizedStringKey(title))
            Spacer()
            TextField("—", value: $value, format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 100)
        }
    }
}
