import SwiftUI
import SwiftData
import UIKit

private enum DrinkRoute: Hashable {
    case detail(Drink)
    case new
    case edit(Drink)
}

/// 饮品首页（原型品牌行 + 大标题 + 直接长按拖动 + 左滑编辑/删除）。
struct DrinksView: View {

    @Bindable var model: AppModel
    let onShowRecords: () -> Void
    let onAddGrinder: () -> Void
    @Environment(\.modelContext) private var context
    @Query(sort: \Drink.sortOrder) private var drinks: [Drink]
    @Query private var profiles: [GrindProfile]
    @State private var path: [DrinkRoute] = []
    @State private var deleting: Drink?
    @State private var reorder = DrinkListReorderState()
    @State private var openRowID: UUID?

    private var store: LibraryStore { LibraryStore(context: context) }

    private var headerAction: some View {
        Button { path.append(.new) } label: {
            Image(systemName: "plus")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Theme.accent)
                .frame(width: 52, height: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("drinks.new")
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                BrandHeader(isConnected: model.coordinator.isConnected)
                    .padding(.horizontal, 22)
                HomeHeading(trailing: AnyView(headerAction))
                    .padding(.horizontal, 22)

                ScrollView {
                    LazyVStack(spacing: 0) {
                        Rectangle()
                            .fill(Theme.line)
                            .frame(height: 1)
                        let visibleDrinks = reorder.sorted(drinks)
                        ForEach(Array(visibleDrinks.enumerated()), id: \.element.id) { index, drink in
                            let isDragging = reorder.draggingID == drink.id
                            DrinkHomeRow(
                                drink: drink,
                                icon: DrinkHomeIcon.kind(forName: drink.name, at: index),
                                profileCount: profiles.filter { $0.drinkId == drink.id }.count,
                                persistedIDs: drinks.map(\.id),
                                reorder: reorder,
                                isOpen: openRowID == drink.id,
                                onOpen: {
                                    openRowID = nil
                                    path.append(.detail(drink))
                                },
                                onOpenActions: { openRowID = drink.id },
                                onCloseActions: {
                                    if openRowID == drink.id { openRowID = nil }
                                },
                                onEdit: { path.append(.edit(drink)) },
                                onDelete: { deleting = drink },
                                onCommitOrder: { orderedIDs in
                                    store.applyDrinkOrder(drinks, orderedIDs: orderedIDs)
                                }
                            )
                            .offset(y: isDragging ? reorder.draggedOffset : 0)
                            .zIndex(isDragging ? 4 : 0)
                            .shadow(color: .black.opacity(isDragging ? 0.5 : 0), radius: 12, y: 8)
                            .modifier(DrinkWiggle(
                                isActive: reorder.isReordering && !isDragging,
                                reverse: index.isMultiple(of: 2)
                            ))
                        }
                        if drinks.isEmpty {
                            Text("drinks.empty")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.muted)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 12)
                        }
                    }
                    .padding(.horizontal, 22)
                }
                .animation(.easeInOut(duration: 0.18), value: reorder.orderedIDs)
            }
            .background(Theme.bg.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
            .accessibilityIdentifier("screen.drinks")
            .navigationBarHidden(true)
            .navigationDestination(for: DrinkRoute.self) { route in
                switch route {
                case .detail(let drink):
                    DrinkDetailView(
                        model: model, drink: drink,
                        onShowRecords: onShowRecords, onAddGrinder: onAddGrinder
                    )
                case .new:
                    DrinkFormView(store: store, drink: nil, onDuplicate: {
                        model.showToast(L10n.string("drinks.name.exists", language: model.appLanguage))
                    }) { saved in
                        path = [.detail(saved)]
                        model.showToast(L10n.string("toast.drink.saved", language: model.appLanguage))
                    }
                case .edit(let drink):
                    DrinkFormView(store: store, drink: drink, onDuplicate: {
                        model.showToast(L10n.string("drinks.name.exists", language: model.appLanguage))
                    }) { saved in
                        path = [.detail(saved)]
                        model.showToast(L10n.string("toast.drink.updated", language: model.appLanguage))
                    }
                }
            }
            .sheet(isPresented: Binding(
                get: { deleting != nil },
                set: { if !$0 { deleting = nil } }
            )) {
                if let deleting {
                    let count = profiles.filter { $0.drinkId == deleting.id }.count
                    PrototypeConfirmationSheet(
                        title: "drinks.delete.title",
                        message: "drinks.delete.message \(count)",
                        confirmation: count > 0
                            ? "drinks.delete.confirm \(count)"
                            : "drinks.delete.confirm.zero"
                    ) {
                        store.deleteDrink(deleting)
                        model.reselectCurrent()
                        model.showToast(L10n.string("toast.drink.deleted", language: model.appLanguage))
                    }
                }
            }
        }
    }
}

/// 原型 GestureListItem：单一触摸序列仲裁点击、左滑、滚动与长按拖动。
private struct DrinkHomeRow: View {
    let drink: Drink
    let icon: DrinkHomeIconKind
    let profileCount: Int
    let persistedIDs: [UUID]
    let reorder: DrinkListReorderState
    let isOpen: Bool
    let onOpen: () -> Void
    let onOpenActions: () -> Void
    let onCloseActions: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onCommitOrder: ([UUID]) -> Void

    @State private var interaction = DrinkRowInteractionState()

    private var revealedWidth: CGFloat {
        interaction.mode == .idle ? (isOpen ? 144 : 0) : interaction.revealedWidth
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            HStack(spacing: 0) {
                Button {
                    onCloseActions()
                    onEdit()
                } label: {
                    Text("action.edit")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.accentDark)
                        .frame(width: 72, height: 86)
                        .background(Theme.blueSoft)
                }
                .buttonStyle(.plain)
                Button {
                    onCloseActions()
                    onDelete()
                } label: {
                    Text("action.delete")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.surface)
                        .frame(width: 72, height: 86)
                        .background(Theme.danger)
                }
                .buttonStyle(.plain)
            }
            .frame(width: 144, height: 86)
            .offset(x: 144 - revealedWidth)
            .allowsHitTesting(isOpen && interaction.mode != .swiping)
            .accessibilityHidden(!isOpen && interaction.mode != .swiping)

            HStack(spacing: 17) {
                DrinkIconView(icon: drink.icon, fallback: icon)
                VStack(alignment: .leading, spacing: 5) {
                    Text(drink.name)
                        .font(.system(size: 21, weight: .semibold))
                        .tracking(-0.315)
                    Text("drinks.profileCount \(profileCount)")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 86, alignment: .leading)
            .background(reorder.draggingID == drink.id ? Theme.blueSoft : Theme.bg)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .overlay {
                DrinkRowGestureSurface(
                    onTap: handleTap,
                    onPanChange: handleChange,
                    onPanEnd: handleEnd,
                    onLongPressBegan: activateDrag,
                    onLongPressChange: handleLongPressChange,
                    onLongPressEnd: handleLongPressEnd
                )
            }
            .offset(x: -revealedWidth)
            .animation(interaction.mode == .swiping ? nil : .easeOut(duration: 0.2), value: revealedWidth)
        }
        .frame(maxWidth: .infinity, minHeight: 86)
        .clipped()
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.line).frame(height: 1)
        }
    }

    private func handleTap() {
        guard !reorder.isReordering else { return }
        if isOpen { onCloseActions() } else { onOpen() }
    }

    private func handleChange(_ translation: CGSize) {
        if interaction.mode == .idle { startInteraction() }
        let hasReordered = reorder.isReordering && reorder.orderedIDs != persistedIDs
        let movement = interaction.update(
            width: translation.width,
            height: translation.height,
            hasReordered: hasReordered
        )
        apply(movement)
    }

    private func handleEnd(_ translation: CGSize) {
        if interaction.mode == .idle { interaction.begin(isOpen: isOpen) }
        let hasReordered = reorder.isReordering && reorder.orderedIDs != persistedIDs
        let movement = interaction.update(
            width: translation.width,
            height: translation.height,
            hasReordered: hasReordered
        )
        apply(movement)

        switch interaction.end(width: translation.width, height: translation.height) {
        case .tap:
            handleTap()
        case .commitDrag:
            if reorder.isReordering { onCommitOrder(reorder.endDrag()) }
        case .setActionsOpen(let open):
            if open { onOpenActions() } else { onCloseActions() }
        case .none:
            break
        }
    }

    private func handleLongPressChange(_ translationY: CGFloat) {
        guard reorder.draggingID == drink.id else { return }
        reorder.updateDrag(translationY: translationY)
    }

    private func handleLongPressEnd() {
        guard reorder.draggingID == drink.id else { return }
        onCommitOrder(reorder.endDrag())
        _ = interaction.end(width: 0, height: 0)
    }

    private func startInteraction() {
        interaction.begin(isOpen: isOpen)
    }

    private func activateDrag() {
        if interaction.mode == .idle { interaction.begin(isOpen: isOpen) }
        guard !reorder.isReordering, interaction.longPress() else { return }
        onCloseActions()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        reorder.beginDrag(drink.id, in: persistedIDs)
    }

    private func apply(_ movement: DrinkRowMovement) {
        switch movement {
        case .drag:
            // 长按识别器单独提供纵向位移，避免两个识别器重复喂入。
            break
        case .cancelDrag:
            if reorder.isReordering { _ = reorder.endDrag() }
        case .none:
            break
        }
    }
}

/// 普通纵向滑动留给 ScrollView；长按成功后才接管纵向排序，横滑仍由本行处理。
@MainActor
private struct DrinkRowGestureSurface: UIViewRepresentable {
    let onTap: () -> Void
    let onPanChange: (CGSize) -> Void
    let onPanEnd: (CGSize) -> Void
    let onLongPressBegan: () -> Void
    let onLongPressChange: (CGFloat) -> Void
    let onLongPressEnd: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isAccessibilityElement = false

        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        let pan = UIPanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handlePan(_:))
        )
        let longPress = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLongPress(_:))
        )
        longPress.minimumPressDuration = 0.48
        longPress.allowableMovement = 10
        pan.delegate = context.coordinator
        longPress.delegate = context.coordinator
        tap.delegate = context.coordinator
        context.coordinator.panRecognizer = pan
        context.coordinator.longPressRecognizer = longPress
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(longPress)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.surface = self
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.restoreScrolling()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(surface: self)
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var surface: DrinkRowGestureSurface
        weak var panRecognizer: UIPanGestureRecognizer?
        weak var longPressRecognizer: UILongPressGestureRecognizer?
        private weak var pausedScrollView: UIScrollView?
        private var longPressStartY: CGFloat = 0
        private var isLongPressDragging = false
        private var suppressTap = false

        init(surface: DrinkRowGestureSurface) {
            self.surface = surface
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard !suppressTap, !isLongPressDragging else { return }
            surface.onTap()
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            let translation = recognizer.translation(in: nil)
            let size = CGSize(width: translation.x, height: translation.y)
            switch recognizer.state {
            case .began:
                pauseScrolling()
                surface.onPanChange(size)
            case .changed:
                surface.onPanChange(size)
            case .ended, .cancelled:
                if !suppressTap || isLongPressDragging {
                    surface.onPanEnd(size)
                }
                if !isLongPressDragging { restoreScrolling() }
            default:
                break
            }
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            switch recognizer.state {
            case .began:
                isLongPressDragging = true
                suppressTap = true
                longPressStartY = recognizer.location(in: nil).y
                pauseScrolling()
                surface.onLongPressBegan()
            case .changed where isLongPressDragging:
                surface.onLongPressChange(recognizer.location(in: nil).y - longPressStartY)
            case .ended, .cancelled, .failed:
                finishLongPress()
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === panRecognizer, let panRecognizer {
                let velocity = panRecognizer.velocity(in: nil)
                return abs(velocity.x) > abs(velocity.y)
            }
            if gestureRecognizer === longPressRecognizer {
                let state = panRecognizer?.state ?? .possible
                return state != .began && state != .changed
            }
            if gestureRecognizer is UITapGestureRecognizer {
                return !suppressTap && !isLongPressDragging
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            let isLongPressPair = (
                gestureRecognizer === longPressRecognizer && other === panRecognizer
            ) || (
                gestureRecognizer === panRecognizer && other === longPressRecognizer
            )
            return isLongPressPair && isLongPressDragging
        }

        private func finishLongPress() {
            guard isLongPressDragging else { return }
            isLongPressDragging = false
            surface.onLongPressEnd()
            restoreScrolling()
            DispatchQueue.main.async { [weak self] in
                self?.suppressTap = false
            }
        }

        private func pauseScrolling() {
            guard pausedScrollView == nil else { return }
            var ancestor = longPressRecognizer?.view?.superview
            while let view = ancestor {
                if let scrollView = view as? UIScrollView {
                    pausedScrollView = scrollView
                    scrollView.panGestureRecognizer.isEnabled = false
                    return
                }
                ancestor = view.superview
            }
        }

        func restoreScrolling() {
            pausedScrollView?.panGestureRecognizer.isEnabled = true
            pausedScrollView = nil
        }
    }
}

/// .home-heading：与次级页面的 large-title 分开维护。
private struct HomeHeading: View {
    var trailing: AnyView

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("home.heading")
                    .font(.system(size: 34, weight: .bold))
                    .tracking(-1.36)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                trailing
            }
            Text("home.hint")
                .font(.system(size: 14))
                .foregroundStyle(Theme.muted)
                .padding(.top, 9)
        }
        .padding(.top, 36)
        .padding(.bottom, 28)
    }
}

/// 原型 list-wiggle：非拖动卡片以 .35° / 1pt 交替摆动。
private struct DrinkWiggle: ViewModifier {
    let isActive: Bool
    let reverse: Bool
    @State private var angle = 0.0

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(angle))
            .offset(x: angle / 0.35)
            .onChange(of: isActive, initial: true) { _, active in
                if active {
                    angle = reverse ? 0.35 : -0.35
                    withAnimation(.easeInOut(duration: 0.2).repeatForever(autoreverses: true)) {
                        angle = reverse ? -0.35 : 0.35
                    }
                } else {
                    withAnimation(.easeOut(duration: 0.12)) { angle = 0 }
                }
            }
    }
}

func profileBeanSummary(names: [String]) -> String {
    names.joined(separator: "、")
}

/// 饮品与豆子详情共用的配置卡片；关联信息和滑动操作由各自页面决定。
struct GrindProfileCard: View {
    let title: String
    let subtitle: String
    let profile: GrindProfile

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 17, weight: .semibold))
                    if profile.steps.count > 1 {
                        SoftBadge(titleKey: "profiles.stepCount \(profile.steps.count)")
                            .accessibilityIdentifier("profile.stepCount.badge")
                    }
                }
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                Text(verbatim: "\(profile.grind) · \(profile.motor) · \(profile.feed)")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.system(size: 17))
                .foregroundStyle(Theme.muted)
                .accessibilityIdentifier("profile.disclosure")
        }
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .padding(16)
        .cardStyle()
        .contentShape(Rectangle())
    }
}

/// 配置卡片列表：点卡片直接进入参数页；底部新建配置。
private struct ProfilePresentation: Identifiable, Hashable {
    let profile: GrindProfile
    let allowsStepStructureEditing: Bool
    var id: UUID { profile.id }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.allowsStepStructureEditing == rhs.allowsStepStructureEditing
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(allowsStepStructureEditing)
    }
}

private struct DrinkDetailView: View {

    @Bindable var model: AppModel
    let drink: Drink
    let onShowRecords: () -> Void
    let onAddGrinder: () -> Void
    @Environment(\.modelContext) private var context
    @Query(sort: \GrindProfile.createdAt) private var allProfiles: [GrindProfile]
    @Query private var beans: [Bean]
    @Query private var grinders: [Grinder]
    @State private var addingProfile = false
    @State private var selectedProfile: ProfilePresentation?
    @State private var deletingProfile: GrindProfile?

    private var store: LibraryStore { LibraryStore(context: context) }
    private var profiles: [GrindProfile] { allProfiles.filter { $0.drinkId == drink.id } }

    var body: some View {
        VStack(spacing: 0) {
            PrototypeTopBar(
                LocalizedStringKey(drink.name),
                trailing: AnyView(PrototypeRecordsAction(action: onShowRecords))
            )
                .padding(.horizontal, 22)

            HStack(spacing: 14) {
                DrinkIconView(
                    icon: drink.icon,
                    fallback: DrinkHomeIcon.kind(forName: drink.name, at: 0),
                    size: 68,
                    cornerRadius: 17
                )
                VStack(alignment: .leading, spacing: 8) {
                    Text("profiles.heading")
                        .font(.system(size: 29, weight: .bold))
                        .tracking(-0.6)
                    Text("profiles.subtitle")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.top, 12)
            .padding(.bottom, 20)

            List {
                ForEach(profiles) { profile in
                    Button {
                        model.selectProfile(profile, drink: drink)
                        selectedProfile = ProfilePresentation(profile: profile, allowsStepStructureEditing: false)
                    } label: {
                        GrindProfileCard(
                            title: profile.name,
                            subtitle: beanSummary(for: profile),
                            profile: profile
                        )
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Theme.bg)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: 22, bottom: 6, trailing: 22))
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { deletingProfile = profile } label: {
                            Label("action.delete", systemImage: "trash")
                        }
                        Button {
                            model.selectProfile(profile, drink: drink)
                            selectedProfile = ProfilePresentation(profile: profile, allowsStepStructureEditing: true)
                        } label: {
                            Label("action.edit", systemImage: "pencil")
                        }
                        .tint(Theme.accentDark)
                    }
                }

                Button { addingProfile = true } label: {
                    Label("profiles.newLong", systemImage: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.accentDark)
                        .frame(maxWidth: .infinity, minHeight: 66, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Theme.bg)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 11, leading: 22, bottom: 6, trailing: 22))
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .overlay {
                if profiles.isEmpty {
                    PrototypeEmptyState(icon: "cup.and.saucer", titleKey: "profiles.empty.title", messageKey: "profiles.empty")
                }
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .hidesPrototypeBottomNav()
        .navigationBarHidden(true)
        .navigationDestination(item: $selectedProfile) { route in
            ConfigParamsView(
                model: model, onShowRecords: onShowRecords,
                onCancelReady: { selectedProfile = nil },
                allowsStepStructureEditing: route.allowsStepStructureEditing
            )
        }
        .navigationDestination(isPresented: $addingProfile) {
            NewProfileFlowView(
                drink: drink, beans: beans, grinders: grinders, store: store,
                onAddGrinder: onAddGrinder
            )
        }
        .sheet(isPresented: Binding(
            get: { deletingProfile != nil },
            set: { if !$0 { deletingProfile = nil } }
        )) {
            PrototypeConfirmationSheet(
                title: "profiles.delete.title", message: "profiles.delete.message", confirmation: "action.delete"
            ) {
                if let deletingProfile {
                    store.deleteProfile(deletingProfile)
                    model.reselectCurrent()
                }
            }
        }
    }

    private func beanSummary(for profile: GrindProfile) -> String {
        let names = profile.beanIds.compactMap { id in beans.first(where: { $0.id == id })?.name }
        return names.isEmpty ? L10n.string("profiles.unlinked", language: model.appLanguage) : profileBeanSummary(names: names)
    }
}

/// 新建/编辑饮品：原型命名流程，名称与图片草稿一起主动保存。
private struct DrinkFormView: View {
    let store: LibraryStore
    let drink: Drink?
    let onDuplicate: () -> Void
    let onSaved: (Drink) -> Void
    @State private var form: DrinkFormState
    @State private var showIconPicker = false
    @FocusState private var nameFocused: Bool

    init(
        store: LibraryStore,
        drink: Drink?,
        onDuplicate: @escaping () -> Void,
        onSaved: @escaping (Drink) -> Void
    ) {
        self.store = store
        self.drink = drink
        self.onDuplicate = onDuplicate
        self.onSaved = onSaved
        _form = State(initialValue: DrinkFormState(drink: drink))
    }

    var body: some View {
        @Bindable var form = form

        VStack(spacing: 0) {
            PrototypeTopBar(drink == nil ? "drinks.new" : "drinks.edit")
                .padding(.horizontal, 22)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("drinks.name.heading")
                            .font(.system(size: 29, weight: .bold))
                            .tracking(-0.87)
                        Text("drinks.form.description")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.muted)
                            .lineSpacing(5)
                            .padding(.top, 8)
                    }
                    .padding(.top, 22)
                    .padding(.bottom, 20)

                    Button { showIconPicker = true } label: {
                        DrinkDraftIconView(
                            draft: form.icon,
                            resolvedIcon: form.resolvedIcon,
                            fallback: DrinkHomeIcon.kind(forName: form.trimmedName, at: 0),
                            size: 88,
                            cornerRadius: 22
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("drinks.icon.change")
                    .accessibilityIdentifier("drinks.icon.change")
                    .padding(.bottom, 20)

                    Text("drinks.name.label")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.top, 5)
                    TextField("drinks.name.placeholder", text: $form.name)
                        .font(.system(size: 16))
                        .focused($nameFocused)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 11)
                        .frame(maxWidth: .infinity, minHeight: 49, alignment: .leading)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
                        .padding(.top, 7)

                    Button("drinks.save") { save() }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!form.canSave)
                        .padding(.top, 24)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .hidesPrototypeBottomNav()
        .navigationBarHidden(true)
        .onAppear { nameFocused = true }
        .sheet(isPresented: $showIconPicker) {
            DrinkDefaultImagePicker(
                onRestore: { form.icon = .automatic },
                onSelect: { form.icon = .bundled($0) },
                onCustomData: { form.icon = .pendingCustom($0) }
            )
        }
    }

    private func save() {
        guard form.canSave else { return }
        if store.drinkNameExists(form.trimmedName, excluding: drink?.id) {
            onDuplicate()
            return
        }
        let saved: Drink
        if let drink {
            store.updateDrink(drink, name: form.trimmedName, icon: form.icon)
            saved = drink
        } else {
            saved = store.addDrink(name: form.trimmedName, type: .espresso)
            store.updateDrink(saved, name: form.trimmedName, icon: form.icon)
        }
        onSaved(saved)
    }
}

extension DrinkHomeIconKind {
    var systemName: String {
        switch self {
        case .coffee: "cup.and.saucer"
        case .cupSoda: "mug"
        case .glassWater: "wineglass"
        }
    }

    var accessibilitySuffix: String {
        switch self {
        case .coffee: "coffee"
        case .cupSoda: "cupSoda"
        case .glassWater: "glassWater"
        }
    }
}

/// .empty-state：图标 + 标题 + 说明
struct PrototypeEmptyState: View {
    let icon: String
    let titleKey: LocalizedStringKey
    let messageKey: LocalizedStringKey

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: icon)
                .font(.system(size: 32))
                .foregroundStyle(Theme.muted)
            Text(titleKey)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .padding(.top, 14)
            Text(messageKey)
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .padding(.top, 7)
        }
        .padding(24)
    }
}
