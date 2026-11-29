import Foundation
import CoreGraphics
import Observation

/// 新建/编辑饮品草稿：名称与图片只改草稿，主动保存后才写入模型。
@Observable
final class DrinkFormState {
    var name: String
    var icon: DrinkIconDraft

    init(drink: Drink?) {
        name = drink?.name ?? ""
        if let customPath = drink?.customIconPath {
            icon = .custom(customPath)
        } else if let raw = drink?.defaultIconRaw, let selected = DrinkDefaultImage(rawValue: raw) {
            icon = .bundled(selected)
        } else {
            icon = .automatic
        }
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canSave: Bool { !trimmedName.isEmpty }
    var resolvedIcon: DrinkIconReference? {
        switch icon {
        case .automatic:
            return DrinkDefaultImage.matching(name: trimmedName).map { .bundled($0) }
        case .bundled(let selected):
            return .bundled(selected)
        case .custom(let path):
            return .custom(path)
        case .pendingCustom:
            return nil
        }
    }
}

enum DrinkHomeIconKind: Equatable {
    case coffee, cupSoda, glassWater
}

/// 原型 SF Symbol 回退：未匹配内置图且没有自定义图时使用。
enum DrinkHomeIcon {
    static func kind(forName name: String, at index: Int) -> DrinkHomeIconKind {
        if name.contains("手冲") { return .glassWater }
        if name.contains("美式") { return .cupSoda }
        return index.isMultiple(of: 2) ? .coffee : .cupSoda
    }
}

/// 原型长按直接拖动：临时视觉顺序与持久化顺序分离，松手后一次落库。
@Observable
final class DrinkListReorderState {
    private static let rowHeight: CGFloat = 86

    private(set) var draggingID: UUID?
    private(set) var orderedIDs: [UUID] = []
    private(set) var draggedOffset: CGFloat = 0
    private var startIndex = 0
    private var currentIndex = 0
    private var translationY: CGFloat = 0

    var isReordering: Bool { draggingID != nil }

    func beginDrag(_ id: UUID, in ids: [UUID]) {
        guard let index = ids.firstIndex(of: id) else { return }
        draggingID = id
        orderedIDs = ids
        startIndex = index
        currentIndex = index
        translationY = 0
        draggedOffset = 0
    }

    func updateDrag(translationY: CGFloat) {
        guard draggingID != nil, !orderedIDs.isEmpty else { return }
        self.translationY = translationY
        let rowDelta = Int((translationY / Self.rowHeight).rounded())
        let target = min(max(startIndex + rowDelta, 0), orderedIDs.count - 1)
        if target != currentIndex {
            let id = orderedIDs.remove(at: currentIndex)
            orderedIDs.insert(id, at: target)
            currentIndex = target
        }
        draggedOffset = translationY - CGFloat(currentIndex - startIndex) * Self.rowHeight
    }

    func endDrag() -> [UUID] {
        let result = orderedIDs
        draggingID = nil
        orderedIDs = []
        draggedOffset = 0
        translationY = 0
        startIndex = 0
        currentIndex = 0
        return result
    }

    func sorted(_ drinks: [Drink]) -> [Drink] {
        guard isReordering else { return drinks }
        let drinksByID = Dictionary(uniqueKeysWithValues: drinks.map { ($0.id, $0) })
        return orderedIDs.compactMap { drinksByID[$0] }
    }
}

enum DrinkRowGestureMode: Equatable {
    case idle, pending, swiping, dragging, scrolling
}

enum DrinkRowMovement: Equatable {
    case none
    case drag(CGFloat)
    case cancelDrag
}

enum DrinkRowRelease: Equatable {
    case none
    case tap
    case commitDrag
    case setActionsOpen(Bool)
}

/// 原型 pointer 状态机：点击、滑动、滚动与长按拖动由同一条触摸序列仲裁。
@MainActor
@Observable
final class DrinkRowInteractionState {
    private(set) var mode: DrinkRowGestureMode = .idle
    private(set) var revealedWidth: CGFloat = 0
    private var initialReveal: CGFloat = 0

    func begin(isOpen: Bool) {
        mode = .pending
        initialReveal = isOpen ? 144 : 0
        revealedWidth = initialReveal
    }

    func longPress() -> Bool {
        guard mode == .pending else { return false }
        mode = .dragging
        return true
    }

    @discardableResult
    func update(width: CGFloat, height: CGFloat, hasReordered: Bool = false) -> DrinkRowMovement {
        let isHorizontal = abs(width) > 12 && abs(width) > abs(height)
        switch mode {
        case .pending:
            if isHorizontal {
                mode = .swiping
                updateReveal(width)
            } else if abs(height) > 10 {
                mode = .scrolling
            }
        case .swiping:
            updateReveal(width)
        case .dragging:
            if !hasReordered, abs(width) > 44, abs(height) < 1 {
                mode = .swiping
                updateReveal(width)
                return .cancelDrag
            }
            return .drag(height)
        case .idle, .scrolling:
            break
        }
        return .none
    }

    func end(width: CGFloat, height: CGFloat) -> DrinkRowRelease {
        if mode == .swiping { updateReveal(width) }
        let release: DrinkRowRelease = switch mode {
        case .pending: .tap
        case .dragging: .commitDrag
        case .swiping: .setActionsOpen(revealedWidth > 56)
        case .idle, .scrolling: .none
        }
        mode = .idle
        return release
    }

    private func updateReveal(_ translationX: CGFloat) {
        revealedWidth = min(max(initialReveal - translationX, 0), 144)
    }
}
