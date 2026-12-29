import SwiftUI
import UsageCore

/// Shown once under the menu bar item after an update that adds something to
/// choose. Each choice previews itself and applies at once.
struct NewsView: View {
    @ObservedObject var settings: AppSettings
    let onClose: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(UIText.t("새 그림체가 생겼어요", "New looks for your menu bar"))
                    .font(.system(size: 14, weight: .bold))
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.borderless)
                    .help(UIText.t("닫기", "Close"))
                    .accessibilityLabel(UIText.t("닫기", "Close"))
            }
            Text(UIText.t("누르면 메뉴바에 바로 바뀌어요.", "Pick one and the menu bar changes right away."))
                .font(.system(size: 11)).foregroundStyle(.secondary)
            choice(.silhouette, detail: UIText.t("매끈하게 달리는 동물", "Animals that run smoothly"))
            choice(.line, detail: UIText.t("선으로만 그린 동물", "Drawn with a single line"))
            choice(.pals, detail: UIText.t("원래 있던 도트 친구", "The original pixel friends"))
            Text(UIText.t("친구 위에 마우스를 올려 두거나 Option을 누르고 클릭해 보세요. 나중에 ⚙ 설정에서 바꿀 수 있어요.",
                          "Rest the pointer on a pal, or Option-click it. You can switch any time in ⚙ Settings."))
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(UIText.t("완료", "Done"), action: onClose).keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private func choice(_ style: MenuBarStyle, detail: String) -> some View {
        let chosen = settings.menuBarStyle == style
        return Button { settings.menuBarStyle = style } label: {
            HStack(spacing: 10) {
                preview(style).frame(width: 124, height: 38)
                VStack(alignment: .leading, spacing: 1) {
                    Text(UIText.title(style)).font(.system(size: 12, weight: .semibold))
                    Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                if chosen { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(chosen ? 0.1 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(chosen ? Color.accentColor : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    @ViewBuilder private func preview(_ style: MenuBarStyle) -> some View {
        let dark = colorScheme == .dark
        TimelineView(.periodic(from: .now, by: settings.reduceMotion ? 3600 : RunnerStage.tick)) { timeline in
            let tick = settings.reduceMotion ? 0 : Int(timeline.date.timeIntervalSinceReferenceDate / RunnerStage.tick)
            if let look = style.runnerLook {
                Image(nsImage: RunnerImage.make(Self.picture(look, settings: settings, tick: tick), dark: dark, scale: 1.45))
            } else {
                HStack(spacing: 5) {
                    ForEach([Provider.claude, .codex], id: \.self) { provider in
                        Image(nsImage: PalImage.make(settings.pal(for: provider), provider: provider,
                                                     mood: PalMood(session: 78, weekly: 60, activity: 1, frame: tick / 4), stale: false, dark: dark))
                            .scaleEffect(x: (provider == .claude) == (settings.pal(for: provider) != .fox) ? -1 : 1)
                    }
                }
            }
        }
    }

    /// Runs, then sits, so both show.
    private static func picture(_ look: RunnerLook, settings: AppSettings, tick: Int) -> RunnerPicture {
        var picture = RunnerPicture(look: look)
        picture.figures = [Provider.claude, .codex].enumerated().map { index, provider in
            let running = ((tick + index * 22) / 44) % 2 == 0
            return .init(provider: provider, kind: settings.runner(for: provider), mood: PalMood(session: 100, weekly: index == 0 ? 80 : 60),
                         pose: running ? RunnerPose(move: .run, step: tick % 8) : RunnerPose(move: .sit, step: (tick / 4) % 12))
        }
        return picture
    }
}
