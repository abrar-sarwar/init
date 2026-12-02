import Foundation
import Testing
@testable import InItCore

@Suite("Phone numbers")
struct PhoneNumberTests {
    private let us = PhoneCountry.country(forRegion: "US")
    private let gb = PhoneCountry.country(forRegion: "GB")
    private let au = PhoneCountry.country(forRegion: "AU")

    @Test("Common formats normalize to the same E.164")
    func normalizes() {
        for text in [
            "4155550123",
            "(415) 555-0123",
            "415.555.0123",
            "415 555 0123",
            "+1 415 555 0123",
            "1 (415) 555-0123",
            "001 415 555 0123"
        ] {
            #expect(PhoneNumber.parse(text, country: us)?.e164 == "+14155550123", "\(text)")
        }
    }

    @Test("A leading trunk zero is dropped where it is used")
    func trunkZero() {
        #expect(PhoneNumber.parse("07700 900123", country: gb)?.e164 == "+447700900123")
        #expect(PhoneNumber.parse("+44 7700 900123", country: gb)?.e164 == "+447700900123")
        #expect(PhoneNumber.parse("0412 345 678", country: au)?.e164 == "+61412345678")
    }

    @Test("An international number is read by its own calling code, whatever country is selected")
    func international() {
        #expect(PhoneNumber.parse("+44 7700 900123", country: us)?.e164 == "+447700900123")
        #expect(PhoneNumber.parse("0044 7700 900123", country: us)?.e164 == "+447700900123")
    }

    @Test("Things that cannot be phone numbers are refused")
    func refuses() {
        for text in [
            "",
            "abc",
            "415-555-01x3",
            "12345",
            "415555012",
            "41555501234",
            "(015) 555-0123",
            "+",
            "+999 1234567",
            "+1 41555501234567"
        ] {
            #expect(PhoneNumber.parse(text, country: us) == nil, "\(text)")
        }
        // A North American area code cannot start with 0 or 1.
        #expect(PhoneNumber.parse("1155550123", country: us) == nil)
    }

    @Test("E.164 is a plus, 8 to 15 digits, and nothing else")
    func shape() {
        for country in PhoneCountry.all {
            let length = country.nationalLength.lowerBound
            let sample = String(repeating: "5", count: length)
            // Skip combinations that are too short in total to be a number at all.
            guard let number = PhoneNumber.parse("+\(country.dialCode)\(sample)", country: country) else { continue }
            #expect(number.e164.hasPrefix("+"))
            let digits = number.e164.dropFirst()
            let allDigits = digits.allSatisfy { $0.isNumber }
            #expect(allDigits)
            #expect((8 ... 15).contains(digits.count))
            #expect(number.dialCode == country.dialCode)
        }
    }

    @Test("Display and masked forms")
    func display() throws {
        let number = try #require(PhoneNumber.parse("4155550123", country: us))
        #expect(number.display == "+1 (415) 555-0123")
        #expect(number.masked == "+1 ••• ••• 0123")
        #expect(number.masked.range(of: "415") == nil, "the masked form hides the area code and prefix")
        #expect(PhoneNumber.formatAsTyped("415555", country: us) == "(415) 555")
        #expect(PhoneNumber.formatAsTyped("4155550123", country: us) == "(415) 555-0123")
        #expect(PhoneNumber.formatAsTyped("abc415", country: us) == "415")
    }

    @Test("Country list is sound")
    func countries() {
        #expect(Set(PhoneCountry.all.map(\.iso)).count == PhoneCountry.all.count, "no duplicate regions")
        #expect(PhoneCountry.country(forRegion: "gb").iso == "GB")
        #expect(PhoneCountry.country(forRegion: "ZZ").iso == "US", "an unknown region falls back to the US")
        #expect(PhoneCountry.country(forRegion: "DE").flag == "🇩🇪")
    }

    @Test("Error messages never carry a number or a code")
    func errorMessages() {
        let errors: [PhoneAuthError] = [
            .invalidNumber,
            .tooManyRequests(retryAfter: 30),
            .invalidCode,
            .expiredCode,
            .notConfigured,
            .unavailable
        ]
        for error in errors {
            let message = error.errorDescription ?? ""
            #expect(!message.isEmpty)
            #expect(message.rangeOfCharacter(from: .decimalDigits) == nil, "\(message)")
        }
    }
}
