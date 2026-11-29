import SwiftUI
import PhotosUI
import UIKit

/// 内置饮品图库：直接选择，不进入自定义图片裁剪流程。
struct DrinkDefaultImagePicker: View {
    let onRestore: () -> Void
    let onSelect: (DrinkDefaultImage) -> Void
    let onCustomData: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var item: PhotosPickerItem?
    @State private var showLibrary = false
    @State private var showCamera = false
    @State private var cropSource: DrinkCropImageSource?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(DrinkDefaultImage.allCases, id: \.rawValue) { selection in
                        Button {
                            onSelect(selection)
                            dismiss()
                        } label: {
                            VStack(spacing: 8) {
                                if let image = selection.resourceImage {
                                    Image(uiImage: image)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(maxWidth: .infinity)
                                        .aspectRatio(1, contentMode: .fit)
                                        .clipShape(RoundedRectangle(cornerRadius: 14))
                                }
                                Text(LocalizedStringKey(selection.rawValue))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Theme.ink)
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.85)
                            }
                            .padding(7)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 17))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(LocalizedStringKey(selection.rawValue)))
                        .accessibilityIdentifier("drink.icon.option.\(selection.rawValue)")
                    }
                }
                .padding(20)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("drinks.icon.library")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Button { chooseLibrary() } label: {
                            Label("drinks.icon.photoLibrary", systemImage: "photo.on.rectangle")
                                .frame(maxWidth: .infinity, minHeight: 46)
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("drinks.icon.library")
                        Button { chooseCamera() } label: {
                            Label("drinks.icon.camera", systemImage: "camera")
                                .frame(maxWidth: .infinity, minHeight: 46)
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("drinks.icon.camera")
                        .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                    }
                    Button {
                        onRestore()
                        dismiss()
                    } label: {
                        Label("drinks.icon.restore", systemImage: "arrow.counterclockwise")
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("drinks.icon.restore")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(Theme.bg)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("action.cancel") { dismiss() }
                }
            }
        }
        .photosPicker(isPresented: $showLibrary, selection: $item, matching: .images)
        .fullScreenCover(isPresented: $showCamera) {
            CameraPhotoPicker { data in
                if let image = UIImage(data: data) {
                    cropSource = DrinkCropImageSource(image: image)
                }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $cropSource) { source in
            SquareCropView(image: source.image) { data in
                onCustomData(data)
                cropSource = nil
                dismiss()
            }
        }
        .onChange(of: item) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    cropSource = DrinkCropImageSource(image: image)
                }
            }
        }
        .prototypeSheet()
    }

    private func chooseLibrary() {
        if CommandLine.arguments.contains("-ui-testing-photo-library"),
           let image = DrinkDefaultImage.mocha.resourceImage {
            cropSource = DrinkCropImageSource(image: image)
        } else {
            showLibrary = true
        }
    }

    private func chooseCamera() {
        if CommandLine.arguments.contains("-ui-testing-camera"),
           let image = DrinkDefaultImage.mocha.resourceImage {
            cropSource = DrinkCropImageSource(image: image)
        } else {
            showCamera = true
        }
    }
}
