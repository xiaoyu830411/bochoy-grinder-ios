import Foundation
import SwiftData

/// M2a 持久化装配：正式数据落盘（DECISIONS §3 本地唯一事实源）。
enum PersistentStore {

    /// 指定 store 文件路径（测试用临时目录隔离）。
    static func makeContainer(at url: URL) throws -> ModelContainer {
        try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self, Bean.self, Grinder.self,
            configurations: ModelConfiguration(url: url)
        )
    }

    /// App 默认磁盘位置（Application Support）。
    static func makeDefaultContainer() throws -> ModelContainer {
        if CommandLine.arguments.contains("-ui-testing-in-memory") {
            return try ModelContainer(
                for: Drink.self, GrindProfile.self, GrindRecord.self, Bean.self, Grinder.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true)
            )
        }
        return try ModelContainer(for: Drink.self, GrindProfile.self, GrindRecord.self, Bean.self, Grinder.self)
    }
}
