import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(UIKit)
import UIKit
#endif

/// Reference-counted background keep-alive controller designed for sideloaded iOS builds.
/// Combines `UIApplication.beginBackgroundTask` with an optional low-power silent audio loop
/// (`.mixWithOthers`) so active BT/offline downloads remain connected while the app is backgrounded.
@MainActor
@Observable
public final class BackgroundKeepAliveManager {
    public private(set) var activeReasons: Set<String> = []
    public private(set) var isRunning = false
    public var allowSilentAudioKeepAlive: Bool = false {
        didSet {
            refreshState()
        }
    }

    #if canImport(AVFoundation) && os(iOS)
    @ObservationIgnored private var silentPlayer: AVAudioPlayer?
    #endif
    #if canImport(UIKit)
    @ObservationIgnored private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    #endif

    public init() {}

    public func begin(reason: String) {
        activeReasons.insert(reason)
        refreshState()
    }

    public func end(reason: String) {
        activeReasons.remove(reason)
        refreshState()
    }

    public func stopAll() {
        activeReasons.removeAll()
        refreshState()
    }

    private func refreshState() {
        if activeReasons.isEmpty {
            stopKeepAlive()
        } else {
            startKeepAlive()
        }
    }

    private func startKeepAlive() {
        isRunning = true

        #if canImport(UIKit)
        if backgroundTaskID == .invalid {
            backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "org.animeko.download.keepalive") { [weak self] in
                Task { @MainActor [weak self] in
                    self?.endBackgroundTaskOnly()
                }
            }
        }
        #endif

        #if canImport(AVFoundation) && os(iOS)
        if allowSilentAudioKeepAlive {
            if silentPlayer == nil {
                do {
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                    try session.setActive(true)

                    let wavData = Self.makeSilentWAVData(durationSeconds: 1.0, sampleRate: 8_000)
                    let player = try AVAudioPlayer(data: wavData)
                    player.numberOfLoops = -1
                    player.volume = 0.0
                    player.prepareToPlay()
                    player.play()
                    silentPlayer = player
                } catch {
                    NSLog("Silent audio keep-alive failed to start: %@", error.localizedDescription)
                }
            }
        } else {
            silentPlayer?.stop()
            silentPlayer = nil
        }
        #endif
    }

    private func stopKeepAlive() {
        isRunning = false
        #if canImport(AVFoundation) && os(iOS)
        silentPlayer?.stop()
        silentPlayer = nil
        #endif
        #if canImport(UIKit)
        endBackgroundTaskOnly()
        #endif
    }

    #if canImport(UIKit)
    private func endBackgroundTaskOnly() {
        if backgroundTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTaskID)
            backgroundTaskID = .invalid
        }
    }
    #endif

    /// Generates a minimal 16-bit mono PCM silent WAV buffer in memory.
    private static func makeSilentWAVData(durationSeconds: Double, sampleRate: UInt32) -> Data {
        let numSamples = UInt32(Double(sampleRate) * durationSeconds)
        let dataSize = numSamples * 2
        let fileSize = 36 + dataSize

        var data = Data()
        data.append("RIFF".data(using: .ascii)!)
        data.append(littleEndian: fileSize)
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!)
        data.append(littleEndian: UInt32(16)) // PCM chunk size
        data.append(littleEndian: UInt16(1))  // AudioFormat = PCM
        data.append(littleEndian: UInt16(1))  // Mono
        data.append(littleEndian: sampleRate)
        data.append(littleEndian: sampleRate * 2) // ByteRate
        data.append(littleEndian: UInt16(2))  // BlockAlign
        data.append(littleEndian: UInt16(16)) // BitsPerSample
        data.append("data".data(using: .ascii)!)
        data.append(littleEndian: dataSize)
        data.append(Data(count: Int(dataSize)))
        return data
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(littleEndian value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
