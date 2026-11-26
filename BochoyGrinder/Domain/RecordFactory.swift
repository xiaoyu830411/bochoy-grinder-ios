import Foundation
import GrinderBLE

/// 自动建档工厂（ADR 0006）。TDD 骨架：行为全部错误，让测试先红。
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
            feed: parameters.map { Int($0.feed) }
        )
    }
}
