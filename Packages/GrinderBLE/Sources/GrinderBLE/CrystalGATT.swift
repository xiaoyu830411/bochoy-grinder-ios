import Foundation

/// CRYSTAL GATT 布局与写入校验。
/// 协议权威：PROTOCOL.md §3、§5。
public enum CrystalGATT {

    public static let serviceUUID = "7fa2d10c-12f3-4b9e-9d77-1a9b65432100"

    public enum Characteristic: Sendable, Hashable, CaseIterable {
        case motorRPM, feedRPM, bootSign, systemState, servoAngle, targetAngle

        public var uuid: String {
            switch self {
            case .motorRPM: "7fa2d10c-12f3-4b9e-9d77-1a9b65432101"
            case .feedRPM: "7fa2d10c-12f3-4b9e-9d77-1a9b65432102"
            case .bootSign: "7fa2d10c-12f3-4b9e-9d77-1a9b65432103"
            case .systemState: "7fa2d10c-12f3-4b9e-9d77-1a9b65432104"
            case .servoAngle: "7fa2d10c-12f3-4b9e-9d77-1a9b65432105"
            case .targetAngle: "7fa2d10c-12f3-4b9e-9d77-1a9b65432106"
            }
        }

        /// §3 有效值范围。bootSign 与只读语义特征返回 nil（分别由 BootCommand 与 validate 处理）。
        public var validRange: ClosedRange<UInt16>? {
            switch self {
            case .motorRPM, .servoAngle, .targetAngle: 0...1500
            case .feedRPM: 0...150
            case .bootSign, .systemState: nil
            }
        }

        /// 协议是否允许向该特征写入业务值（§3.1、§10.7）。
        var isWritable: Bool {
            switch self {
            case .motorRPM, .feedRPM, .bootSign, .targetAngle: true
            case .systemState, .servoAngle: false
            }
        }
    }

    /// 连接只强制要求状态特征；其余特征缺失时对应功能降级。
    public static let requiredCharacteristics: [Characteristic] = [.systemState]

    /// §3.1：必需订阅失败会使连接初始化失败。
    public static let requiredSubscriptions: [Characteristic] = [.systemState]
    /// §3.1：可选订阅失败只记录日志，连接继续。
    public static let optionalSubscriptions: [Characteristic] = [.servoAngle, .motorRPM, .targetAngle, .feedRPM]

    /// §5.1 BOOT_SIGN 命令。保留值（0、6–10）无法构造。
    public enum BootCommand: UInt16, Sendable, CaseIterable {
        case manualStart = 1
        case timedStart = 2
        case smartStart = 3
        case stop = 4
        case applyTarget = 5
    }

    /// 写入前校验（§4.3：客户端应先校验再发送）。
    /// bootSign 特征只接受 BootCommand 能构造的值。
    public static func validate(value: UInt16, for characteristic: Characteristic) -> Bool {
        guard characteristic.isWritable else { return false }
        if characteristic == .bootSign {
            return BootCommand(rawValue: value) != nil
        }
        guard let range = characteristic.validRange else { return false }
        return range.contains(value)
    }
}
