import SwiftUI

/// 快捷补录（原型 2×2 现场数据卡）：10 秒无操作自动保存，任何输入重新计时。
/// 现场数据不清待补（DECISIONS §3），未填值保持 nil，不猜值。
struct QuickCaptureView: View {

    @Bindable var record: GrindRecord
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var lastInteraction = Date()
    @State private var remaining = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("capture.title").font(.system(size: 21, weight: .bold))
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").foregroundStyle(Theme.muted)
                }
                .buttonStyle(IconButtonStyle())
            }

            if record.plannedStepCount > 1 {
                HStack(spacing: 8) {
                    SoftBadge(
                        titleKey: record.runStatus == .incomplete ? "record.incomplete" : "record.complete",
                        warm: record.runStatus == .incomplete
                    )
                    Text("record.executedSteps \(record.stepSnapshots.count) \(record.plannedStepCount)")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.muted)
                }
                .accessibilityIdentifier("capture.multiStepStatus")
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                CaptureField(title: "capture.beanWeight", value: $record.beanWeight, unit: "g")
                CaptureField(title: "capture.groundWeight", value: $record.groundWeight, unit: "g")
                CaptureField(title: "capture.temperature", value: $record.temperature, unit: "°C")
                CaptureField(title: "capture.humidity", value: $record.humidity, unit: "%")
            }

            Text("capture.autosave \(remaining)")
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity)

            Button("capture.save") { save() }
                .buttonStyle(PrimaryButtonStyle())
            Button("action.skip") { dismiss() }
                .buttonStyle(SecondaryButtonStyle())
        }
        .padding(22)
        .padding(.top, 10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.surface.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .prototypeSheet()
        .presentationDetents([.medium, .large])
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

    private func save() {
        record.recomputePending()
        try? modelContext.save()
        dismiss()
    }
}

private struct CaptureField: View {
    let title: String
    @Binding var value: Double?
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LocalizedStringKey(title))
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
            HStack(spacing: 4) {
                TextField("—", value: $value, format: .number)
                    .keyboardType(.decimalPad)
                    .font(.system(size: 20, weight: .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(unit).font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            .padding(12)
            .background(Theme.bg, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
        }
    }
}
