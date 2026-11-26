import SwiftUI

/// 准备页：参数已装填、磨豆机尚未启动；Dirty 警示 + 从左向右滑动启动（轻点无效）。
struct ReadyView: View {

    let model: AppModel

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Spacer()
                Image(systemName: "gearshape.2")
                    .font(.system(size: 56))
                    .foregroundStyle(.tint)
                Text("ready.notice")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                if model.editState.isDirty {
                    Label("state.dirty", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                Spacer()
                SlideToStart {
                    Task { await model.coordinator.start() }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 40)
            }
            .navigationTitle("ready.title")
        }
        .presentationDetents([.medium, .large])
    }
}

/// 滑动启动控件：拖过 72% 阈值才触发，否则回弹（与设计文档 §3 一致）。
struct SlideToStart: View {

    let action: () -> Void
    @State private var offset: CGFloat = 0
    private let thumbSize: CGFloat = 56

    var body: some View {
        GeometryReader { geometry in
            let trackWidth = geometry.size.width
            let maxOffset = trackWidth - thumbSize - 8
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.tint.opacity(0.2))
                    .frame(height: thumbSize + 8)
                Text("action.slideToStart")
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(.secondary)
                Circle()
                    .fill(.tint)
                    .frame(width: thumbSize, height: thumbSize)
                    .overlay(Image(systemName: "arrow.right").foregroundStyle(.white))
                    .offset(x: 4 + offset)
                    .gesture(
                        DragGesture()
                            .onChanged { gesture in
                                offset = min(max(gesture.translation.width, 0), maxOffset)
                            }
                            .onEnded { _ in
                                if offset >= maxOffset * 0.72 {
                                    action()
                                }
                                withAnimation(.spring) { offset = 0 }
                            }
                    )
            }
        }
        .frame(height: thumbSize + 8)
    }
}
