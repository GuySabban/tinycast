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

    /// Only http/https URLs with a host and no userinfo; userinfo enables look-alike phishing URLs.
    static func webURL(_ raw: String) -> URL? {
        guard !raw.isEmpty, raw.unicodeScalars.count <= webURLLimit,
            !raw.unicodeScalars.contains(where: isDisallowedURLScalar),
            let url = URL(string: raw),
            url.absoluteString.unicodeScalars.count <= webURLLimit,
            let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = url.host(percentEncoded: false), !host.isEmpty,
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
