import Foundation
import InItCore
#if canImport(Contacts) && os(iOS)
    import Contacts

    /// The address book, through Apple's Contacts framework. Reads names, emails and phone numbers
    /// only, keeps nothing, and asks for access only when the person taps "Find my friends".
    /// With limited access (iOS 18) only the contacts the person picked are visible.
    public struct DeviceContactBook: ContactBookReading {
        public init() {}

        public func access() async -> ContactsAccess {
            Self.map(CNContactStore.authorizationStatus(for: .contacts))
        }

        public func requestAccess() async -> ContactsAccess {
            let current = await access()
            guard current == .notDetermined else { return current }
            _ = try? await CNContactStore().requestAccess(for: .contacts)
            return await access()
        }

        public func contacts() async -> [DeviceContact] {
            guard await access().canRead else { return [] }
            return await Task.detached(priority: .userInitiated) {
                let keys: [any CNKeyDescriptor] = [
                    CNContactGivenNameKey as NSString, CNContactFamilyNameKey as NSString, CNContactNicknameKey as NSString,
                    CNContactEmailAddressesKey as NSString, CNContactPhoneNumbersKey as NSString,
                ]
                var result: [DeviceContact] = []
                let request = CNContactFetchRequest(keysToFetch: keys)
                try? CNContactStore().enumerateContacts(with: request) { contact, _ in
                    let name = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                    result.append(DeviceContact(
                        id: contact.identifier,
                        name: name.isEmpty ? contact.nickname : name,
                        emails: contact.emailAddresses.map { $0.value as String },
                        phones: contact.phoneNumbers.map(\.value.stringValue)
                    ))
                }
                return result
            }.value
        }

        static func map(_ status: CNAuthorizationStatus) -> ContactsAccess {
            switch status {
            case .notDetermined: .notDetermined
            case .authorized: .authorized
            case .limited: .limited
            case .denied: .denied
            case .restricted: .restricted
            @unknown default: .denied
            }
        }
    }
#endif
