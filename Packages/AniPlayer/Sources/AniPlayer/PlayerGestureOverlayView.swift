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
                        Text("\(sign)\(Int(seekDeltaSeconds))s")
                            .font(.title3.bold().monospacedDigit())
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                            .foregroundStyle(.white)
                    } else if activeGesture == .leftBrightness {
                        levelHUD(
                            systemImage: "sun.max.fill",
                            fraction: currentBrightnessHUD
                        )
                    } else if activeGesture == .rightVolume {
                        levelHUD(
                            systemImage: currentVolumeHUD <= 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                            fraction: Double(currentVolumeHUD)
                        )
                    } else if isFastForwarding {
                        Label(String(format: "%.1fx", fastForwardSpeed), systemImage: "forward.fill")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                            .foregroundStyle(.white)
                    }
                }
        }
    }

    private func levelHUD(systemImage: String, fraction: Double) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.subheadline.bold())
            ProgressView(value: fraction)
                .frame(width: 96)
                .tint(.white)
            Text("\(Int(round(fraction * 100)))%")
                .font(.caption.bold().monospacedDigit())
                .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .foregroundStyle(.white)
    }
}
