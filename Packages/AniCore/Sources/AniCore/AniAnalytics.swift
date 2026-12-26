import Foundation

/// Analytics event adhering to GA4's 25-parameter limit.
public struct AnalyticsEvent: Equatable, Sendable {
    public static let maxParameters = 25

    public let name: String
    public let parameters: [String: String]

    public init(name: String, parameters: [String: String] = [:]) {
        self.name = name
        if parameters.count <= Self.maxParameters {
            self.parameters = parameters
        } else {
            let trimmed = parameters.sorted { $0.key < $1.key }.prefix(Self.maxParameters)
            self.parameters = Dictionary(uniqueKeysWithValues: trimmed.map { ($0.key, $0.value) })
        }
    }
}

/// Analytics interface implemented by `GA4AnalyticsClient` and test doubles.
public protocol AnalyticsService: Sendable {
    func log(_ event: AnalyticsEvent) async
}

/// Direct GA4 Measurement Protocol client matching Animeko's Skiko/iOS analytics backend.
public actor GA4AnalyticsClient: AnalyticsService {
    private let measurementID: String
    private let apiSecret: String
    private let clientID: String
    private let transport: HTTPTransport
    private var isEnabled: Bool

    public init(
        measurementID: String,
        apiSecret: String,
        clientID: String,
        isEnabled: Bool = true,
        transport: HTTPTransport = URLSessionHTTPTransport()
    ) {
        self.measurementID = measurementID
        self.apiSecret = apiSecret
        self.clientID = clientID
        self.isEnabled = isEnabled
        self.transport = transport
    }

    public func setEnabled(_ enabled: Bool) {
        self.isEnabled = enabled
    }

    public func log(_ event: AnalyticsEvent) async {
        guard isEnabled, !measurementID.isEmpty, !apiSecret.isEmpty else { return }
        var components = URLComponents(string: "https://www.google-analytics.com/mp/collect")
        components?.queryItems = [
            URLQueryItem(name: "measurement_id", value: measurementID),
            URLQueryItem(name: "api_secret", value: apiSecret),
        ]
        guard let url = components?.url else { return }

        struct Payload: Encodable {
            struct Event: Encodable {
                let name: String
                let params: [String: String]
            }
            let client_id: String
            let events: [Event]
        }

        let payload = Payload(
            client_id: clientID,
            events: [Payload.Event(name: event.name, params: event.parameters)]
        )
        guard let body = try? JSONEncoder().encode(payload) else { return }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        _ = try? await transport.perform(request)
    }
}
