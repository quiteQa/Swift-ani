import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Interactive touch gesture surface mounted above the video & danmaku layers:
/// - Tap: toggle controller chrome
/// - Double-tap: toggle play/pause
/// - Horizontal drag: scrub playback position
/// - Left vertical drag: adjust screen brightness (iOS) with HUD overlay
/// - Right vertical drag: adjust player volume with HUD overlay
/// - Long press: temporary fast-forward (`fastForwardSpeed`)
public struct PlayerGestureOverlayView: View {
    public let isLocked: Bool
    public let fastForwardSpeed: Float
    public let currentVolume: () -> Float
    public let onSingleTap: () -> Void
    public let onDoubleTap: () -> Void
    public let onSeekCommit: (_ deltaSeconds: Double) -> Void
    public let onVolumeSet: (_ volume: Float) -> Void
    public let onFastForwardChanged: (_ active: Bool) -> Void

    @State private var activeGesture: ActiveGesture = .none
    @State private var seekDeltaSeconds: Double = 0
    @State private var isFastForwarding = false
    @State private var initialBrightness: CGFloat = 0.5
    @State private var currentBrightnessHUD: Double = 0.5
    @State private var initialVolume: Float = 1.0
    @State private var currentVolumeHUD: Float = 1.0

    private enum ActiveGesture {
        case none
        case horizontalSeek
        case leftBrightness
        case rightVolume
    }

    public init(
        isLocked: Bool,
        fastForwardSpeed: Float = 2.5,
        currentVolume: @escaping () -> Float = { 1.0 },
        onSingleTap: @escaping () -> Void,
        onDoubleTap: @escaping () -> Void,
        onSeekCommit: @escaping (_ deltaSeconds: Double) -> Void,
        onVolumeSet: @escaping (_ volume: Float) -> Void,
        onFastForwardChanged: @escaping (_ active: Bool) -> Void
    ) {
        self.isLocked = isLocked
        self.fastForwardSpeed = fastForwardSpeed
        self.currentVolume = currentVolume
        self.onSingleTap = onSingleTap
        self.onDoubleTap = onDoubleTap
        self.onSeekCommit = onSeekCommit
        self.onVolumeSet = onVolumeSet
        self.onFastForwardChanged = onFastForwardChanged
    }

    public var body: some View {
        GeometryReader { proxy in
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard !isLocked else { return }
                    onDoubleTap()
                }
                .onTapGesture(count: 1) {
                    onSingleTap()
                }
                .onLongPressGesture(minimumDuration: 0.55, maximumDistance: 14) {
                    guard !isLocked, activeGesture == .none, !isFastForwarding else { return }
                    isFastForwarding = true
                    onFastForwardChanged(true)
                } onPressingChanged: { pressing in
                    if !pressing && isFastForwarding {
                        isFastForwarding = false
                        onFastForwardChanged(false)
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 14)
                        .onChanged { value in
                            guard !isLocked else { return }
                            if isFastForwarding {
                                isFastForwarding = false
                                onFastForwardChanged(false)
                            }
                            if activeGesture == .none {
                                if abs(value.translation.width) > abs(value.translation.height) {
                                    activeGesture = .horizontalSeek
                                } else if value.startLocation.x < proxy.size.width / 2 {
                                    activeGesture = .leftBrightness
                                    #if os(iOS)
                                    initialBrightness = UIScreen.main.brightness
                                    currentBrightnessHUD = Double(initialBrightness)
                                    #endif
                                } else {
                                    activeGesture = .rightVolume
                                    initialVolume = currentVolume()
                                    currentVolumeHUD = initialVolume
                                }
                            }

                            switch activeGesture {
                            case .horizontalSeek:
                                let ratio = value.translation.width / max(proxy.size.width, 1)
                                seekDeltaSeconds = Double(ratio) * 90.0
                            case .leftBrightness:
                                #if os(iOS)
                                let delta = -value.translation.height / max(proxy.size.height, 1)
                                let clamped = min(1, max(0, initialBrightness + delta))
                                UIScreen.main.brightness = clamped
                                currentBrightnessHUD = Double(clamped)
                                #endif
                            case .rightVolume:
                                let delta = Float(-value.translation.height / max(proxy.size.height, 1))
                                let clamped = min(1, max(0, initialVolume + delta))
                                currentVolumeHUD = clamped
                                onVolumeSet(clamped)
                            case .none:
                                break
                            }
                        }
                        .onEnded { _ in
                            if activeGesture == .horizontalSeek && abs(seekDeltaSeconds) >= 1 {
                                onSeekCommit(seekDeltaSeconds)
                            }
                            activeGesture = .none
                            seekDeltaSeconds = 0
                        }
                )
                .overlay(alignment: .center) {
                    if activeGesture == .horizontalSeek {
                        let sign = seekDeltaSeconds >= 0 ? "+" : ""
                        HStack(spacing: 8) {
                            Image(systemName: seekDeltaSeconds >= 0 ? "goforward" : "gobackward")
                                .font(.subheadline.weight(.semibold))
                            Text("\(sign)\(Int(seekDeltaSeconds))s")
                                .font(.headline.weight(.semibold).monospacedDigit())
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .modifier(PlayerGestureHUDChrome())
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                    } else if activeGesture == .leftBrightness {
                        levelHUD(
                            systemImage: currentBrightnessHUD > 0.5 ? "sun.max.fill" : "sun.min.fill",
                            fraction: currentBrightnessHUD
                        )
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                    } else if activeGesture == .rightVolume {
                        levelHUD(
                            systemImage: volumeIconName(for: currentVolumeHUD),
                            fraction: Double(currentVolumeHUD)
                        )
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                    } else if isFastForwarding {
                        HStack(spacing: 6) {
                            Image(systemName: "forward.fill")
                                .font(.caption.weight(.bold))
                            Text(String(format: "%.1fx 倍速播放", fastForwardSpeed))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .modifier(PlayerGestureHUDChrome())
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.16), value: activeGesture == .none && !isFastForwarding)
        }
    }

    private func volumeIconName(for volume: Float) -> String {
        if volume <= 0.01 { return "speaker.slash.fill" }
        if volume < 0.35 { return "speaker.wave.1.fill" }
        if volume < 0.7 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private func levelHUD(systemImage: String, fraction: Double) -> some View {
        let clamped = min(max(fraction, 0), 1)
        return HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .frame(width: 20)
            GeometryReader { barGeo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.24))
                    Capsule()
                        .fill(Color.white)
                        .frame(width: max(6, barGeo.size.width * clamped))
                }
            }
            .frame(width: 112, height: 6)
            Text("\(Int(round(clamped * 100)))%")
                .font(.caption.weight(.semibold).monospacedDigit())
                .frame(width: 38, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .modifier(PlayerGestureHUDChrome())
    }
}

private struct PlayerGestureHUDChrome: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content
                .foregroundStyle(.white)
                .glassEffect(.regular, in: Capsule())
                .environment(\.colorScheme, .dark)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .foregroundStyle(.white)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
            .environment(\.colorScheme, .dark)
    }
}
