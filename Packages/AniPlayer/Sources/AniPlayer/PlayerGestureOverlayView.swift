import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Interactive touch gesture surface mounted above the video & danmaku layers:
/// - Tap: toggle controller chrome
/// - Double-tap: toggle play/pause
/// - Horizontal drag: scrub playback position
/// - Left vertical drag: adjust screen brightness (iOS)
/// - Right vertical drag: adjust player volume
/// - Long press: temporary fast-forward (`fastForwardSpeed`)
public struct PlayerGestureOverlayView: View {
    public let isLocked: Bool
    public let fastForwardSpeed: Float
    public let onSingleTap: () -> Void
    public let onDoubleTap: () -> Void
    public let onSeekCommit: (_ deltaSeconds: Double) -> Void
    public let onVolumeDelta: (_ delta: Float) -> Void
    public let onFastForwardChanged: (_ active: Bool) -> Void

    @State private var activeGesture: ActiveGesture = .none
    @State private var seekDeltaSeconds: Double = 0
    @State private var isFastForwarding = false
    @State private var initialBrightness: CGFloat = 0.5

    private enum ActiveGesture {
        case none
        case horizontalSeek
        case leftBrightness
        case rightVolume
    }

    public init(
        isLocked: Bool,
        fastForwardSpeed: Float = 2.5,
        onSingleTap: @escaping () -> Void,
        onDoubleTap: @escaping () -> Void,
        onSeekCommit: @escaping (_ deltaSeconds: Double) -> Void,
        onVolumeDelta: @escaping (_ delta: Float) -> Void,
        onFastForwardChanged: @escaping (_ active: Bool) -> Void
    ) {
        self.isLocked = isLocked
        self.fastForwardSpeed = fastForwardSpeed
        self.onSingleTap = onSingleTap
        self.onDoubleTap = onDoubleTap
        self.onSeekCommit = onSeekCommit
        self.onVolumeDelta = onVolumeDelta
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
                .onLongPressGesture(minimumDuration: 0.45, pressing: { pressing in
                    guard !isLocked else { return }
                    if pressing && !isFastForwarding {
                        isFastForwarding = true
                        onFastForwardChanged(true)
                    } else if !pressing && isFastForwarding {
                        isFastForwarding = false
                        onFastForwardChanged(false)
                    }
                }, perform: {})
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            guard !isLocked else { return }
                            if activeGesture == .none {
                                if abs(value.translation.width) > abs(value.translation.height) {
                                    activeGesture = .horizontalSeek
                                } else if value.startLocation.x < proxy.size.width / 2 {
                                    activeGesture = .leftBrightness
                                    #if os(iOS)
                                    initialBrightness = UIScreen.main.brightness
                                    #endif
                                } else {
                                    activeGesture = .rightVolume
                                }
                            }

                            switch activeGesture {
                            case .horizontalSeek:
                                let ratio = value.translation.width / max(proxy.size.width, 1)
                                seekDeltaSeconds = Double(ratio) * 90.0
                            case .leftBrightness:
                                #if os(iOS)
                                let delta = -value.translation.height / max(proxy.size.height, 1)
                                UIScreen.main.brightness = min(1, max(0, initialBrightness + delta))
                                #endif
                            case .rightVolume:
                                let delta = Float(-value.translation.height / max(proxy.size.height, 1))
                                onVolumeDelta(delta)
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
}
