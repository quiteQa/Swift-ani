import Nuke
import NukeUI
import SwiftUI

/// Nuke-backed async image view with optional NSFW blur mask and rounded clipping.
public struct AniAsyncImage: View {
    public let url: URL?
    public let contentMode: ContentMode
    public let blurNSFW: Bool

    public init(url: URL?, contentMode: ContentMode = .fill, blurNSFW: Bool = false) {
        self.url = url
        self.contentMode = contentMode
        self.blurNSFW = blurNSFW
    }

    public init(urlString: String?, contentMode: ContentMode = .fill, blurNSFW: Bool = false) {
        self.url = urlString.flatMap(URL.init(string:))
        self.contentMode = contentMode
        self.blurNSFW = blurNSFW
    }

    public var body: some View {
        LazyImage(url: url) { state in
            if let image = state.image {
                image
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .blur(radius: blurNSFW ? 20 : 0)
            } else if state.error != nil {
                Rectangle()
                    .fill(Color.secondary.opacity(0.15))
                    .overlay {
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                    }
            } else {
                Rectangle()
                    .fill(Color.secondary.opacity(0.12))
            }
        }
        .pipeline(AniDesignTokens.defaultImagePipeline)
        .overlay {
            if blurNSFW {
                Label("NSFW", systemImage: "eye.slash")
                    .font(.caption.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
            }
        }
    }
}
