import Foundation
import UIKit

enum DrinkPhotoStore {
    static var defaultDirectory: URL {
        directory(
            isUITesting: CommandLine.arguments.contains("-ui-testing-in-memory"),
            processIdentifier: ProcessInfo.processInfo.processIdentifier,
            applicationSupport: FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask
            )[0],
            temporaryDirectory: FileManager.default.temporaryDirectory
        )
    }

    static func directory(
        isUITesting: Bool, processIdentifier: Int32,
        applicationSupport: URL, temporaryDirectory: URL
    ) -> URL {
        if isUITesting {
            return temporaryDirectory
                .appendingPathComponent("BochoyGrinderUITests-\(processIdentifier)", isDirectory: true)
                .appendingPathComponent("DrinkPhotos", isDirectory: true)
        }
        return applicationSupport.appendingPathComponent("DrinkPhotos", isDirectory: true)
    }

    static func save(data: Data, drinkID: UUID, in directory: URL) -> String? {
        guard let source = UIImage(data: data) else { return nil }
        let scale = min(1, 1_024 / max(source.size.width, source.size.height))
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
        let filename = "\(drinkID.uuidString).jpg"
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
    static func remove(named name: String?, directory: URL = defaultDirectory) {
        guard let name else { return }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }
}

/// 饮品表单中的图片草稿；pendingCustom 只在“保存饮品”时写入本地文件。
enum DrinkIconDraft: Equatable {
    case automatic
    case bundled(DrinkDefaultImage)
    case custom(String)
    case pendingCustom(Data)
}

/// 已解析的饮品图片；nil 表示使用名称／位置对应的 SF Symbol 回退。
enum DrinkIconReference: Equatable, Sendable {
    case bundled(DrinkDefaultImage)
    case custom(String)
}

/// 内置饮品图片的稳定标识；rawValue 同时是 bundle 资源文件名。
enum DrinkDefaultImage: String, CaseIterable, Equatable, Sendable {
    case icedAmericano = "iced-americano"
    case icedLatte = "iced-latte"
    case icedLemonTea = "iced-lemon-tea"
    case flatWhite = "flat-white"
    case caramelMacchiato = "caramel-macchiato"
    case cappuccino
    case coldBrew = "cold-brew"
    case mocha
    case latte
    case hotAmericano = "hot-americano"
    case espresso
    case bubbleMilkTea = "bubble-milk-tea"

    var resourceImage: UIImage? { UIImage(named: rawValue) }

    static func matching(name: String) -> DrinkDefaultImage? {
        switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "冰美式咖啡", "冰美式", "iced americano": .icedAmericano
        case "冰拿铁", "iced latte": .icedLatte
        case "冰柠红茶", "iced lemon tea": .icedLemonTea
        case "馥芮白", "flat white": .flatWhite
        case "焦糖玛奇朵", "caramel macchiato": .caramelMacchiato
        case "卡布奇诺", "cappuccino": .cappuccino
        case "冷萃咖啡", "冷萃", "cold brew": .coldBrew
        case "摩卡咖啡", "摩卡", "mocha": .mocha
        case "拿铁咖啡", "拿铁", "latte": .latte
        case "热美式咖啡", "热美式", "hot americano": .hotAmericano
        case "意式浓缩咖啡", "意式浓缩", "espresso": .espresso
        case "珍珠奶茶", "bubble milk tea": .bubbleMilkTea
        default: nil
        }
    }
}
