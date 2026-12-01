import Foundation
import InItCore
import Testing

@Suite("Contact discovery")
struct ContactDiscoveryTests {
    @Test("Emails are compared lowercased; anything that isn't an address is left out")
    func emails() {
        #expect(ContactNormalizer.email("  Sam.Rivera@Example.COM ") == "sam.rivera@example.com")
        #expect(ContactNormalizer.email("not an email") == nil)
        #expect(ContactNormalizer.email("a@b") == nil)
        #expect(ContactNormalizer.email("@example.com") == nil)
    }

    @Test("Phone numbers become international, using the device's country only when the number has none")
    func phones() {
        #expect(ContactNormalizer.phone("+1 (555) 123-0001", callingCode: "44") == "+15551230001")
        #expect(ContactNormalizer.phone("(555) 123-0001", callingCode: "1") == "+15551230001")
        #expect(ContactNormalizer.phone("1 555 123 0001", callingCode: "1") == "+15551230001")
        #expect(ContactNormalizer.phone("07700 900123", callingCode: "44") == "+447700900123")
        #expect(ContactNormalizer.phone("0044 7700 900123", callingCode: "1") == "+447700900123")
        #expect(ContactNormalizer.phone("555 0001", callingCode: nil) == nil, "without a country a national number can't be placed")
        #expect(ContactNormalizer.phone("12", callingCode: "1") == nil)
    }

    @Test("Each identifier is sent once, within the limit, and answers come back to the right contacts")
    func roundTrip() {
        let me = UserID()
        let sam = DeviceContact(id: "c1", name: "Sam", emails: ["SAM@example.com"], phones: ["+15551230001"])
        let samWork = DeviceContact(id: "c2", name: "Sam (work)", emails: ["sam@example.com"], phones: [])
        let alex = DeviceContact(id: "c3", name: "Alex", emails: [], phones: ["(555) 123-0009"])
        let noDetails = DeviceContact(id: "c4", name: "Just a name", emails: [], phones: [])
        let request = ContactNormalizer.request(for: [sam, samWork, alex, noDetails], callingCode: "1")
        #expect(request.emails == ["sam@example.com"], "the same address from two cards is sent once")
        #expect(request.phones == ["+15551230001", "+15551230009"])
        #expect(request.emailOwners == [["c1", "c2"]])

        let samAccount = FriendProfile(id: UserID(), handle: "sam", displayName: "Sam Rivera")
        let rows: [(list: String, index: Int, profile: FriendProfile, relationship: ContactMatch.Relationship)] = [
            ("email", 0, samAccount, .none),
            ("phone", 0, samAccount, .none), // found by email and phone: one account, one row
            ("phone", 7, samAccount, .none), // an index the request never had is ignored
        ]
        let results = ContactNormalizer.results(
            rows: rows, emailOwners: request.emailOwners, phoneOwners: request.phoneOwners,
            contacts: [sam, samWork, alex, noDetails], viewer: me
        )
        #expect(results.matches.count == 1 && results.matches[0].contactIDs == ["c1", "c2"])
        #expect(results.unmatched.map(\.id) == ["c3"], "Alex can be invited; a card with no details can't")

        let many = (0 ..< 700).map { DeviceContact(id: "\($0)", name: "", emails: ["p\($0)@example.com"], phones: []) }
        let capped = ContactNormalizer.request(for: many, callingCode: "1")
        #expect(capped.emails.count + capped.phones.count == ContactNormalizer.maximumIdentifiers)
    }

    @Test("Reading contacts is possible only with full or limited access")
    func access() {
        #expect(ContactsAccess.authorized.canRead && ContactsAccess.limited.canRead)
        #expect(!ContactsAccess.denied.canRead && !ContactsAccess.notDetermined.canRead && !ContactsAccess.unavailable.canRead)
        #expect(!DiscoverySettings().byEmail && !DiscoverySettings().byPhone, "nobody is discoverable unless they choose to be")
    }
}
