import Darwin
import Foundation

/// The URLs a Look action or tool validates or builds to open, route, mail, call or message.
enum LookActionURL {
    static let webURLLimit = 2_048

    static func call(_ number: String) -> URL? {
        dialable(number).flatMap { URL(string: "tel:" + $0) }
    }

    static func message(_ number: String) -> URL? {
        dialable(number).flatMap { URL(string: "sms:" + $0) }
    }

    static func directions(to address: String) -> URL? {
        let place = address.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        guard !place.isEmpty, let value = place.addingPercentEncoding(withAllowedCharacters: queryValueAllowed)
        else { return nil }
        return URL(string: "maps://?daddr=" + value)
    }

    /// Only public http/https URLs with no userinfo, loopback, localhost or private-network host.
    static func webURL(_ raw: String) -> URL? {
        guard !raw.isEmpty, raw.unicodeScalars.count <= webURLLimit,
            !raw.unicodeScalars.contains(where: isDisallowedURLScalar),
            let url = URL(string: raw),
            url.absoluteString.unicodeScalars.count <= webURLLimit,
            let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = url.host(percentEncoded: false), !host.isEmpty,
            !isBlockedHost(host),
            url.user() == nil, url.password() == nil
        else { return nil }
        return url
    }

    /// Encodes every query value strictly so screen text cannot smuggle extra mailto headers.
    static func mailDraft(to recipients: [String], subject: String?, body: String?) -> URL? {
        guard recipients.allSatisfy(isValidEmail) else { return nil }
        if let subject, subject.unicodeScalars.contains(where: isDisallowedSingleLineScalar) { return nil }
        if let body, body.unicodeScalars.contains(where: { $0 == "\u{0000}" || isBidiControl($0) }) {
            return nil
        }
        let nonEmptySubject = (subject?.isEmpty == false) ? subject : nil
        let nonEmptyBody = (body?.isEmpty == false) ? body : nil
        guard !recipients.isEmpty || nonEmptySubject != nil || nonEmptyBody != nil else { return nil }

        var queryPairs: [String] = []
        if let nonEmptySubject {
            guard let encoded = nonEmptySubject.addingPercentEncoding(withAllowedCharacters: queryValueAllowed)
            else { return nil }
            queryPairs.append("subject=" + encoded)
        }
        if let nonEmptyBody {
            guard let encoded = nonEmptyBody.addingPercentEncoding(withAllowedCharacters: queryValueAllowed)
            else { return nil }
            queryPairs.append("body=" + encoded)
        }
        let path = recipients.joined(separator: ",")
        let query = queryPairs.isEmpty ? "" : "?" + queryPairs.joined(separator: "&")
        return URL(string: "mailto:" + path + query)
    }

    /// Strict ASCII address check so spoofed, homoglyph or delimiter-smuggled recipients are refused.
    static func isValidEmail(_ raw: String) -> Bool {
        guard !raw.isEmpty, raw.utf8.count <= 254, raw.unicodeScalars.allSatisfy(\.isASCII) else {
            return false
        }
        let parts = raw.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let local = parts[0]
        let domain = parts[1]
        guard (1...64).contains(local.utf8.count),
            !local.hasPrefix("."), !local.hasSuffix("."), !local.contains(".."),
            local.utf8.allSatisfy(isEmailLocalByte)
        else { return false }
        guard (3...253).contains(domain.utf8.count) else { return false }
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let tld = labels.last, tld.utf8.count >= 2,
            tld.utf8.allSatisfy(isASCIILetter)
        else { return false }
        return labels.allSatisfy { label in
            guard (1...63).contains(label.utf8.count),
                let first = label.utf8.first, let last = label.utf8.last
            else { return false }
            return isASCIIAlnum(first) && isASCIIAlnum(last) && label.utf8.allSatisfy(isDomainByte)
        }
    }

    /// A plain number or nil: screen text must not smuggle `;`, `,`, `*` or `#` dial codes.
    static func dialable(_ number: String) -> String? {
        let trimmed = number.trimmingCharacters(in: .whitespaces)
        let body = trimmed.hasPrefix("+") ? trimmed.dropFirst() : Substring(trimmed)
        guard body.allSatisfy({ ($0.isASCII && $0.isNumber) || separators.contains($0) }) else { return nil }
        let digits = body.filter { $0.isASCII && $0.isNumber }
        guard (3...20).contains(digits.count) else { return nil }
        return (trimmed.hasPrefix("+") ? "+" : "") + digits
    }

    private static func isBlockedHost(_ rawHost: String) -> Bool {
        var host = rawHost.lowercased()
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
            return isBlockedIPv6(host)
        }
        if host.contains(":") { return isBlockedIPv6(host) }
        while host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty else { return true }
        if host == "localhost"
            || host.hasSuffix(".localhost")
            || host.hasSuffix(".local")
            || host.hasSuffix(".internal")
            || host.hasSuffix(".home.arpa")
        {
            return true
        }
        if let ipv4 = parseIPv4(host) { return isBlockedIPv4(ipv4) }
        return !host.contains(".")
    }

    private static func isBlockedIPv6(_ host: String) -> Bool {
        guard !host.contains("%") else { return true }
        var addr = in6_addr()
        guard host.withCString({ inet_pton(AF_INET6, $0, &addr) }) == 1 else { return true }
        let bytes = withUnsafeBytes(of: &addr) { Array($0) }
        guard bytes.count == 16 else { return true }
        let isAllZeroPrefix = bytes[0..<10].allSatisfy { $0 == 0 }
        if isAllZeroPrefix, bytes[10] == 0, bytes[11] == 0 {
            let tail = UInt32(bytes[12]) << 24 | UInt32(bytes[13]) << 16
                | UInt32(bytes[14]) << 8 | UInt32(bytes[15])
            return tail <= 1 || isBlockedIPv4(tail)
        }
        if isAllZeroPrefix, bytes[10] == 0xFF, bytes[11] == 0xFF {
            let mapped = UInt32(bytes[12]) << 24 | UInt32(bytes[13]) << 16
                | UInt32(bytes[14]) << 8 | UInt32(bytes[15])
            return isBlockedIPv4(mapped)
        }
        if (bytes[0] & 0xFE) == 0xFC { return true }
        if bytes[0] == 0xFE, (bytes[1] & 0xC0) == 0x80 { return true }
        if bytes[0] == 0xFF { return true }
        return false
    }

    /// Parses decimal, octal, hex and shorthand IPv4 spellings accepted by URL resolvers.
    private static func parseIPv4(_ host: String) -> UInt32? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return nil }
        var values: [UInt64] = []
        values.reserveCapacity(parts.count)
        for part in parts {
            guard let parsed = parseIPv4Part(part) else { return nil }
            values.append(parsed)
        }
        for value in values.dropLast() where value > 0xFF { return nil }
        let remainingBytes = 5 - values.count
        let maxLast: UInt64 = 1 << (remainingBytes * 8)
        guard let last = values.last, last < maxLast else { return nil }
        var result = last
        for (index, value) in values.dropLast().enumerated() {
            result |= value << ((3 - index) * 8)
        }
        return UInt32(exactly: result)
    }

    private static func parseIPv4Part(_ part: Substring) -> UInt64? {
        guard !part.isEmpty else { return nil }
        if part.hasPrefix("0x") || part.hasPrefix("0X") {
            let digits = part.dropFirst(2)
            return digits.isEmpty ? nil : UInt64(digits, radix: 16)
        }
        if part.count > 1, part.hasPrefix("0") {
            return UInt64(part.dropFirst(), radix: 8)
        }
        return UInt64(part, radix: 10)
    }

    private static func isBlockedIPv4(_ ip: UInt32) -> Bool {
        let first = ip >> 24
        if first == 0 || first == 10 || first == 127 { return true }
        if (ip & 0xFFC0_0000) == 0x6440_0000 { return true }
        if (ip >> 16) == 0xA9FE { return true }
        if (ip & 0xFFF0_0000) == 0xAC10_0000 { return true }
        if (ip >> 8) == 0xC00000 { return true }
        if (ip >> 16) == 0xC0A8 { return true }
        if (ip & 0xFFFE_0000) == 0xC612_0000 { return true }
        return first >= 224
    }

    private static func isDisallowedURLScalar(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || isDisallowedSingleLineScalar(scalar)
    }

    private static func isDisallowedSingleLineScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned:
            true
        default:
            false
        }
    }

    private static func isBidiControl(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: true
        default: false
        }
    }

    private static func isASCIILetter(_ byte: UInt8) -> Bool {
        (65...90).contains(byte) || (97...122).contains(byte)
    }

    private static func isASCIIAlnum(_ byte: UInt8) -> Bool {
        isASCIILetter(byte) || (48...57).contains(byte)
    }

    private static func isEmailLocalByte(_ byte: UInt8) -> Bool {
        isASCIIAlnum(byte) || byte == 46 || byte == 95 || byte == 43 || byte == 45
    }

    private static func isDomainByte(_ byte: UInt8) -> Bool {
        isASCIIAlnum(byte) || byte == 45
    }

    private static let separators: Set<Character> = [" ", "-", ".", "(", ")", "\u{00A0}"]
    private static let queryValueAllowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#?"))
}
