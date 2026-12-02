import Foundation

/// A country a phone number can belong to: its calling code and how long a national number is there.
public struct PhoneCountry: Identifiable, Hashable, Sendable {
    /// ISO 3166 region code, for example "US".
    public let iso: String
    public let name: String
    /// The country calling code without the plus ("1", "44").
    public let dialCode: String
    /// How many digits the national number has, once any trunk prefix is removed.
    public let nationalLength: ClosedRange<Int>
    /// Numbers are written with a leading 0 at home that is dropped internationally.
    public let usesTrunkZero: Bool

    public var id: String {
        iso
    }

    /// The flag, from the region code (two regional-indicator symbols).
    public var flag: String {
        iso.uppercased().unicodeScalars.compactMap { UnicodeScalar(127_397 + $0.value) }.map { String($0) }.joined()
    }

    private init(_ iso: String, _ name: String, _ dial: String, _ length: ClosedRange<Int>, trunk: Bool = false) {
        self.iso = iso
        self.name = name
        dialCode = dial
        nationalLength = length
        usesTrunkZero = trunk
    }

    /// The countries offered, most common first. Not every country: any other number can still be
    /// typed in full with a leading "+".
    public static let all: [PhoneCountry] = [
        PhoneCountry("US", "United States", "1", 10 ... 10),
        PhoneCountry("CA", "Canada", "1", 10 ... 10),
        PhoneCountry("GB", "United Kingdom", "44", 9 ... 10, trunk: true),
        PhoneCountry("AU", "Australia", "61", 9 ... 9, trunk: true),
        PhoneCountry("NZ", "New Zealand", "64", 8 ... 10, trunk: true),
        PhoneCountry("IE", "Ireland", "353", 7 ... 9, trunk: true),
        PhoneCountry("DE", "Germany", "49", 10 ... 11, trunk: true),
        PhoneCountry("FR", "France", "33", 9 ... 9, trunk: true),
        PhoneCountry("ES", "Spain", "34", 9 ... 9),
        PhoneCountry("IT", "Italy", "39", 9 ... 11),
        PhoneCountry("NL", "Netherlands", "31", 9 ... 9, trunk: true),
        PhoneCountry("BE", "Belgium", "32", 8 ... 9, trunk: true),
        PhoneCountry("CH", "Switzerland", "41", 9 ... 9, trunk: true),
        PhoneCountry("AT", "Austria", "43", 10 ... 13, trunk: true),
        PhoneCountry("SE", "Sweden", "46", 7 ... 13, trunk: true),
        PhoneCountry("NO", "Norway", "47", 8 ... 8),
        PhoneCountry("DK", "Denmark", "45", 8 ... 8),
        PhoneCountry("FI", "Finland", "358", 7 ... 12, trunk: true),
        PhoneCountry("PL", "Poland", "48", 9 ... 9),
        PhoneCountry("PT", "Portugal", "351", 9 ... 9),
        PhoneCountry("BR", "Brazil", "55", 10 ... 11, trunk: true),
        PhoneCountry("MX", "Mexico", "52", 10 ... 10),
        PhoneCountry("AR", "Argentina", "54", 10 ... 11, trunk: true),
        PhoneCountry("CL", "Chile", "56", 9 ... 9),
        PhoneCountry("CO", "Colombia", "57", 10 ... 10),
        PhoneCountry("IN", "India", "91", 10 ... 10, trunk: true),
        PhoneCountry("PK", "Pakistan", "92", 10 ... 10, trunk: true),
        PhoneCountry("BD", "Bangladesh", "880", 10 ... 10, trunk: true),
        PhoneCountry("ID", "Indonesia", "62", 9 ... 12, trunk: true),
        PhoneCountry("PH", "Philippines", "63", 10 ... 10, trunk: true),
        PhoneCountry("VN", "Vietnam", "84", 9 ... 10, trunk: true),
        PhoneCountry("TH", "Thailand", "66", 9 ... 9, trunk: true),
        PhoneCountry("MY", "Malaysia", "60", 9 ... 10, trunk: true),
        PhoneCountry("SG", "Singapore", "65", 8 ... 8),
        PhoneCountry("HK", "Hong Kong", "852", 8 ... 8),
        PhoneCountry("CN", "China", "86", 11 ... 11),
        PhoneCountry("JP", "Japan", "81", 9 ... 10, trunk: true),
        PhoneCountry("KR", "South Korea", "82", 9 ... 10, trunk: true),
        PhoneCountry("AE", "United Arab Emirates", "971", 8 ... 9, trunk: true),
        PhoneCountry("SA", "Saudi Arabia", "966", 9 ... 9, trunk: true),
        PhoneCountry("IL", "Israel", "972", 8 ... 9, trunk: true),
        PhoneCountry("TR", "Türkiye", "90", 10 ... 10, trunk: true),
        PhoneCountry("EG", "Egypt", "20", 10 ... 10, trunk: true),
        PhoneCountry("ZA", "South Africa", "27", 9 ... 9, trunk: true),
        PhoneCountry("NG", "Nigeria", "234", 10 ... 10, trunk: true),
        PhoneCountry("KE", "Kenya", "254", 9 ... 9, trunk: true),
        PhoneCountry("GH", "Ghana", "233", 9 ... 9, trunk: true),
    ]

    /// The country for a region code, or the United States when it isn't one offered.
    public static func country(forRegion code: String?) -> PhoneCountry {
        all.first { $0.iso == code?.uppercased() } ?? all[0]
    }
}

/// A phone number in E.164 form ("+14155550123"): a plus, the calling code and the national number,
/// 8 to 15 digits in all. This is the only form ever sent to the sign-in service.
public struct PhoneNumber: Hashable, Sendable, Codable {
    public let e164: String
    /// The calling code this number was recognised with.
    public let dialCode: String

    /// Reads a number as typed, in any common format: "(415) 555-0123", "415.555.0123",
    /// "+44 7700 900123", "0044 7700 900123", or a national number in `country`. Returns `nil` for
    /// anything that cannot be a real number there: letters, too few or too many digits, an area code
    /// that cannot exist.
    public static func parse(_ input: String, country: PhoneCountry) -> PhoneNumber? {
        let allowedSeparators = CharacterSet(charactersIn: " -().\u{00A0}")
        var text = ""
        for scalar in input.unicodeScalars {
            if scalar == "+", text.isEmpty {
                text.append("+")
            } else if CharacterSet.decimalDigits.contains(scalar), scalar.isASCII {
                text.unicodeScalars.append(scalar)
            } else if allowedSeparators.contains(scalar) {
                continue
            } else {
                return nil
            }
        }
        if text.hasPrefix("00") {
            text = "+" + text.dropFirst(2)
        }
        let dial: String
        var national: String
        var matched = country
        if text.hasPrefix("+") {
            // International: find the calling code, longest first.
            let digits = String(text.dropFirst())
            guard let found = PhoneCountry.all
                .sorted(by: { $0.dialCode.count > $1.dialCode.count })
                .first(where: { digits.hasPrefix($0.dialCode) && digits.count > $0.dialCode.count })
            else { return nil }
            // "+1" is shared: pick the region that makes the number valid.
            matched = PhoneCountry.all.first { $0.dialCode == found.dialCode && $0.iso == country.iso } ?? found
            dial = found.dialCode
            national = String(digits.dropFirst(found.dialCode.count))
        } else {
            dial = country.dialCode
            national = text
        }
        if matched.usesTrunkZero, national.hasPrefix("0") {
            national.removeFirst()
        }
        // North American numbers are sometimes typed with the leading 1.
        if dial == "1", national.count == 11, national.hasPrefix("1") {
            national.removeFirst()
        }
        guard national.allSatisfy(\.isNumber), matched.nationalLength.contains(national.count) else { return nil }
        if dial == "1", let first = national.first, !("2" ... "9").contains(first) {
            return nil
        }
        let total = dial.count + national.count
        guard (8 ... 15).contains(total) else { return nil }
        return PhoneNumber(e164: "+" + dial + national, dialCode: dial)
    }

    /// Spaced for reading: "+1 (415) 555-0123" for North America, groups otherwise.
    public var display: String {
        let national = String(e164.dropFirst(1 + dialCode.count))
        if dialCode == "1", national.count == 10 {
            let a = national.prefix(3), b = national.dropFirst(3).prefix(3), c = national.suffix(4)
            return "+1 (\(a)) \(b)-\(c)"
        }
        var groups: [String] = []
        var rest = Substring(national)
        while !rest.isEmpty {
            let size = rest.count > 4 ? 3 : rest.count
            groups.append(String(rest.prefix(size)))
            rest = rest.dropFirst(size)
        }
        return "+\(dialCode) " + groups.joined(separator: " ")
    }

    /// For showing back to the person without displaying all of it: "+1 ••• ••• 0123".
    public var masked: String {
        "+\(dialCode) ••• ••• \(e164.suffix(4))"
    }

    /// Formats national digits as they are typed, for the field. Only reformats; never validates.
    public static func formatAsTyped(_ input: String, country: PhoneCountry) -> String {
        let digits = input.filter { $0.isNumber && $0.isASCII }
        guard country.dialCode == "1" else { return String(digits.prefix(15)) }
        let d = String(digits.prefix(10))
        switch d.count {
        case 0: return ""
        case 1 ... 3: return d
        case 4 ... 6: return "(\(d.prefix(3))) \(d.dropFirst(3))"
        default: return "(\(d.prefix(3))) \(d.dropFirst(3).prefix(3))-\(d.dropFirst(6))"
        }
    }
}

/// What can go wrong signing in by phone, in words a person can act on. No case carries a phone
/// number, a code or anything the service returned.
public enum PhoneAuthError: Error, Equatable, Sendable, LocalizedError {
    case invalidNumber
    case tooManyRequests(retryAfter: TimeInterval?)
    case invalidCode
    case expiredCode
    /// This build has no sign-in service to send a code through.
    case notConfigured
    case unavailable

    public var errorDescription: String? {
        switch self {
        case .invalidNumber: "That doesn't look like a phone number. Check the country and the digits."
        case .tooManyRequests: "Too many tries. Please wait a little before asking for another code."
        case .invalidCode: "That code isn't right. Check the message and try again."
        case .expiredCode: "That code has expired. Ask for a new one."
        case .notConfigured: "Phone sign-in isn't available in this build. Use email or Google."
        case .unavailable: "Couldn't reach the sign-in service. Check your connection and try again."
        }
    }
}

/// Sign in with a code sent by text message. The code is checked by the sign-in service, never on
/// the device, and is never stored.
public protocol PhoneAuthenticating: Sendable {
    /// Sends a one-time code by SMS. Creates nothing until the code is verified.
    func requestCode(for number: PhoneNumber) async throws
    /// Exchanges the code for a session: the account is created on first use, and a returning number
    /// signs in to the same account.
    func verify(code: String, for number: PhoneNumber) async throws -> AuthSession
}
