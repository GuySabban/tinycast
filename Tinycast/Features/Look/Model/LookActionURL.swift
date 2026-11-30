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
        guard !raw.isEmpty, raw.count <= webURLLimit,
            !raw.unicodeScalars.contains(where: { $0.properties.isWhitespace || isControl($0) }),
            let url = URL(string: raw),
            let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = url.host(percentEncoded: false), !host.isEmpty,
            url.user() == nil, url.password() == nil
        else { return nil }
        return url
    }

    /// Encodes every query value strictly so screen text cannot smuggle extra mailto headers.
    static func mailDraft(to recipients: [String], subject: String?, body: String?) -> URL? {
        guard recipients.allSatisfy(isValidEmail) else { return nil }
        if let subject, subject.unicodeScalars.contains(where: isControl) { return nil }
        if let body, body.unicodeScalars.contains("\u{0000}") { return nil }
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

    /// Rejects whitespace, controls and URI/header delimiters so one recipient stays one address.
    static func isValidEmail(_ raw: String) -> Bool {
        guard !raw.isEmpty, raw.count <= 254 else { return false }
        guard !raw.unicodeScalars.contains(where: {
            $0.properties.isWhitespace || isControl($0) || forbiddenEmailScalars.contains($0)
        }) else { return false }
        let parts = raw.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let local = parts[0]
        let domain = parts[1]
        guard (1...64).contains(local.count), !local.hasPrefix("."), !local.hasSuffix("."),
            !local.contains("..")
        else { return false }
        guard (3...253).contains(domain.count), domain.contains(".") else { return false }
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        return labels.allSatisfy {
            (1...63).contains($0.count) && !$0.hasPrefix("-") && !$0.hasSuffix("-")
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

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .control
    }

    private static let separators: Set<Character> = [" ", "-", ".", "(", ")", "\u{00A0}"]
    private static let forbiddenEmailScalars = CharacterSet(charactersIn: "<>()[]\\,;:\"?&#/%")
    private static let queryValueAllowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#?"))
}
