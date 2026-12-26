import SwiftUI

/// Lightweight toast notification message.
public struct ToastMessage: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let text: String
    public let systemImage: String?

    public init(id: UUID = UUID(), text: String, systemImage: String? = nil) {
        self.id = id
        self.text = text
        self.systemImage = systemImage
    }
}

/// Observable toast presenter mounted at the application root.
@MainActor
@Observable
public final class ToastCenter {
    public private(set) var current: ToastMessage?
    private var dismissTask: Task<Void, Never>?

    public init() {}

    public func show(_ text: String, systemImage: String? = nil, duration: Duration = .seconds(2.5)) {
        dismissTask?.cancel()
        let message = ToastMessage(text: text, systemImage: systemImage)
        current = message
        dismissTask = Task {
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, self.current?.id == message.id else { return }
            self.current = nil
        }
    }

    public func dismiss() {
        dismissTask?.cancel()
        current = nil
    }
}

public struct ToastOverlayView: View {
    public let toastCenter: ToastCenter

    public init(toastCenter: ToastCenter) {
        self.toastCenter = toastCenter
    }

    public var body: some View {
        VStack {
            Spacer()
            if let toast = toastCenter.current {
                HStack(spacing: 8) {
                    if let systemImage = toast.systemImage {
                        Image(systemName: systemImage)
                    }
                    Text(toast.text)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .shadow(radius: 8, y: 4)
                .padding(.bottom, 28)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.28), value: toastCenter.current)
        .allowsHitTesting(false)
    }
}

/// Reusable anime cover card used across Exploration, Search, and Collections.
public struct SubjectCoverCardView: View {
    public let title: String
    public let subtitle: String?
    public let imageURL: String?
    public let ratingText: String?
    public let rankBadge: Int?
    public let blurNSFW: Bool
    public let reserveSubtitleSpace: Bool

    public init(
        title: String,
        subtitle: String? = nil,
        imageURL: String?,
        ratingText: String? = nil,
        rankBadge: Int? = nil,
        blurNSFW: Bool = false,
        reserveSubtitleSpace: Bool = false
    ) {
        self.title = title
        self.subtitle = subtitle
        self.imageURL = imageURL
        self.ratingText = ratingText
        self.rankBadge = rankBadge
        self.blurNSFW = blurNSFW
        self.reserveSubtitleSpace = reserveSubtitleSpace
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.secondary.opacity(0.12)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay {
                    AniAsyncImage(urlString: imageURL, contentMode: .fill, blurNSFW: blurNSFW)
                }
                .clipped()
                .overlay(alignment: .topLeading) {
                    if let rankBadge {
                        Text("#\(rankBadge)")
                            .font(.caption2.bold().monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(rankColor(for: rankBadge), in: Capsule())
                            .padding(6)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let ratingText, !ratingText.isEmpty {
                        HStack(spacing: 2) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(.yellow)
                            Text(ratingText)
                                .font(.caption2.bold().monospacedDigit())
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color.black.opacity(0.68), in: Capsule())
                        .padding(6)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                )

            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if reserveSubtitleSpace {
                Text(" ")
                    .font(.caption2)
                    .lineLimit(1)
                    .opacity(0)
            }
        }
    }

    private func rankColor(for rank: Int) -> Color {
        switch rank {
        case 1: Color(red: 0.88, green: 0.65, blue: 0.14).opacity(0.92)
        case 2: Color(red: 0.56, green: 0.60, blue: 0.66).opacity(0.92)
        case 3: Color(red: 0.72, green: 0.44, blue: 0.24).opacity(0.92)
        default: Color.black.opacity(0.65)
        }
    }
}

/// Unified retryable load error card.
public struct LoadErrorCardView: View {
    public let message: String
    public let onRetry: () -> Void

    public init(message: String, onRetry: @escaping () -> Void) {
        self.message = message
        self.onRetry = onRetry
    }

    public var body: some View {
        ContentUnavailableView {
            Label("Load Failed", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("Retry", action: onRetry)
                .buttonStyle(.borderedProminent)
        }
    }
}

/// Compact pill chip for anime tags and filters.
public struct TagChipView: View {
    public let label: String
    public let count: Int?
    public let isSelected: Bool

    public init(label: String, count: Int? = nil, isSelected: Bool = false) {
        self.label = label
        self.count = count
        self.isSelected = isSelected
    }

    public var body: some View {
        HStack(spacing: 4) {
            Text(label)
            if let count {
                Text("\(count)")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            isSelected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12),
            in: Capsule()
        )
        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
    }
}
