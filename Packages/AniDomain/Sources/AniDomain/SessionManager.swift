import AniAPI
import AniCore
import AniData
import Foundation

public enum AuthSessionState: Equatable, Sendable {
    case signedOut
    case restoring
    case signedIn(AniAniSelfUser)
}

public enum OAuthPollingError: Error, Equatable, Sendable {
    case accountConflict
    case cancelled
    case timedOut
    case failed(String)
}

/// Manages Animeko authentication lifecycle: Keychain session restore, proactive 7-day refresh,
/// Email OTP, Bangumi & external OAuth polling, and QR login confirmation.
@MainActor
@Observable
public final class SessionManager {
    public private(set) var state: AuthSessionState = .signedOut
    public private(set) var availableOAuthProviders: [String] = []
    public private(set) var isBangumiSessionExpiredPromptVisible = false

    private let api: AniAPIServices
    private let credentials: SessionCredentials
    private var authenticatedGeneration: UInt64?
    private var sessionChangeID: UInt64 = 0

    init(api: AniAPIServices, credentials: SessionCredentials) {
        self.api = api
        self.credentials = credentials
    }

    struct AccountSession: Sendable {
        let ownerID: String
        let generation: UInt64
        let token: String
    }

    func captureAccountSession() async throws -> AccountSession {
        guard let ownerID = currentUser?.id, !ownerID.isEmpty,
              let generation = authenticatedGeneration else { throw CancellationError() }
        if let snapshot = try await credentials.snapshot(), snapshot.generation == generation,
           snapshot.tokens.isExpired() {
            _ = await credentials.refresh(rejectedToken: snapshot.tokens.aniAccessToken)
        }
        guard let snapshot = try await credentials.snapshot(), snapshot.generation == generation,
              currentUser?.id == ownerID, authenticatedGeneration == generation else { throw CancellationError() }
        return AccountSession(ownerID: ownerID, generation: generation, token: snapshot.tokens.aniAccessToken)
    }

    func checkCurrent(_ session: AccountSession) throws {
        try Task.checkCancellation()
        guard currentUser?.id == session.ownerID, authenticatedGeneration == session.generation else {
            throw CancellationError()
        }
    }

    public var currentUser: AniAniSelfUser? {
        if case .signedIn(let user) = state { return user }
        return nil
    }

    public var isSignedIn: Bool {
        currentUser != nil
    }

    /// Restores stored tokens on startup, refreshes proactively when within 7 days of expiry,
    /// and loads the user profile.
    public func restoreSession() async {
        let changeID = sessionChangeID
        state = .restoring
        do {
            guard let stored = try await credentials.snapshot() else {
                guard sessionChangeID == changeID else { return }
                state = .signedOut
                return
            }
            let session: SessionCredentials.Snapshot
            if stored.tokens.needsProactiveRefresh() {
                session = await credentials.refresh(rejectedToken: stored.tokens.aniAccessToken) ?? stored
            } else {
                session = stored
            }
            let generationBeforeProfile = await credentials.generation
            guard sessionChangeID == changeID, generationBeforeProfile == session.generation else { return }
            let user = try await AniHTTPClient.$pinnedBearerToken.withValue(session.tokens.aniAccessToken) {
                try await api.user.getUser()
            }
            let generationAfterProfile = await credentials.generation
            guard sessionChangeID == changeID, generationAfterProfile == session.generation else { return }
            authenticatedGeneration = session.generation
            state = .signedIn(user)
            isBangumiSessionExpiredPromptVisible = !user.isBangumiSessionValid && user.bangumiUsername != nil
        } catch {
            guard sessionChangeID == changeID else { return }
            authenticatedGeneration = nil
            state = .signedOut
        }
    }

    public func loadOAuthProviders() async {
        if let response = try? await api.oAuth.getProviders() {
            availableOAuthProviders = response.providers
        }
    }

    // MARK: - Email OTP

    public func sendEmailOTP(email: String) async throws -> AniUserAuthRoutingSendOptResponse {
        try await api.userAuthentication.sendEmailOtp(
            aniSendEmailOtpRequest: AniSendEmailOtpRequest(email: email, language: nil)
        )
    }

    public func verifyEmailOTP(otpID: String, code: String) async throws -> AniAniSelfUser {
        let generation = await credentials.generation
        let response = try await api.userAuthentication.registerOrLoginByEmailOtp(
            aniRegisterOrLoginByEmailOtpRequest: AniRegisterOrLoginByEmailOtpRequest(
                otpId: otpID,
                otpValue: code
            )
        )
        try await applyAuthenticatedSession(tokens: response.tokens, user: response.user, expectedGeneration: generation)
        return response.user
    }

    // MARK: - OAuth (Bangumi & External Providers)

    public func startOAuth(provider: String, isBind: Bool = false) async throws -> (requestID: String, url: URL) {
        let requestID = UUID().uuidString
        let osName = "ios"
        let archName = "aarch64"

        let redirect: AniOAuthRedirectResponse
        if provider.lowercased() == "bangumi" {
            if isBind {
                redirect = try await api.bangumi.bind(requestId: requestID, os: osName, arch: archName)
            } else {
                redirect = try await api.bangumi.oauth(requestId: requestID, os: osName, arch: archName)
            }
        } else {
            if isBind {
                redirect = try await api.oAuth.startBind(provider: provider, requestId: requestID, os: osName, arch: archName)
            } else {
                redirect = try await api.oAuth.startLogin(provider: provider, requestId: requestID, os: osName, arch: archName)
            }
        }

        guard let url = URL(string: redirect.url) else {
            throw OAuthPollingError.failed("Invalid OAuth redirect URL")
        }
        return (requestID, url)
    }

    /// Polls every 1s until OAuth authorization completes (HTTP 425 = pending, 409 = conflict).
    public func pollOAuthResult(
        provider: String,
        requestID: String,
        timeoutSeconds: Int = 300
    ) async throws -> AniAniSelfUser {
        let generation = await credentials.generation
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
        while Date() < deadline {
            try Task.checkCancellation()
            do {
                let response: AniUserAuthRoutingLoginResponse
                if provider.lowercased() == "bangumi" {
                    response = try await api.bangumi.getToken(requestId: requestID)
                } else {
                    response = try await api.oAuth.getResult(requestId: requestID)
                }
                try await applyAuthenticatedSession(tokens: response.tokens, user: response.user, expectedGeneration: generation)
                return response.user
            } catch let error as AniHTTPError {
                switch error {
                case .httpError(let statusCode, _, _) where statusCode == 425:
                    try await Task.sleep(for: .seconds(1))
                    continue
                case .httpError(let statusCode, _, _) where statusCode == 409:
                    throw OAuthPollingError.accountConflict
                default:
                    throw error
                }
            }
        }
        throw OAuthPollingError.timedOut
    }

    // MARK: - QR Login (Receiver & Approver)

    public func createQRLoginSession(deviceName: String = "Animeko iOS") async throws -> AniQrLoginCreateResponse {
        try await api.qRLogin.createQrLogin(
            aniCreateQrLoginRequest: AniCreateQrLoginRequest(deviceName: deviceName)
        )
    }

    public func pollQRLogin(requestID: String, pollSecret: String) async throws -> AniQrLoginPollResponse {
        let generation = await credentials.generation
        let response = try await api.qRLogin.pollQrLogin(
            aniPollQrLoginRequest: AniPollQrLoginRequest(requestId: requestID, pollSecret: pollSecret)
        )
        if response.status == .approved, let login = response.login {
            try await applyAuthenticatedSession(tokens: login.tokens, user: login.user, expectedGeneration: generation)
        }
        return response
    }

    public func inspectQRLogin(requestID: String) async throws -> AniQrLoginSessionInfo {
        try await api.qRLogin.scanQrLogin(requestId: requestID)
    }

    public func confirmQRLogin(requestID: String, approve: Bool) async throws {
        _ = try await api.qRLogin.confirmQrLogin(
            requestId: requestID,
            aniConfirmQrLoginRequest: AniConfirmQrLoginRequest(approve: approve)
        )
    }

    // MARK: - Sign Out

    public func signOut() async throws {
        sessionChangeID &+= 1
        authenticatedGeneration = nil
        state = .signedOut
        isBangumiSessionExpiredPromptVisible = false
        try await credentials.clear()
    }

    public func dismissBangumiExpiredPrompt() {
        isBangumiSessionExpiredPromptVisible = false
    }

    private func applyAuthenticatedSession(tokens: AniAniTokens, user: AniAniSelfUser, expectedGeneration: UInt64) async throws {
        let pair = AccessTokenPair(
            aniAccessToken: tokens.accessToken,
            expiresAtMillis: tokens.expiresAtMillis,
            refreshToken: tokens.refreshToken,
            bangumiAccessToken: tokens.bangumiAccessToken
        )
        try Task.checkCancellation()
        let changeID = sessionChangeID
        let installed = try await credentials.install(pair, expectedGeneration: expectedGeneration)
        guard sessionChangeID == changeID else { throw CancellationError() }
        sessionChangeID &+= 1
        authenticatedGeneration = installed
        state = .signedIn(user)
        isBangumiSessionExpiredPromptVisible = !user.isBangumiSessionValid && user.bangumiUsername != nil
    }
}
