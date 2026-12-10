import Foundation

enum SigningExpiry {
    /// Reads the embedded plist, not a certificate validation API. Missing/unsupported profiles use manual entry.
    static func expiration(in data: Data) -> Date? {
        guard data.count <= 4 * 1024 * 1024,
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let value = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], options: [], format: nil) as? [String: Any],
              let expiry = value["ExpirationDate"] as? Date, expiry.timeIntervalSince1970.isFinite else { return nil }
        if let created = value["CreationDate"] as? Date, created >= expiry { return nil }
        return expiry
    }
    static func reminders(expiry: Date, now: Date, limit: Int = 48) -> [Date] {
        guard expiry.timeIntervalSince1970.isFinite, now.timeIntervalSince1970.isFinite else { return [] }
        let start = expiry.addingTimeInterval(-24 * 3600), step: TimeInterval = 3 * 3600
        let offset = max(0, floor(now.timeIntervalSince(start) / step) + 1)
        let first = start > now ? start : start.addingTimeInterval(offset * step)
        return (0..<min(48, max(0, limit))).map { first.addingTimeInterval(Double($0) * step) }
    }
}

enum ContactLinks {
    static func phoneKey(_ value: String) -> String {
        var n = value.filter(\.isNumber)
        if n.hasPrefix("84"), n.count == 11 { n = "0" + n.dropFirst(2) }
        return n
    }
    static func zalo(_ text: String) -> URL? {
        guard let u = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), u.scheme?.lowercased() == "https",
              let host = u.host?.lowercased(), ["zalo.me", "www.zalo.me", "qr.zalo.me"].contains(host),
              u.user == nil, u.password == nil, u.port == nil, u.path.count > 1 else { return nil }
        return u
    }
    /// A candidate universal link, not a verified mapping from phone number to a Zalo account.
    static func zaloPhoneCandidate(_ phone: String) -> URL? {
        let allowed = CharacterSet(charactersIn: "0123456789+().- ").union(.whitespacesAndNewlines)
        guard phone.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        var number = phoneKey(phone)
        if number.hasPrefix("0084"), number.count == 13 { number = "0" + number.dropFirst(4) }
        guard number.range(of: "^0[35789][0-9]{8}$", options: .regularExpression) != nil else { return nil }
        return URL(string: "https://zalo.me/" + number)
    }
}


// A profile in the installed bundle is evidence of the embedded signing date,
// not a live query of the system's provisioning database.
struct SigningConfirmation: Codable, Equatable, Sendable {
    let expiry: Date
    let confirmedAt: Date
    let profileFingerprint: String
}

enum SigningExpirySource: String, Codable, Sendable {
    case embedded, userConfirmed, unknown
}

struct SigningExpiryDecision: Equatable, Sendable {
    let expiry: Date?
    let source: SigningExpirySource
    let confirmationInvalidated: Bool
}

extension SigningExpiry {
    static func resolve(embedded: [Date], fingerprint: String, confirmation: SigningConfirmation?) -> SigningExpiryDecision {
        if let c = confirmation,
           c.profileFingerprint == fingerprint,
           c.expiry.timeIntervalSince1970.isFinite,
           c.confirmedAt.timeIntervalSince1970.isFinite,
           c.expiry > c.confirmedAt {
            // Do not renew a manual date automatically. Once it passes it stays expired.
            return SigningExpiryDecision(expiry: c.expiry, source: .userConfirmed, confirmationInvalidated: false)
        }
        let earliest = embedded.filter { $0.timeIntervalSince1970.isFinite }.min()
        return SigningExpiryDecision(expiry: earliest, source: earliest == nil ? .unknown : .embedded,
                                     confirmationInvalidated: confirmation != nil)
    }

    static func remainingText(expiry: Date, now: Date) -> String {
        let interval = expiry.timeIntervalSince(now)
        guard interval.isFinite, interval > 0 else { return "Đã qua mốc hạn" }
        guard interval >= 60 else { return "Còn dưới 1 phút" }
        let minutes = Int(min(interval / 60, Double(Int32.max)))
        let days = minutes / 1440
        let hours = (minutes % 1440) / 60
        let remainder = minutes % 60
        var parts: [String] = []
        if days > 0 { parts.append("\(days) ngày") }
        if hours > 0 { parts.append("\(hours) giờ") }
        if remainder > 0 || parts.isEmpty { parts.append("\(remainder) phút") }
        return "Còn " + parts.joined(separator: " ")
    }
}
