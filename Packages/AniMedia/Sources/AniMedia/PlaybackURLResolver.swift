import Foundation

/// Coalesces requests per source. Each caller owns only its own wait for a short-lived URL.
actor PlaybackURLResolver {
    private struct Key: Hashable {
        let token: String
        let channel: String?
    }

    private struct Pending {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<String, Error>]
    }

    private var cache: [Key: (url: String, expiry: ContinuousClock.Instant)] = [:]
    private var pending: [Key: Pending] = [:]

    func resolve(token: String, channel: String?, refresh: Bool = false,
                 fetch: @escaping @Sendable () async throws -> String) async throws -> String {
        try Task.checkCancellation()
        let key = Key(token: token, channel: channel)
        if refresh { cache[key] = nil }
        if let cached = cache[key], cached.expiry > .now { return cached.url }
        let waiter = UUID()
        let url: String = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if pending[key] != nil {
                    pending[key]?.waiters[waiter] = continuation
                    return
                }
                let id = UUID()
                let task = Task {
                    do {
                        try Task.checkCancellation()
                        let url = try await fetch()
                        finish(key, id: id, result: .success(url))
                    } catch {
                        finish(key, id: id, result: .failure(error))
                    }
                }
                pending[key] = Pending(id: id, task: task, waiters: [waiter: continuation])
            }
        } onCancel: {
            Task { await self.cancel(key, waiter: waiter) }
        }
        try Task.checkCancellation()
        return url
    }

    private func cancel(_ key: Key, waiter: UUID) {
        guard let continuation = pending[key]?.waiters.removeValue(forKey: waiter) else { return }
        if pending[key]?.waiters.isEmpty == true {
            pending.removeValue(forKey: key)?.task.cancel()
        }
        continuation.resume(throwing: CancellationError())
    }

    private func finish(_ key: Key, id: UUID, result: Result<String, Error>) {
        guard pending[key]?.id == id, let request = pending.removeValue(forKey: key) else { return }
        if case .success(let url) = result {
            let now = ContinuousClock.now
            cache = cache.filter { $0.value.expiry > now }
            if cache.count >= 64, let oldest = cache.min(by: { $0.value.expiry < $1.value.expiry }) {
                cache[oldest.key] = nil
            }
            cache[key] = (url, now + .seconds(60))
        }
        for continuation in request.waiters.values { continuation.resume(with: result) }
    }
}
