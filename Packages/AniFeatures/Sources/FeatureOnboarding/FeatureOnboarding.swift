import AniAPI
import AniCore
import AniDesignSystem
import AniDomain
import SwiftUI
#if canImport(CoreImage)
import CoreImage.CIFilterBuiltins
#endif
#if canImport(SafariServices) && canImport(UIKit)
import SafariServices
#endif
#if canImport(UIKit)
import UIKit
#endif

/// Entry screen for Email OTP login and third-party OAuth (Bangumi, GitHub, etc.).
public struct EmailLoginStartView: View {
    private let sessionManager: SessionManager
    private let onNavigateToVerify: (_ email: String, _ otpID: String) -> Void
    private let onStartOAuth: (_ provider: String) -> Void
    private let onStartQRLoginDisplay: (() -> Void)?

    @State private var email = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    public init(
        sessionManager: SessionManager,
        onNavigateToVerify: @escaping (_ email: String, _ otpID: String) -> Void,
        onStartOAuth: @escaping (_ provider: String) -> Void,
        onStartQRLoginDisplay: (() -> Void)? = nil
    ) {
        self.sessionManager = sessionManager
        self.onNavigateToVerify = onNavigateToVerify
        self.onStartOAuth = onStartOAuth
        self.onStartQRLoginDisplay = onStartQRLoginDisplay
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(AniL10n.string(forKey: "login_sign_in_or_sign_up", fallback: "Sign in to Animeko"))
                    .font(.largeTitle.bold())

                VStack(alignment: .leading, spacing: 12) {
                    TextField(AniL10n.string(forKey: "login_email_label", fallback: "Email address"), text: $email)
                        .textContentType(.emailAddress)
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Button {
                        Task { await sendOTP() }
                    } label: {
                        HStack {
                            if isSubmitting {
                                ProgressView()
                            }
                            Text("Send Verification Code")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSubmitting || !email.contains("@"))
                }

                Divider()

                VStack(alignment: .leading, spacing: 12) {
                    Text(AniL10n.string(forKey: "login_other_methods", fallback: "Or continue with"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Button {
                        onStartOAuth("bangumi")
                    } label: {
                        Label("Sign in with Bangumi", systemImage: "safari")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)

                    ForEach(sessionManager.availableOAuthProviders, id: \.self) { provider in
                        if provider.lowercased() != "bangumi" {
                            Button {
                                onStartOAuth(provider)
                            } label: {
                                Label("Sign in with \(provider.capitalized)", systemImage: "person.badge.key")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 4)
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    if let onStartQRLoginDisplay {
                        Button {
                            onStartQRLoginDisplay()
                        } label: {
                            Label("二维码登录（其他设备扫码）", systemImage: "qrcode")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(AniL10n.string(forKey: "login_sign_in", fallback: "Sign In"))
        .task {
            await sessionManager.loadOAuthProviders()
        }
    }

    private func sendOTP() async {
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
            let response = try await sessionManager.sendEmailOTP(email: trimmed)
            onNavigateToVerify(trimmed, response.otpId)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Verification screen accepting the 6-digit email OTP code.
public struct EmailLoginVerifyView: View {
    private let email: String
    private let otpID: String
    private let sessionManager: SessionManager
    private let onAuthenticated: () -> Void

    @State private var code = ""
    @State private var isVerifying = false
    @State private var errorMessage: String?

    public init(
        email: String,
        otpID: String,
        sessionManager: SessionManager,
        onAuthenticated: @escaping () -> Void
    ) {
        self.email = email
        self.otpID = otpID
        self.sessionManager = sessionManager
        self.onAuthenticated = onAuthenticated
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(AniL10n.string(forKey: "login_verify_title", fallback: "Enter Verification Code"))
                .font(.title2.bold())
            Text("A verification code has been sent to \(email).")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            TextField("6-digit code", text: $code)
                .textContentType(.oneTimeCode)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
                .font(.title3.monospacedDigit())
                .padding(12)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Button {
                Task { await verify() }
            } label: {
                HStack {
                    if isVerifying { ProgressView() }
                    Text("Verify & Sign In")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isVerifying || code.trimmingCharacters(in: .whitespacesAndNewlines).count < 4)

            Spacer()
        }
        .padding(24)
        .frame(maxWidth: 460)
        .navigationTitle(AniL10n.string(forKey: "login_verification_code", fallback: "Verify Email"))
    }

    private func verify() async {
        isVerifying = true
        errorMessage = nil
        defer { isVerifying = false }
        do {
            _ = try await sessionManager.verifyEmailOTP(
                otpID: otpID,
                code: code.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            onAuthenticated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Browser-based OAuth authorization & polling screen supporting Bangumi and external providers.
public struct OAuthAuthorizeView: View {
    @Environment(\.openURL) private var openURL

    private let provider: String
    private let isBind: Bool
    private let sessionManager: SessionManager
    private let onAuthenticated: () -> Void

    @State private var statusText = "Preparing authorization..."
    @State private var authURL: URL?
    @State private var isSafariPresented = false
    @State private var isPolling = false
    @State private var errorMessage: String?

    public init(
        provider: String,
        isBind: Bool = false,
        sessionManager: SessionManager,
        onAuthenticated: @escaping () -> Void
    ) {
        self.provider = provider
        self.isBind = isBind
        self.sessionManager = sessionManager
        self.onAuthenticated = onAuthenticated
    }

    public var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "person.badge.shield.checkmark")
                .font(.system(size: 48))
                .foregroundStyle(Color.accentColor)

            Text("Authorize with \(provider.capitalized)")
                .font(.title2.bold())

            if !statusText.isEmpty {
                Text(statusText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if isPolling {
                ProgressView("Waiting for browser confirmation...")
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            if let authURL {
                VStack(spacing: 12) {
                    #if canImport(SafariServices) && canImport(UIKit)
                    Button {
                        isSafariPresented = true
                    } label: {
                        Label("Open Authorization Page", systemImage: "safari")
                            .frame(maxWidth: 280)
                    }
                    .buttonStyle(.borderedProminent)
                    #endif

                    Button {
                        openURL(authURL)
                    } label: {
                        Label("Open in External Safari", systemImage: "arrow.up.right.square")
                            .frame(maxWidth: 280)
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                Button("Start Authorization") {
                    Task { await beginAuthorization() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isPolling)
            }
            Spacer()
        }
        .padding(24)
        .navigationTitle(provider.capitalized)
        #if canImport(SafariServices) && canImport(UIKit)
        .sheet(isPresented: $isSafariPresented) {
            if let authURL {
                InAppSafariView(url: authURL)
                    .ignoresSafeArea()
            }
        }
        #endif
        .task {
            await beginAuthorization()
        }
    }

    private func beginAuthorization() async {
        isPolling = true
        errorMessage = nil
        statusText = "Requesting OAuth session..."
        do {
            let (requestID, url) = try await sessionManager.startOAuth(provider: provider, isBind: isBind)
            authURL = url
            statusText = "等待网页授权..."
            #if canImport(SafariServices) && canImport(UIKit)
            isSafariPresented = true
            #else
            openURL(url)
            #endif
            _ = try await sessionManager.pollOAuthResult(provider: provider, requestID: requestID)
            isSafariPresented = false
            isPolling = false
            onAuthenticated()
        } catch is CancellationError {
            isPolling = false
        } catch OAuthPollingError.accountConflict {
            isSafariPresented = false
            isPolling = false
            errorMessage = "This account is already linked to another Animeko user."
        } catch {
            isSafariPresented = false
            isPolling = false
            errorMessage = error.localizedDescription
        }
    }
}

#if canImport(SafariServices) && canImport(UIKit)
private struct InAppSafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.dismissButtonStyle = .close
        return controller
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}
#endif

/// QR Login confirmation screen opened after scanning `ani://qr-login?requestId=...`.
public struct QRLoginConfirmView: View {
    private let requestID: String
    private let sessionManager: SessionManager
    private let onFinished: () -> Void

    @State private var sessionInfo: AniQrLoginSessionInfo?
    @State private var isLoading = true
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    public init(
        requestID: String,
        sessionManager: SessionManager,
        onFinished: @escaping () -> Void
    ) {
        self.requestID = requestID
        self.sessionManager = sessionManager
        self.onFinished = onFinished
    }

    public var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "tv.and.hifispeaker.fill")
                .font(.system(size: 52))
                .foregroundStyle(Color.accentColor)

            if isLoading {
                ProgressView("Inspecting device login request...")
            } else if let info = sessionInfo {
                Text("Confirm Sign-In")
                    .font(.title2.bold())
                Text("Device: \(info.deviceName ?? "Animeko Device")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                HStack(spacing: 16) {
                    Button("Reject", role: .destructive) {
                        Task { await confirm(approve: false) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isSubmitting)

                    Button("Approve Sign-In") {
                        Task { await confirm(approve: true) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSubmitting)
                }
            } else if let errorMessage {
                LoadErrorCardView(message: errorMessage) {
                    Task { await loadSession() }
                }
            }
            Spacer()
        }
        .padding(24)
        .navigationTitle("QR Login")
        .task {
            await loadSession()
        }
    }

    private func loadSession() async {
        isLoading = true
        errorMessage = nil
        do {
            sessionInfo = try await sessionManager.inspectQRLogin(requestID: requestID)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func confirm(approve: Bool) async {
        isSubmitting = true
        errorMessage = nil
        do {
            try await sessionManager.confirmQRLogin(requestID: requestID, approve: approve)
            onFinished()
        } catch {
            errorMessage = error.localizedDescription
        }
        isSubmitting = false
    }
}

/// QR code login display screen for signing in this device from another logged-in Animeko device.
public struct QRLoginDisplayView: View {
    private let sessionManager: SessionManager
    private let onAuthenticated: () -> Void

    @State private var session: AniQrLoginCreateResponse?
    @State private var qrCodeImage: Image?
    @State private var statusMessage = "请使用已登录 Animeko 的设备扫描二维码"
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var refreshNonce = UUID()

    public init(
        sessionManager: SessionManager,
        onAuthenticated: @escaping () -> Void
    ) {
        self.sessionManager = sessionManager
        self.onAuthenticated = onAuthenticated
    }

    public var body: some View {
        VStack(spacing: 20) {
            Spacer()

            if isLoading {
                ProgressView("正在生成登录二维码...")
            } else if let session {
                #if canImport(CoreImage) && canImport(UIKit)
                if let qrCodeImage {
                    qrCodeImage
                        .resizable()
                        .interpolation(.none)
                        .scaledToFit()
                        .frame(width: 220, height: 220)
                        .padding(16)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
                } else {
                    Text(session.qrContent)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .padding()
                }
                #else
                Text(session.qrContent)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .padding()
                #endif

                Text(statusMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            Button {
                refreshNonce = UUID()
            } label: {
                Label("刷新二维码", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .disabled(isLoading)

            Spacer()
        }
        .padding(24)
        .navigationTitle("二维码登录")
        .task(id: refreshNonce) {
            await startAndPollSession()
        }
    }

    private func startAndPollSession() async {
        isLoading = true
        errorMessage = nil
        session = nil
        qrCodeImage = nil
        statusMessage = "请使用已登录 Animeko 的设备扫描二维码"

        do {
            let created = try await sessionManager.createQRLoginSession()
            guard !Task.isCancelled else { return }
            session = created
            #if canImport(CoreImage) && canImport(UIKit)
            qrCodeImage = Self.makeQRCodeImage(from: created.qrContent)
            #endif
            isLoading = false

            while !Task.isCancelled {
                let nowMillis = Int64(Date().timeIntervalSince1970 * 1000)
                if created.expiresAtMillis > 0 && nowMillis >= created.expiresAtMillis {
                    errorMessage = "二维码已过期，请刷新"
                    return
                }
                try await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }

                let poll = try await sessionManager.pollQRLogin(
                    requestID: created.requestId,
                    pollSecret: created.pollSecret
                )
                switch poll.status {
                case .pending:
                    statusMessage = "请使用已登录 Animeko 的设备扫描二维码"
                case .scanned:
                    if let nickname = poll.scannedByNickname, !nickname.isEmpty {
                        statusMessage = "已被 \(nickname) 扫描，请在对方设备上确认"
                    } else {
                        statusMessage = "已扫码，请在对方设备上确认登录"
                    }
                case .approved:
                    onAuthenticated()
                    return
                case .rejected:
                    errorMessage = "登录请求已被拒绝"
                    return
                }
            }
        } catch is CancellationError {
            isLoading = false
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }

    #if canImport(CoreImage) && canImport(UIKit)
    private static func makeQRCodeImage(from content: String) -> Image? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(content.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return Image(uiImage: UIImage(cgImage: cgImage))
    }
    #endif
}

/// QR code scanner screen extracting `ani://qr-login?requestId=...`.
public struct QRLoginScanView: View {
    private let onScannedRequestID: (String) -> Void
    @State private var manualURL = ""
    @State private var errorMessage: String?

    public init(onScannedRequestID: @escaping (String) -> Void) {
        self.onScannedRequestID = onScannedRequestID
    }

    public var body: some View {
        VStack(spacing: 16) {
            #if os(iOS)
            CameraQRCodeScannerRepresentable { raw in
                handleScannedString(raw)
            }
            .frame(maxWidth: .infinity, maxHeight: 360)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal)
            #else
            ContentUnavailableView("Camera Unavailable", systemImage: "qrcode.viewfinder")
            #endif

            VStack(alignment: .leading, spacing: 8) {
                Text("Or paste QR login link")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    TextField("ani://qr-login?requestId=...", text: $manualURL)
                        .textFieldStyle(.roundedBorder)
                    Button("Open") {
                        handleScannedString(manualURL)
                    }
                    .buttonStyle(.borderedProminent)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .padding(.horizontal)

            Spacer()
        }
        .padding(.top)
        .navigationTitle("Scan QR Code")
    }

    private func handleScannedString(_ raw: String) {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              case .qrLoginConfirm(let requestID) = AniDeepLink(url: url) else {
            errorMessage = "Unrecognized Animeko QR login code."
            return
        }
        errorMessage = nil
        onScannedRequestID(requestID)
    }
}

#if os(iOS)
@preconcurrency import AVFoundation

private struct CameraQRCodeScannerRepresentable: UIViewControllerRepresentable {
    let onCodeDetected: @MainActor @Sendable (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerViewController {
        QRScannerViewController(onCodeDetected: onCodeDetected)
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {}
}

@MainActor
private final class QRScannerViewController: UIViewController, @preconcurrency AVCaptureMetadataOutputObjectsDelegate {
    private let onCodeDetected: @MainActor @Sendable (String) -> Void
    private nonisolated(unsafe) let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var didEmit = false

    init(onCodeDetected: @escaping @MainActor @Sendable (String) -> Void) {
        self.onCodeDetected = onCodeDetected
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        configureCaptureSession()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        didEmit = false
        let captureSession = session
        DispatchQueue.global(qos: .userInitiated).async {
            if !captureSession.isRunning {
                captureSession.startRunning()
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let captureSession = session
        DispatchQueue.global(qos: .userInitiated).async {
            if captureSession.isRunning {
                captureSession.stopRunning()
            }
        }
    }

    private func configureCaptureSession() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        previewLayer = preview
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !didEmit,
              let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = readable.stringValue else { return }
        didEmit = true
        onCodeDetected(value)
    }
}
#endif
