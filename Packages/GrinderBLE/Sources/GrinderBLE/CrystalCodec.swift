import Foundation

/// CRYSTAL 磨豆机 BLE 协议编解码：固定 2 字节大端 uint16。
/// 协议权威：bochoy-grinder-emulator/docs/PROTOCOL.md §4。
public enum CrystalCodec {

    /// 编码为 2 字节大端（高字节在前）。
    public static func encode(_ value: UInt16) -> Data {
        Data([UInt8(value >> 8), UInt8(value & 0xFF)])
    }

    /// 解码 2 字节大端数据。
    /// 长度不等于 2 时返回 nil（§6.3：丢弃并记录，不能按 0 处理）。
    public static func decode(_ data: Data) -> UInt16? {
        guard data.count == 2 else { return nil }
        return (UInt16(data[data.startIndex]) << 8) | UInt16(data[data.startIndex + 1])
    }
}
