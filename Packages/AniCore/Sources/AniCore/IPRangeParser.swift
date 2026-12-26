import Foundation
import Darwin

/// Parsed IPv4 or IPv6 range supporting single addresses, CIDR prefixes, and `start-end` notation.
public enum IPSequenceRange: Equatable, Hashable, Sendable {
    case ipv4(ClosedRange<UInt32>)
    case ipv6(ClosedRange<IPv6AddressValue>)

    public struct IPv6AddressValue: Comparable, Equatable, Hashable, Sendable {
        public let high: UInt64
        public let low: UInt64

        public init(high: UInt64, low: UInt64) {
            self.high = high
            self.low = low
        }

        public static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.high != rhs.high ? lhs.high < rhs.high : lhs.low < rhs.low
        }
    }

    public static func parse(_ raw: String) -> IPSequenceRange? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let slash = trimmed.firstIndex(of: "/") {
            let ipPart = String(trimmed[..<slash])
            let prefixPart = String(trimmed[trimmed.index(after: slash)...])
            guard let prefix = Int(prefixPart) else { return nil }
            if let v4 = parseIPv4(ipPart), (0...32).contains(prefix) {
                let mask: UInt32 = prefix == 0 ? 0 : (~UInt32(0) << (32 - prefix))
                let start = v4 & mask
                let end = start | ~mask
                return .ipv4(start...end)
            }
            if let v6 = parseIPv6(ipPart), (0...128).contains(prefix) {
                let (maskHigh, maskLow) = ipv6Mask(prefix: prefix)
                let start = IPv6AddressValue(high: v6.high & maskHigh, low: v6.low & maskLow)
                let end = IPv6AddressValue(high: start.high | ~maskHigh, low: start.low | ~maskLow)
                return .ipv6(start...end)
            }
            return nil
        }

        if let dash = trimmed.firstIndex(of: "-") {
            let startStr = String(trimmed[..<dash]).trimmingCharacters(in: .whitespaces)
            let endStr = String(trimmed[trimmed.index(after: dash)...]).trimmingCharacters(in: .whitespaces)
            if let s4 = parseIPv4(startStr), let e4 = parseIPv4(endStr), s4 <= e4 {
                return .ipv4(s4...e4)
            }
            if let s6 = parseIPv6(startStr), let e6 = parseIPv6(endStr), s6 <= e6 {
                return .ipv6(s6...e6)
            }
            return nil
        }

        if let v4 = parseIPv4(trimmed) {
            return .ipv4(v4...v4)
        }
        if let v6 = parseIPv6(trimmed) {
            return .ipv6(v6...v6)
        }
        return nil
    }

    public func contains(_ ipString: String) -> Bool {
        switch self {
        case .ipv4(let range):
            guard let v4 = Self.parseIPv4(ipString) else { return false }
            return range.contains(v4)
        case .ipv6(let range):
            guard let v6 = Self.parseIPv6(ipString) else { return false }
            return range.contains(v6)
        }
    }

    private static func parseIPv4(_ string: String) -> UInt32? {
        var addr = in_addr()
        guard inet_pton(AF_INET, string, &addr) == 1 else { return nil }
        return UInt32(bigEndian: addr.s_addr)
    }

    private static func parseIPv6(_ string: String) -> IPv6AddressValue? {
        var addr = in6_addr()
        guard inet_pton(AF_INET6, string, &addr) == 1 else { return nil }
        return withUnsafeBytes(of: addr) { raw in
            var high: UInt64 = 0
            var low: UInt64 = 0
            for i in 0..<8 { high = (high << 8) | UInt64(raw[i]) }
            for i in 8..<16 { low = (low << 8) | UInt64(raw[i]) }
            return IPv6AddressValue(high: high, low: low)
        }
    }

    private static func ipv6Mask(prefix: Int) -> (UInt64, UInt64) {
        if prefix == 0 { return (0, 0) }
        if prefix <= 64 {
            let high = ~UInt64(0) << (64 - prefix)
            return (high, 0)
        }
        let low = ~UInt64(0) << (128 - prefix)
        return (~UInt64(0), low)
    }
}
