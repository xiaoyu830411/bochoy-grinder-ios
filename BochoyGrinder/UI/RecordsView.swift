import SwiftUI
import SwiftData

/// 记录页（原型标题补记入口 + 全部/待补分段筛选 + 记录卡片）。
struct RecordsView: View {

    let isRecordingEnabled: Bool
    @Binding var openedRecord: GrindRecord?
    @Environment(\.appLanguage) private var appLanguage
    @Query(sort: \GrindRecord.startedAt, order: .reverse)
    private var records: [GrindRecord]
    @State private var showReconcile = false
    @State private var filter: RecordListFilter = .all

    private var visibleRecords: [GrindRecord] { filter.apply(to: records) }
    private var currentIDs: Set<UUID> { RecordCurrency.currentIDs(in: records) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                LargeTitle("tab.records", trailing: AnyView(
                    Group {
                        if isRecordingEnabled {
                            Button { showReconcile = true } label: {
                                Text("record.add")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(Theme.accentDark)
                                    .frame(minWidth: 52, minHeight: 52)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                ))
                .padding(.horizontal, 22)

                if !isRecordingEnabled {
                    Text("records.disabled")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 22)
                        .padding(.bottom, 12)
                        .accessibilityIdentifier("records.disabled.notice")
                }

                HStack(spacing: 4) {
                    RecordFilterButton(
                        title: L10n.string("records.filter.all", language: appLanguage),
                        count: records.count,
                        isSelected: filter == .all
                    ) { filter = .all }
                    RecordFilterButton(
                        title: L10n.string("record.pending", language: appLanguage),
                        count: records.filter(\.pending).count,
                        isSelected: filter == .pending
                    ) { filter = .pending }
                }
                .padding(4)
                .background(Theme.segmentedBg, in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 22)
                .padding(.bottom, 19)

                List {
                    ForEach(visibleRecords, id: \.id) { record in
                        Button {
                            openedRecord = record
                        } label: {
                            RecordCard(record: record, isCurrent: currentIDs.contains(record.id))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("record.card")
                        .listRowBackground(Theme.bg)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 5.5, leading: 22, bottom: 5.5, trailing: 22))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .overlay {
                    if visibleRecords.isEmpty && isRecordingEnabled {
                        PrototypeEmptyState(
                            icon: "clock",
                            titleKey: filter == .all ? "record.empty.title" : "records.noPending.title",
                            messageKey: filter == .all ? "record.empty" : "records.noPending"
                        )
                    }
                }
            }
            .background(Theme.bg.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
            .accessibilityIdentifier("screen.records")
            .navigationBarHidden(true)
            .navigationDestination(item: $openedRecord) { record in
                RecordDetailView(record: record)
            }
            .sheet(isPresented: $showReconcile) {
                ReconcileFormView()
            }
        }
    }
}

private struct RecordFilterButton: View {
    let title: String
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 14))
                Text("\(count)").font(.system(size: 11))
            }
            .foregroundStyle(isSelected ? Theme.ink : Theme.muted)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isSelected ? Theme.surface : .clear, in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }
}

private struct RecordCard: View {
    let record: GrindRecord
    let isCurrent: Bool
    @Environment(\.appLanguage) private var appLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(record.startedAt, format: .dateTime.month().day().hour().minute())
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                Spacer()
                if record.runStatus == .incomplete {
                    SoftBadge(titleKey: "record.incomplete", warm: true)
                        .accessibilityIdentifier("record.incomplete.badge")
                }
                if record.pending {
                    SoftBadge(titleKey: "record.pending", warm: true)
                } else if isCurrent {
                    SoftBadge(titleKey: "record.current")
                }
            }
            .frame(minHeight: 24)

            Text(record.drinkName ?? L10n.string("record.reconcile", language: appLanguage))
                .font(.system(size: 19, weight: .semibold))
                .padding(.top, 9)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
                .padding(.top, 4)

            HStack {
                if let grind = record.grind, let motor = record.motor, let feed = record.feed {
                    HStack(spacing: 4) {
                        Text(verbatim: "\(grind)").font(.system(size: 16, weight: .bold))
                        Text(verbatim: "· \(motor) · \(feed)")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                    }
                }
                if record.plannedStepCount > 1 {
                    SoftBadge(titleKey: "record.executedSteps \(record.stepSnapshots.count) \(record.plannedStepCount)")
                        .accessibilityIdentifier("record.stepCount.badge")
                }
                Spacer()
                if let rating = record.rating {
                    let stars = RecordRatingStars.stars(for: rating)
                    HStack(spacing: 3) {
                        ForEach(stars.indices, id: \.self) { index in
                            Image(systemName: stars[index] ? "star.fill" : "star")
                                .font(.system(size: 12))
                                .foregroundStyle(stars[index] ? Theme.star : Theme.muted)
                                .accessibilityIdentifier("record.card.rating.\(index + 1)")
                        }
                    }
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.muted)
                }
            }
            .padding(.top, 13)
        }
        .padding(.vertical, 15)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 133, alignment: .leading)
        .cardStyle()
        .accessibilityElement(children: .contain)
    }

    private var subtitle: String {
        var parts: [String] = []
        if let configName = record.configName { parts.append(configName) }
        parts.append(contentsOf: record.bagNames)
        if record.manuallyStopped { parts.append(L10n.string("record.manualStop", language: appLanguage)) }
        return parts.joined(separator: " · ")
    }
}
