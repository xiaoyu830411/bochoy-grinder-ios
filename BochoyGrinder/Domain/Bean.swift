import Foundation
import SwiftData
import UIKit

/// 豆子（CONTEXT：Bean / 原型 Bag）：资料 + 状态标记。
/// 与研磨配置多对多（GrindProfile.beanIds）；删除后历史记录靠 bagNames 快照保留。
@Model
final class Bean {
    var id: UUID
    var name: String
    var roaster: String
    var color: String
    var photoPath: String?
    var isFinished: Bool
    var isFavorite: Bool
    var rating: Int?
    var acidity: Int?
    var sweetness: Int?
    var bitterness: Int?
    var astringency: Int?
    var createdAt: Date

    init(id: UUID = UUID(), name: String, roaster: String, color: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.roaster = roaster
        self.color = color
        self.photoPath = nil
        self.isFinished = false
        self.isFavorite = false
        self.createdAt = createdAt
    }
}

enum BeanMasonryLayout {
    private static let prototypePhotoRatios = [0.82, 1.08, 0.72, 0.96, 0.78, 1.16]

    /// 保留原型错落比例，照片区整体加高约 8.7%。
    static func photoAspectRatio(at index: Int) -> CGFloat {
        prototypePhotoRatios[index % prototypePhotoRatios.count] * 0.92
    }

    static func columnIndices(count: Int) -> [[Int]] {
        (0..<max(0, count)).reduce(into: [[], []]) { columns, index in
            columns[index % 2].append(index)
        }
    }
}

struct BeanRatingState {
    var overall: Int
    var acidity: Int
    var sweetness: Int
    var bitterness: Int
    var astringency: Int

    init(bean: Bean) {
        overall = bean.rating ?? 0
        acidity = bean.acidity ?? 0
        sweetness = bean.sweetness ?? 0
        bitterness = bean.bitterness ?? 0
        astringency = bean.astringency ?? 0
    }
}

enum BeanPhotoStore {
    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BeanPhotos", isDirectory: true)
    }

    static func save(data: Data, beanID: UUID, in directory: URL) -> String? {
        guard let source = UIImage(data: data) else { return nil }
        let scale = min(1, 1_600 / max(source.size.width, source.size.height))
        let size = CGSize(width: source.size.width * scale, height: source.size.height * scale)
        let image: UIImage
        if scale < 1 {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                source.draw(in: CGRect(origin: .zero, size: size))
            }
        } else {
            image = source
        }
        guard let jpeg = image.jpegData(compressionQuality: 0.82) else { return nil }
        let filename = "\(beanID.uuidString).jpg"
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try jpeg.write(to: directory.appendingPathComponent(filename), options: .atomic)
            return filename
        } catch {
            return nil
        }
    }

    static func image(named name: String?, directory: URL = defaultDirectory) -> UIImage? {
        guard let name else { return nil }
        return UIImage(contentsOfFile: directory.appendingPathComponent(name).path)
    }
}

/// 磨豆机登记（CONTEXT：Grinder）：系统设备标识 + 用户命名。
/// 删除只移除登记，记录中的设备名快照保留。
@Model
final class Grinder {
    var id: UUID // CBPeripheral.identifier
    var name: String
    var createdAt: Date
    var isDefault: Bool = false

    init(id: UUID, name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}
