import Foundation

/// 磨豆机系统状态（SYS_STATE，§6.1）。
///
/// 只有 0/1 是协议定义值。任何其他值映射为 `unknown` 并原样保留原始值；
/// 绝不复制现有插件"非 1 即 idle"的兜底（§6.1 实现限制、§10.5）。
/// `grinding` 是既有 API 名称；原始值 1 只表示设备运行，也可能处于 BOOT_SIGN=5 刀盘调整。
public enum GrinderSystemState: Equatable, Sendable {
    case idle
    case grinding
    case unknown(UInt16)

    public init(rawValue: UInt16) {
        switch rawValue {
        case 0: self = .idle
        case 1: self = .grinding
        default: self = .unknown(rawValue)
        }
    }

    /// 从通知/读取的原始字节解析。长度 ≠ 2 时返回 nil（丢弃），调用方不得按 idle 处理（§6.3）。
    public init?(notificationData: Data) {
        guard let raw = CrystalCodec.decode(notificationData) else { return nil }
        self.init(rawValue: raw)
    }

    /// 是否可被视为"已知的安全空闲"。仅 `idle` 为 true；设备运行与未知状态都不是（§6.1 安全联锁保守原则）。
    public var isKnownSafeIdle: Bool {
        self == .idle
    }
}
