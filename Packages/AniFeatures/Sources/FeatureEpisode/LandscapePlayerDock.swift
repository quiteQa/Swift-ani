import AniCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The transport bar and each menu level share a single bottom-trailing glass surface.
struct LandscapePlayerDock<Bar: View, MenuContent: View>: View {
    let page: LandscapePage?
    let available: CGSize
    @ViewBuilder let bar: () -> Bar
    @ViewBuilder let menu: () -> MenuContent

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Phase = .bar
    @State private var measuredHeight: CGFloat = 0
    private enum Phase { case bar, collapsed, menu }

    private var panelWidth: CGFloat {
        let wide = page == .source || page == .watchTogether || page == .captcha
        let preferred = wide ? 360.0 : min(max(available.width * 0.34, 256), 320)
        return min(available.width, preferred)
    }

    private var width: CGFloat {
        switch phase {
        case .bar: available.width
        case .collapsed: 48
        case .menu: panelWidth
        }
    }

    private var height: CGFloat {
        phase == .menu ? min(available.height, max(measuredHeight, 48)) : 48
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: phase == .menu ? 30 : 24, style: .continuous)
        Color.clear
            .frame(width: width, height: height)
            .overlay(alignment: .bottomTrailing) {
                bar()
                    .frame(width: available.width, height: 48)
                    .opacity(phase == .bar ? 1 : 0)
                    .allowsHitTesting(page == nil && phase == .bar)
                    .accessibilityHidden(page != nil || phase != .bar)
            }
            .overlay(alignment: .topTrailing) {
                if let page {
                    menu()
                        .frame(width: panelWidth)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { value in
                            guard value > 0 else { return }
                            measuredHeight = value
                        }
                        .frame(width: panelWidth, height: available.height, alignment: .top)
                        .id(page)
                        .allowsHitTesting(phase == .menu)
                        .opacity(phase == .menu ? 1 : 0)
                        .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.94, anchor: .topTrailing)))
                }
            }
            .clipShape(shape)
            .contentShape(shape)
            .modifier(PlayerGlassChrome(shape: shape, interactive: false))
            .background(alignment: .bottom) {
                if phase == .menu, page?.parent != nil {
                    UnevenRoundedRectangle(bottomLeadingRadius: 26, bottomTrailingRadius: 26)
                        .fill(.white.opacity(0.20))
                        .frame(height: 35)
                        .padding(.horizontal, 9)
                        .offset(y: 5)
                        .mask(alignment: .bottom) { Rectangle().frame(height: 14).offset(y: 5) }
                        .allowsHitTesting(false)
                }
            }
            .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
            .animation(reduceMotion ? nil : .smooth(duration: 0.26), value: measuredHeight)
            .animation(reduceMotion ? nil : .smooth(duration: 0.26), value: page)
            .task(id: page != nil) {
                let target: Phase = page == nil ? .bar : .menu
                guard target != phase else { return }
                guard !reduceMotion else { phase = target; return }
                withAnimation(.easeIn(duration: 0.16)) { phase = .collapsed }
                do { try await Task.sleep(for: .milliseconds(155)) } catch { return }
                guard !Task.isCancelled else { return }
                withAnimation(.spring(duration: 0.29, bounce: 0.12)) { phase = target }
            }
    }
}

struct LandscapePlayerStatus: View {
    #if canImport(UIKit)
    @State private var monitoring = false
    @MainActor private static var observers = 0
    @MainActor private static var restoreMonitoring = false
    #endif

    var body: some View {
        TimelineView(.everyMinute) { tick in
            HStack(spacing: 7) {
                Text(tick.date, style: .time)
                #if canImport(UIKit)
                if monitoring {
                    let device = UIDevice.current
                    let level = device.batteryLevel
                    if level >= 0 {
                        let percent = Int((level * 100).rounded())
                        let bucket = min(100, max(0, Int((level * 4).rounded()) * 25))
                        let charging = device.batteryState == .charging
                        Text("\(percent)%")
                        Image(systemName: charging ? "battery.100percent.bolt" : "battery.\(bucket)percent")
                            .foregroundStyle(charging ? Color.green : level < 0.2 ? .red : .white)
                            .accessibilityHidden(true)
                    }
                }
                #endif
            }
            .font(.caption.weight(.semibold).monospacedDigit())
            .shadow(color: .black.opacity(0.7), radius: 2, y: 1)
        }
        #if canImport(UIKit)
        .onAppear {
            guard !monitoring else { return }
            if Self.observers == 0 {
                Self.restoreMonitoring = UIDevice.current.isBatteryMonitoringEnabled
                UIDevice.current.isBatteryMonitoringEnabled = true
            }
            Self.observers += 1
            monitoring = true
        }
        .onDisappear {
            guard monitoring else { return }
            monitoring = false
            Self.observers -= 1
            if Self.observers == 0 { UIDevice.current.isBatteryMonitoringEnabled = Self.restoreMonitoring }
        }
        #endif
    }
}

enum LandscapePage: String, Identifiable {
    case root, more, loadSubtitle, audio, source, episodes, download, sourceDownload
    case settings, skip, subtitleStyle, subtitleTracks, danmaku, watchTogether, enhancement
    case screenshot, captcha, browseSources

    var id: Self { self }

    var parent: Self? {
        switch self {
        case .root, .screenshot, .captcha: nil
        case .more, .loadSubtitle, .audio: .root
        case .source, .episodes, .settings, .download, .danmaku, .watchTogether: .more
        case .skip, .subtitleStyle, .enhancement: .settings
        case .subtitleTracks: .loadSubtitle
        case .sourceDownload, .browseSources: .source
        }
    }

    var label: (title: String, icon: String) {
        let item: (String, String) = switch self {
        case .root: ("player_more_controls", "gearshape")
        case .more: ("settings_media_source_more", "ellipsis.circle")
        case .loadSubtitle: ("player_menu_load_subtitle", "captions.bubble")
        case .audio: ("video_player_audio_track", "waveform")
        case .source: ("player_change_source", "play.tv")
        case .browseSources: ("media_selector_sources", "list.bullet")
        case .episodes: ("video_player_select_episode", "list.bullet")
        case .download, .sourceDownload: ("episode_download_title", "arrow.down.to.line")
        case .settings: ("player_playback_settings", "slider.horizontal.3")
        case .skip: ("player_menu_skip", "forward.end")
        case .subtitleStyle: ("player_menu_subtitle_style", "textformat.size")
        case .subtitleTracks: ("player_menu_subtitle_tracks", "captions.bubble")
        case .danmaku: ("player_menu_danmaku", "text.bubble")
        case .watchTogether: ("watch_together_title", "person.2")
        case .enhancement: ("video_player_video_enhancement", "sparkles")
        case .screenshot: ("video_player_screenshot", "camera")
        case .captcha: ("player_web_verification", "checkmark.shield")
        }
        return (AniL10n.string(forKey: item.0), item.1)
    }
}
