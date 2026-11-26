import SwiftUI
import SwiftData

/// 记录列表（M1e 纵切面）：自动建档的研磨记录，含待补/手动停止/物理按钮标记。
struct RecordsView: View {

    @Query(sort: \GrindRecord.startedAt, order: .reverse)
    private var records: [GrindRecord]
    @State private var showReconcile = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(records, id: \.id) { record in
                    NavigationLink {
                        RecordDetailView(record: record)
                    } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(record.configName ?? String(localized: "record.reconcile"))
                                .font(.headline)
                            Spacer()
                            Text(record.startedAt, format: .dateTime.hour().minute().second())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let grind = record.grind, let motor = record.motor, let feed = record.feed {
                            Text("\(grind) / \(motor) / \(feed)")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 8) {
                            if record.pending {
                                Label("record.pending", systemImage: "circle.dotted")
                                    .foregroundStyle(.orange)
                            }
                            if record.manuallyStopped {
                                Label("record.manualStop", systemImage: "hand.raised")
                            }
                            if record.origin == .physicalSession {
                                Label("record.physical", systemImage: "button.programmable")
                            }
                            if record.origin == .manualReconciliation {
                                Label("record.manual", systemImage: "square.and.pencil")
                            }
                        }
                        .font(.caption)
                    }
                    .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("tab.records")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showReconcile = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showReconcile) {
                ReconcileFormView()
            }
            .overlay {
                if records.isEmpty {
                    ContentUnavailableView("record.empty", systemImage: "clock")
                }
            }
        }
    }
}
