import SwiftUI

/// 首次真实使用前的安全提醒；确认只记录内容版本，不作为隐私或蓝牙授权。
struct SafetyUseView: View {
    let store: SafetyUseAcknowledgmentStore

    var body: some View {
        VStack(spacing: 0) {
            LargeTitle("safety.title")
                .padding(.horizontal, 22)
            SafetyUseContentView()
            Button("safety.acknowledge") { store.acknowledge() }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("safety.acknowledge")
                .padding(.horizontal, 24)
                .padding(.bottom, 34)
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.safety")
        .interactiveDismissDisabled()
    }
}

/// 设置页与首次提醒共用同一份安全文案，避免两处内容漂移。
struct SafetyUseContentView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("safety.compatibility")
                    .font(.system(size: 14, weight: .medium))
                    .lineSpacing(6)
                    .foregroundStyle(Theme.accentDark)
                SafetyPoint(
                    icon: "eye", title: "safety.monitor.title", detail: "safety.monitor.body"
                )
                SafetyPoint(
                    icon: "antenna.radiowaves.left.and.right",
                    title: "safety.bluetooth.title", detail: "safety.bluetooth.body"
                )
                SafetyPoint(
                    icon: "hand.raised", title: "safety.stop.title", detail: "safety.stop.body"
                )
                SafetyPoint(
                    icon: "book.closed", title: "safety.manual.title", detail: "safety.manual.body"
                )
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
        }
        .accessibilityIdentifier("safety.content")
    }
}

private struct SafetyPoint: View {
    let icon: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.accentDark)
                .frame(width: 24)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                Text(detail)
                    .font(.system(size: 13))
                    .lineSpacing(5)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
