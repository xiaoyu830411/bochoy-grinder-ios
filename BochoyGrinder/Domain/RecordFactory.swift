import Foundation
import GrinderBLE

/// 自动建档工厂（ADR 0006）。
enum RecordFactory {

    struct ConfigContext {
        var configId: UUID?
        var configName: String?
        var drinkName: String?
        var bagIds: [UUID] = []
        var bagNames: [String] = []
        var grinderName: String?
        var referenceDose: Double?

        static let empty = ConfigContext(
            configId: nil, configName: nil, drinkName: nil,
            bagIds: [], bagNames: [], grinderName: nil, referenceDose: nil
        )
    }

    /// 会话结束自动建档：参数取实际发送快照；补录字段一律留空（ADR 0004/0006）。
    static func makeRecord(
        from summary: SessionSummary,
        parameters: GrindParameters?,
        context: ConfigContext
    ) -> GrindRecord {
        GrindRecord(
            origin: summary.origin == .appInitiated ? .appSession : .physicalSession,
            manuallyStopped: summary.manuallyStopped,
            startedAt: summary.startedAt, endedAt: summary.endedAt,
            configId: context.configId, configName: context.configName, drinkName: context.drinkName,
            bagIds: context.bagIds, bagNames: context.bagNames, grinderName: context.grinderName,
            grind: parameters.map { Int($0.grind) },
            motor: parameters.map { Int($0.motor) },
            feed: parameters.map { Int($0.feed) },
            localCountdownSeconds: nil
        )
    }

    static func makeMultiStepRecord(
        snapshots: [GrindStepSnapshot], plannedStepCount: Int,
        status: GrindRunStatus, context: ConfigContext
    ) -> GrindRecord? {
        guard let first = snapshots.first, let last = snapshots.last else { return nil }
        let parameters = first.parameters
        let record = GrindRecord(
            origin: .appSession,
            manuallyStopped: snapshots.contains(where: { $0.manuallyStopped }),
            startedAt: first.startedAt, endedAt: last.endedAt,
            configId: context.configId, configName: context.configName, drinkName: context.drinkName,
            bagIds: context.bagIds, bagNames: context.bagNames, grinderName: context.grinderName,
            grind: Int(parameters.grind), motor: Int(parameters.motor), feed: Int(parameters.feed),
            localCountdownSeconds: nil
        )
        record.stepSnapshots = snapshots
        record.plannedStepCount = plannedStepCount
        record.runStatus = status
        return record
    }

    static func makeManualRecord(
        context: ConfigContext,
        parameters: GrindParameters,
        startedAt: Date,
        endedAt: Date,
        plannedStepCount: Int
    ) -> GrindRecord? {
        guard plannedStepCount == 1 else { return nil }
        return makeManualRecord(
            context: context, parameters: parameters, startedAt: startedAt, endedAt: endedAt
        )
    }

    /// 对账补记：参数取用户编辑值（默认由配置快照预填，可按机身实际修正，CONTEXT 对账）。
    static func makeManualRecord(
        context: ConfigContext,
        parameters: GrindParameters,
        startedAt: Date,
        endedAt: Date
    ) -> GrindRecord {
        GrindRecord(
            origin: .manualReconciliation, manuallyStopped: false,
            startedAt: startedAt, endedAt: endedAt,
            configId: context.configId, configName: context.configName, drinkName: context.drinkName,
            bagIds: context.bagIds, bagNames: context.bagNames, grinderName: context.grinderName,
            grind: Int(parameters.grind), motor: Int(parameters.motor), feed: Int(parameters.feed)
        )
    }
}
