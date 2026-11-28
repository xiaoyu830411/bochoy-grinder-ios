import SwiftUI
import SwiftData
import PhotosUI

/// 豆子页（原型品牌行 + 双列袋卡 + 下拉搜索 + 长按管理 + 详情/评分）。
struct BeansView: View {

    @Bindable var model: AppModel
    @Environment(\.modelContext) private var context
    @Query(sort: \Bean.createdAt) private var beans: [Bean]
    @Query private var profiles: [GrindProfile]
    @Query private var drinks: [Drink]
    @State private var form = BeanFormState()
    @State private var deleting: Bean?
    @State private var editing: Bean?
    @State private var showSearch = false
    @State private var query = ""
    @State private var managing: Bean?
    @State private var opening: Bean?
    @State private var showSavedToast = false

    private var store: LibraryStore { LibraryStore(context: context) }
    private var visibleBeans: [Bean] {
        LibraryStore.searchBeans(
            LibraryStore.sortedBeans(beans), query: query, profiles: profiles, drinks: drinks
        )
    }

    @ViewBuilder
    private func beanCard(at index: Int) -> some View {
        let bean = visibleBeans[index]
        ZStack {
            Button {
                if managing == nil { opening = bean }
            } label: {
                BagCard(
                    bean: bean,
                    profileCount: profiles.filter { $0.beanIds.contains(bean.id) }.count,
                    artAspectRatio: BeanMasonryLayout.photoAspectRatio(at: index)
                )
            }
            .buttonStyle(.plain)
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.4).onEnded { _ in managing = bean }
            )
            if managing?.id == bean.id {
                BeanCardActions(
                    bean: bean,
                    onEdit: { managing = nil; editing = bean },
                    onFinish: {
                        store.toggleFinished(bean)
                        model.showToast(String(localized: bean.isFinished
                            ? "toast.bean.finished" : "toast.bean.reactivated"))
                        managing = nil
                    },
                    onFavorite: { store.toggleFavorite(bean) },
                    onDelete: { managing = nil; deleting = bean },
                    onCancel: { managing = nil }
                )
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                BrandHeader(isConnected: model.coordinator.isConnected)
                    .padding(.horizontal, 22)
                LargeTitle("beans.heading", subtitle: "beans.hint", trailing: AnyView(
                    Button { form.isPresented = true } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 30, weight: .light))
                            .foregroundStyle(Theme.accent)
                            .frame(width: 52, height: 52)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("beans.new")
                ))
                .padding(.horizontal, 22)

                ScrollView {
                    if showSearch {
                        HStack(spacing: 9) {
                            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                            TextField("beans.search.placeholder", text: $query)
                                .font(.system(size: 15))
                            if !query.isEmpty {
                                Button { query = "" } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted)
                                }
                            }
                            Button {
                                showSearch = false
                                query = ""
                            } label: {
                                Image(systemName: "chevron.down").foregroundStyle(Theme.muted)
                                    .frame(width: 32, height: 32)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("beans.search.close")
                        }
                        .padding(13)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 13))
                        .padding(.horizontal, 22)
                        .padding(.bottom, 14)
                    }

                    if visibleBeans.isEmpty {
                        PrototypeEmptyState(
                            icon: "leaf",
                            titleKey: query.isEmpty ? "beans.empty.title" : "beans.noResults.title",
                            messageKey: query.isEmpty ? "beans.empty" : "beans.noResults"
                        )
                        .padding(.top, 50)
                    } else {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(BeanMasonryLayout.columnIndices(count: visibleBeans.count), id: \.self) { column in
                                LazyVStack(spacing: 12) {
                                    ForEach(column, id: \.self) { index in
                                        beanCard(at: index)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 22)
                    }
                }
                .refreshable { withAnimation { showSearch = true } }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if managing != nil { managing = nil }
            }
            .background(Theme.bg.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
            .accessibilityIdentifier("screen.beans")
            .navigationBarHidden(true)
            .navigationDestination(item: $opening) { bean in
                BeanDetailView(bean: bean, model: model)
            }
            .sheet(isPresented: Bindable(form).isPresented, onDismiss: {
                if showSavedToast {
                    model.showToast(String(localized: "toast.bean.saved"))
                    showSavedToast = false
                }
            }) {
                BeanFormView(form: form, store: store) {
                    showSavedToast = true
                }
            }
            .sheet(item: $editing) { bean in
                BeanEditorSheet(bean: bean, store: store)
            }
            .sheet(isPresented: Binding(
                get: { deleting != nil },
                set: { if !$0 { deleting = nil } }
            )) {
                PrototypeConfirmationSheet(
                    title: "beans.delete.title", message: "beans.delete.message", confirmation: "action.delete"
                ) {
                    if let deleting { store.deleteBean(deleting) }
                }
            }
        }
    }
}

private struct BeanCardActions: View {
    let bean: Bean
    let onEdit: () -> Void
    let onFinish: () -> Void
    let onFavorite: () -> Void
    let onDelete: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            HStack(spacing: 2) {
                BeanCardActionButton(title: "action.edit", icon: "square.and.pencil", action: onEdit)
                BeanCardActionButton(
                    title: bean.isFinished ? "action.reactivate" : "action.finish",
                    icon: "checkmark", action: onFinish
                )
                BeanCardActionButton(
                    title: bean.isFavorite ? "beans.unfavorite" : "beans.favorite",
                    icon: bean.isFavorite ? "heart.fill" : "heart", action: onFavorite,
                    tint: bean.isFavorite ? Theme.accentDark : Theme.ink
                )
            }
            Spacer()
            Button("action.cancel", action: onCancel)
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, minHeight: 44)
                .buttonStyle(.plain)
        }
        .padding(EdgeInsets(top: 44, leading: 8, bottom: 0, trailing: 8))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            Button(action: onDelete) {
                Image(systemName: "trash")
                    .foregroundStyle(Color.oklch(0.76, 0.16, 25))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("beans.delete.named \(bean.name)")
            .padding(3)
        }
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 16).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 16).fill(Theme.beanActionsBg)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bean.card.actions")
        .onKeyPress(.escape) {
            onCancel()
            return .handled
        }
    }
}

private struct BeanCardActionButton: View {
    let title: LocalizedStringKey
    let icon: String
    let action: () -> Void
    var tint: Color = Theme.ink

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 21))
                Text(title).font(.system(size: 11))
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct BeanBagArt: View {
    let bean: Bean

    var body: some View {
        if let image = BeanPhotoStore.image(named: bean.photoPath) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .clipped()
        } else {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(.black.opacity(0.16))
                    .frame(height: 9)
                    .padding(.horizontal, 8)
                    .padding(.top, 8)
                Spacer()
                VStack(spacing: 5) {
                    Text("COFFEE")
                        .font(.system(size: 7, weight: .semibold))
                        .tracking(2)
                    Text(bean.name.components(separatedBy: " · ").first ?? bean.name)
                        .font(.system(size: 12, weight: .bold))
                        .lineLimit(1)
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color(hex: bean.color), lineWidth: 1.5)
                        .frame(width: 15, height: 10)
                        .rotationEffect(.degrees(28))
                }
                .foregroundStyle(Color(hex: bean.color))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color(red: 0.94, green: 0.90, blue: 0.80))
                .padding(.horizontal, 16)
                Spacer()
            }
            .background(Color(hex: bean.color))
        }
    }
}

private struct BeanPhotoLayout: Layout {
    let aspectRatio: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGSize {
        let width = proposal.width ?? 0
        return CGSize(width: width, height: width / aspectRatio)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        subviews.first?.place(
            at: bounds.origin,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

private struct BagCard: View {
    let bean: Bean
    let profileCount: Int
    let artAspectRatio: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BeanPhotoLayout(aspectRatio: artAspectRatio) {
                ZStack(alignment: .topLeading) {
                    BeanBagArt(bean: bean)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        .grayscale(bean.isFinished ? 1 : 0)
                        .opacity(bean.isFinished ? 0.42 : 1)
                    if bean.isFinished {
                        Text("beans.finished")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 7))
                            .padding(8)
                    }
                }
            }
            .clipped()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("bean.photo")

            VStack(alignment: .leading, spacing: 0) {
                Text(bean.name)
                    .font(.system(size: 16, weight: .bold))
                    .lineLimit(2)
                Text(bean.roaster.isEmpty ? String(localized: "beans.noRoaster") : bean.roaster)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                    .padding(.top, 4)
                HStack(spacing: 5) {
                    Text("beans.profileCount \(profileCount)")
                        .foregroundStyle(Theme.muted)
                    Spacer()
                    if let rating = bean.rating {
                        Image(systemName: "star.fill")
                        Text("\(rating)")
                    }
                    if bean.isFavorite {
                        Image(systemName: "heart.fill").foregroundStyle(Theme.danger)
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(Theme.star)
                .frame(minHeight: 22)
                .padding(.top, 9)
            }
            .padding(EdgeInsets(top: 12, leading: 12, bottom: 13, trailing: 12))
            .opacity(bean.isFinished ? 0.58 : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

/// 豆子详情：关联配置管理与评分入口。
private struct BeanDetailView: View {
    @Bindable var bean: Bean
    @Bindable var model: AppModel
    @Environment(\.modelContext) private var context
    @Query(sort: \GrindProfile.createdAt) private var profiles: [GrindProfile]
    @Query private var drinks: [Drink]
    @State private var unlinking: GrindProfile?
    @State private var showLinkPicker = false
    @State private var openingProfile: GrindProfile?

    private var store: LibraryStore { LibraryStore(context: context) }
    private var linked: [GrindProfile] { profiles.filter { $0.beanIds.contains(bean.id) } }
    private var available: [GrindProfile] { profiles.filter { !$0.beanIds.contains(bean.id) } }

    private func drinkName(for profile: GrindProfile) -> String {
        drinks.first { $0.id == profile.drinkId }?.name ?? String(localized: "drinks.unnamed")
    }

    var body: some View {
        VStack(spacing: 0) {
            PrototypeTopBar(LocalizedStringKey(bean.name), trailing: AnyView(
                NavigationLink {
                    BeanRatingView(bean: bean)
                } label: {
                    Text("beans.rate")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.accentDark)
                        .frame(minWidth: 44, minHeight: 44)
                }
            ))
            .padding(.horizontal, 22)

            List {
                HStack {
                    Text("beans.profiles").font(.system(size: 18, weight: .bold))
                    Spacer()
                    Text("beans.profileCount \(linked.count)")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.muted)
                }
                .listRowBackground(Theme.bg)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 14, leading: 22, bottom: 10, trailing: 22))

                ForEach(linked) { profile in
                    Button {
                        guard let drink = drinks.first(where: { $0.id == profile.drinkId }) else { return }
                        model.selectProfile(profile, drink: drink)
                        openingProfile = profile
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: "\(drinkName(for: profile))：\(profile.name)")
                                    .font(.system(size: 16, weight: .semibold))
                                Text(verbatim: "\(profile.grind) · \(profile.motor) · \(profile.feed)")
                                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                        }
                        .padding(15)
                        .cardStyle()
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Theme.bg)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 5, leading: 22, bottom: 5, trailing: 22))
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { unlinking = profile } label: {
                            Label("action.unlink", systemImage: "link.badge.plus")
                        }
                    }
                }

                if linked.isEmpty {
                    PrototypeEmptyState(
                        icon: "cup.and.saucer",
                        titleKey: "beans.noProfiles.title",
                        messageKey: "beans.noProfiles"
                    )
                    .listRowBackground(Theme.bg)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 30, leading: 22, bottom: 12, trailing: 22))
                }

                Button { showLinkPicker = true } label: {
                    Label("beans.linkProfile", systemImage: "plus")
                        .foregroundStyle(Theme.accentDark)
                        .frame(minHeight: 52)
                }
                .listRowBackground(Theme.bg)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 5, leading: 22, bottom: 5, trailing: 22))
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .hidesPrototypeBottomNav()
        .navigationBarHidden(true)
        .navigationDestination(item: $openingProfile) { _ in
            ConfigParamsView(model: model)
        }
        .sheet(isPresented: $showLinkPicker) {
            ProfileLinkPicker(profiles: available, drinks: drinks) { profile in
                store.linkBean(bean, to: profile)
                showLinkPicker = false
            } onDone: { showLinkPicker = false }
        }
        .sheet(isPresented: Binding(
            get: { unlinking != nil }, set: { if !$0 { unlinking = nil } }
        )) {
            PrototypeConfirmationSheet(
                title: "profiles.unlink.title", message: "profiles.unlink.message", confirmation: "action.unlink"
            ) {
                if let unlinking { store.unlinkBean(bean, from: unlinking) }
            }
        }
    }
}

private struct BeanRatingView: View {
    let bean: Bean
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var rating: BeanRatingState

    init(bean: Bean) {
        self.bean = bean
        _rating = State(initialValue: BeanRatingState(bean: bean))
    }

    var body: some View {
        VStack(spacing: 0) {
            PrototypeTopBar("beans.rating")
                .padding(.horizontal, 22)
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(bean.name).font(.system(size: 26, weight: .bold))
                        Text(bean.roaster.isEmpty ? String(localized: "beans.noRoaster") : bean.roaster)
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.muted)
                    }
                    VStack(spacing: 12) {
                        Text("beans.overall").font(.system(size: 17, weight: .semibold))
                        Text("beans.overall.hint")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                        HStack(spacing: 10) {
                            ForEach(1...5, id: \.self) { star in
                                Button { rating.overall = star } label: {
                                    Image(systemName: star <= rating.overall ? "star.fill" : "star")
                                        .font(.system(size: 34))
                                        .foregroundStyle(star <= rating.overall ? Theme.star : Theme.muted)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("bean.overall.\(star)")
                                .accessibilityAddTraits(star == rating.overall ? .isSelected : [])
                            }
                        }
                        Text("\(rating.overall) / 5")
                            .font(.system(size: 42, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)

                    VStack(alignment: .leading, spacing: 18) {
                        Text("beans.taste").font(.system(size: 17, weight: .semibold))
                        Text("beans.taste.hint")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                        TasteScale(id: "taste.acidity", title: "taste.acidity", note: "taste.acidity.note", value: $rating.acidity)
                        TasteScale(id: "taste.sweetness", title: "taste.sweetness", note: "taste.sweetness.note", value: $rating.sweetness)
                        TasteScale(id: "taste.bitterness", title: "taste.bitterness", note: "taste.bitterness.note", value: $rating.bitterness)
                        TasteScale(id: "taste.astringency", title: "taste.astringency", note: "taste.astringency.note", value: $rating.astringency)
                    }

                    Button("beans.rating.save") {
                        LibraryStore(context: context).rateBean(
                            bean, overall: rating.overall, acidity: rating.acidity, sweetness: rating.sweetness,
                            bitterness: rating.bitterness, astringency: rating.astringency
                        )
                        dismiss()
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(rating.overall == 0)
                }
                .padding(22)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .hidesPrototypeBottomNav()
        .navigationBarHidden(true)
    }
}

private struct TasteScale: View {
    let id: String
    let title: LocalizedStringKey
    let note: LocalizedStringKey
    @Binding var value: Int

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14))
                Text(note).font(.system(size: 10)).foregroundStyle(Theme.muted)
            }
            .frame(width: 92, alignment: .leading)
            Spacer()
            ForEach(1...5, id: \.self) { number in
                Button { value = number } label: {
                    Text("\(number)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(number == value ? .black : Theme.muted)
                        .frame(width: 34, height: 34)
                        .background(number == value ? Theme.accent : Theme.surface, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("\(id).\(number)")
                .accessibilityAddTraits(number == value ? .isSelected : [])
            }
        }
    }
}

private struct ProfileLinkPicker: View {
    let profiles: [GrindProfile]
    let drinks: [Drink]
    let onSelect: (GrindProfile) -> Void
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            List(profiles) { profile in
                Button { onSelect(profile) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            let drinkName = drinks.first { $0.id == profile.drinkId }?.name
                                ?? String(localized: "drinks.unnamed")
                            Text(verbatim: "\(drinkName)：\(profile.name)")
                                .font(.system(size: 16, weight: .semibold))
                            Text(verbatim: "\(profile.grind) · \(profile.motor) · \(profile.feed)")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Image(systemName: "plus").foregroundStyle(Theme.accentDark)
                    }
                    .frame(minHeight: 54)
                }
                .listRowBackground(Theme.surface)
                .listRowSeparatorTint(Theme.line)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.surface)
            .foregroundStyle(Theme.ink)
            .overlay {
                if profiles.isEmpty {
                    PrototypeEmptyState(icon: "checkmark.circle", titleKey: "profiles.allLinked.title", messageKey: "profiles.allLinked")
                }
            }
            .navigationTitle("beans.linkProfile")
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("action.done", action: onDone) } }
        }
        .prototypeSheet()
    }
}

private struct BeanPhotoField: View {
    @Binding var data: Data?
    var existingPath: String? = nil
    @State private var item: PhotosPickerItem?
    @State private var showSources = false
    @State private var showLibrary = false
    @State private var showCamera = false

    private var image: UIImage? {
        if let data { return UIImage(data: data) }
        return BeanPhotoStore.image(named: existingPath)
    }

    var body: some View {
        Button { showSources = true } label: {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, minHeight: 120, maxHeight: 160)
                    .clipped()
                    .accessibilityLabel("beans.photo.preview")
            } else {
                Label("beans.photo.add", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: 76)
            }
        }
        .buttonStyle(.plain)
        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 13))
        .confirmationDialog("beans.photo.add", isPresented: $showSources) {
            Button("beans.photo.camera") { showCamera = true }
                .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            Button("beans.photo.library") { showLibrary = true }
            Button("action.cancel", role: .cancel) {}
        }
        .photosPicker(isPresented: $showLibrary, selection: $item, matching: .images)
        .fullScreenCover(isPresented: $showCamera) {
            CameraPhotoPicker { data = $0 }.ignoresSafeArea()
        }
        .onChange(of: item) { _, newItem in
            guard let newItem else { return }
            Task {
                if let loaded = try? await newItem.loadTransferable(type: Data.self) {
                    data = loaded
                }
            }
        }
        .onChange(of: data) { _, newData in
            if newData == nil { item = nil }
        }
    }
}

private struct CameraPhotoPicker: UIViewControllerRepresentable {
    let onCapture: (Data) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCapture: onCapture) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture: (Data) -> Void

        init(onCapture: @escaping (Data) -> Void) {
            self.onCapture = onCapture
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.9) {
                onCapture(data)
            }
            picker.dismiss(animated: true)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            picker.dismiss(animated: true)
        }
    }
}

private struct BeanFormView: View {
    @Bindable var form: BeanFormState
    let store: LibraryStore
    let onSaved: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Text("beans.new").font(.system(size: 21, weight: .bold)).padding(.top, 12)
                Text("beans.form.description")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                BeanPhotoField(data: $form.draftPhotoData)
                VStack(alignment: .leading, spacing: 7) {
                    Text("beans.name.field").font(.system(size: 13, weight: .semibold))
                    TextField("beans.name.placeholder", text: $form.draftName).beanInputStyle()
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text("beans.roaster.field").font(.system(size: 13, weight: .semibold))
                    TextField("beans.roaster.placeholder", text: $form.draftRoaster).beanInputStyle()
                }
                Button("beans.save") {
                    if form.save(using: store) != nil { onSaved() }
                }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!form.canSave)
                Spacer()
            }
            .padding(22)
            .background(Theme.surface.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("action.done") { form.dismiss() } } }
        }
        .prototypeSheet()
    }
}

private struct BeanEditorSheet: View {
    let bean: Bean
    let store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var roaster = ""
    @State private var finished = false
    @State private var photoData: Data?

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Text("beans.edit").font(.system(size: 21, weight: .bold)).padding(.top, 12)
                Text("beans.form.description")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                BeanPhotoField(data: $photoData, existingPath: bean.photoPath)
                VStack(alignment: .leading, spacing: 7) {
                    Text("beans.name.field").font(.system(size: 13, weight: .semibold))
                    TextField("beans.name.placeholder", text: $name).beanInputStyle()
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text("beans.roaster.field").font(.system(size: 13, weight: .semibold))
                    TextField("beans.roaster.placeholder", text: $roaster).beanInputStyle()
                }
                Toggle(isOn: $finished) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("beans.used.label")
                        Text("beans.used.hint").font(.system(size: 11)).foregroundStyle(Theme.muted)
                    }
                }
                .tint(Theme.accent)
                Button("beans.saveChanges") {
                    store.updateBean(
                        bean, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                        roaster: roaster.trimmingCharacters(in: .whitespacesAndNewlines), isFinished: finished
                    )
                    if let photoData {
                        store.updateBeanPhoto(bean, data: photoData, in: BeanPhotoStore.defaultDirectory)
                    }
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer()
            }
            .padding(22)
            .background(Theme.surface.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
            .onAppear { name = bean.name; roaster = bean.roaster; finished = bean.isFinished }
        }
        .prototypeSheet()
    }
}

private extension View {
    func beanInputStyle() -> some View {
        self
            .font(.system(size: 16))
            .padding(15)
            .background(Theme.bg, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(Theme.line))
    }
}

private extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
