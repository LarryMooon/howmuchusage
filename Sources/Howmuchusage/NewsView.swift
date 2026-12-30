import SwiftUI
import UsageCore

/// Shown once under the menu bar item after an update that adds something to
/// see: the cat house, already lived in, and the styles to pick from.
struct NewsView: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var settings: AppSettings
    let onClose: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(UIText.t("고양이 집이 생겼어요", "Meet the cat house"))
                    .font(.system(size: 14, weight: .bold))
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.borderless)
                    .help(UIText.t("닫기", "Close"))
                    .accessibilityLabel(UIText.t("닫기", "Close"))
            }
            HouseView(sessions: store.houseSessions, kinds: settings.houseKinds,
                      look: settings.menuBarStyle.runnerLook ?? .silhouette, still: settings.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, easy: store.takesItEasy)
                .padding(.horizontal, -16)
            Text(UIText.t("일하는 세션은 놀고, 쉬는 세션은 자요. 서브에이전트는 아깽이가 되어 따라다녀요. 메뉴바를 누르면 볼 수 있고, 제목을 끌어내면 항상 위에 뜨는 창이 돼요.",
                          "Working sessions play, resting ones sleep, and subagents follow along as kittens. Click the menu bar item to visit, or drag the title out for a window that stays on top."))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            StylePicker(settings: settings)
            HStack {
                Spacer()
                Button(UIText.t("완료", "Done"), action: onClose).keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(width: 320)
        .background(Color(cgColor: HouseTheme(dark: colorScheme == .dark, look: .silhouette).tone(0)).padding(-80))
    }
}
