import Nuke
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Fullscreen zoomable image viewer with pinch-to-zoom, pan, double-tap reset, and share/copy/save actions.
public struct AniImageViewer: View {
    public let url: URL
    public let onDismiss: () -> Void

    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var actionFeedback: String?
    @State private var feedbackDismissTask: Task<Void, Never>?

    public init(url: URL, onDismiss: @escaping () -> Void) {
        self.url = url
        self.onDismiss = onDismiss
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            AniAsyncImage(url: url, contentMode: .fit)
                .scaleEffect(scale)
                .offset(offset)
                .gesture(
                    MagnifyGesture()
                        .onChanged { value in
                            scale = max(1.0, min(lastScale * value.magnification, 5.0))
                        }
                        .onEnded { _ in
                            lastScale = scale
                            if scale <= 1.0 {
                                withAnimation(.spring(duration: 0.25)) {
                                    offset = .zero
                                    lastOffset = .zero
                                }
                            }
                        }
                )
                .simultaneousGesture(
                    DragGesture()
                        .onChanged { value in
                            guard scale > 1.0 else { return }
                            offset = CGSize(
                                width: lastOffset.width + value.translation.width,
                                height: lastOffset.height + value.translation.height
                            )
                        }
                        .onEnded { _ in
                            lastOffset = offset
                        }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(duration: 0.25)) {
                        if scale > 1.0 {
                            scale = 1.0
                            lastScale = 1.0
                            offset = .zero
                            lastOffset = .zero
                        } else {
                            scale = 2.5
                            lastScale = 2.5
                        }
                    }
                }
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 12) {
                #if canImport(UIKit)
                Button {
                    Task { @MainActor in
                        await copyImage()
                    }
                } label: {
                    toolbarIcon("doc.on.doc")
                }
                .accessibilityLabel("复制图片")

                Button {
                    Task { @MainActor in
                        await saveImageToPhotos()
                    }
                } label: {
                    toolbarIcon("square.and.arrow.down")
                }
                .accessibilityLabel("保存到相册")
                #endif

                ShareLink(item: url) {
                    toolbarIcon("square.and.arrow.up")
                }
                Button(action: onDismiss) {
                    toolbarIcon("xmark")
                }
            }
            .foregroundStyle(.white)
            .padding()
        }
        .overlay(alignment: .bottom) {
            if let actionFeedback {
                Text(actionFeedback)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 28)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .animation(.spring(duration: 0.25), value: actionFeedback)
        .onDisappear {
            feedbackDismissTask?.cancel()
        }
    }

    private func toolbarIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.body.weight(.semibold))
            .padding(10)
            .background(.ultraThinMaterial, in: Circle())
    }

    @MainActor
    private func showFeedback(_ message: String) {
        feedbackDismissTask?.cancel()
        withAnimation(.spring(duration: 0.25)) {
            actionFeedback = message
        }
        feedbackDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(duration: 0.25)) {
                actionFeedback = nil
            }
        }
    }

    #if canImport(UIKit)
    @MainActor
    private func copyImage() async {
        do {
            let image = try await AniDesignTokens.defaultImagePipeline.image(for: url)
            UIPasteboard.general.image = image
            showFeedback("已复制图片")
        } catch {
            showFeedback("复制失败")
        }
    }

    @MainActor
    private func saveImageToPhotos() async {
        do {
            let image = try await AniDesignTokens.defaultImagePipeline.image(for: url)
            UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
            showFeedback("已保存到相册")
        } catch {
            showFeedback("保存失败")
        }
    }
    #endif
}
