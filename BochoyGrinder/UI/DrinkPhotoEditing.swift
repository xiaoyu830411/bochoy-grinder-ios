import SwiftUI
import UIKit

struct CameraPhotoPicker: UIViewControllerRepresentable {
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
            if let image = info[.originalImage] as? UIImage,
               let data = image.jpegData(compressionQuality: 0.9) {
                onCapture(data)
            }
            picker.dismiss(animated: true)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            picker.dismiss(animated: true)
        }
    }
}

struct DrinkCropImageSource: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// 自定义饮品图片的方形裁剪页；确认前不向表单草稿写入任何数据。
struct SquareCropView: View {
    let image: UIImage
    let onConfirm: (Data) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var viewport: CGFloat = 300
    @State private var initialZoom: CGFloat?
    @State private var initialOffset: CGSize?

    var body: some View {
        VStack(spacing: 20) {
            Text("drinks.crop.title")
                .font(.system(size: 24, weight: .bold))
                .padding(.top, 20)
            Text("drinks.crop.hint")
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)

            GeometryReader { geometry in
                let side = min(geometry.size.width, geometry.size.height)
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: side, height: side)
                    .scaleEffect(zoom)
                    .offset(offset)
                    .frame(width: side, height: side)
                    .clipped()
                    .contentShape(Rectangle())
                    .gesture(dragGesture(viewport: side))
                    .simultaneousGesture(magnificationGesture(viewport: side))
                    .accessibilityIdentifier("drink.crop.preview")
                    .onAppear { viewport = side }
                    .onChange(of: side) { _, newSide in
                        viewport = newSide
                        offset = SquareCrop.clampedOffset(
                            offset, imageSize: image.size, viewport: newSide, zoom: zoom
                        )
                    }
            }
            .aspectRatio(1, contentMode: .fit)
            .padding(.horizontal, 22)

            HStack(spacing: 12) {
                Button("action.cancel") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                Button {
                    guard let data = SquareCrop.render(
                        image: image, viewport: viewport, zoom: zoom, offset: offset
                    ) else { return }
                    onConfirm(data)
                } label: {
                    Text("drinks.crop.confirm")
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("drink.crop.confirm")
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .navigationBarHidden(true)
    }

    private func dragGesture(viewport: CGFloat) -> some Gesture {
        DragGesture()
            .onChanged { value in
                if initialOffset == nil { initialOffset = offset }
                let start = initialOffset ?? .zero
                offset = SquareCrop.clampedOffset(
                    CGSize(
                        width: start.width + value.translation.width,
                        height: start.height + value.translation.height
                    ),
                    imageSize: image.size,
                    viewport: viewport,
                    zoom: zoom
                )
            }
            .onEnded { _ in initialOffset = nil }
    }

    private func magnificationGesture(viewport: CGFloat) -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                if initialZoom == nil { initialZoom = zoom }
                zoom = min(max((initialZoom ?? 1) * value, 1), 5)
                offset = SquareCrop.clampedOffset(
                    offset, imageSize: image.size, viewport: viewport, zoom: zoom
                )
            }
            .onEnded { _ in initialZoom = nil }
    }
}
