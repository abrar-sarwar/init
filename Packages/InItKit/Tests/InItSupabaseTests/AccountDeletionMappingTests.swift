import Foundation
import InItCore
import Testing
@testable import InItSupabase

@Suite("Account deletion error mapping")
struct AccountDeletionMappingTests {
    @Test("Connection problems are offline, so the person is told nothing was deleted and can retry")
    func offline() {
        for code in [URLError.notConnectedToInternet, .timedOut, .networkConnectionLost, .cannotFindHost] {
            #expect(SupabaseAuthRepository.deletionError(URLError(code), signedOutIsKnown: false) == .offline)
        }
    }

    @Test("A refused or failed call is a plain failure")
    func failure() {
        struct Boom: Error {}
        #expect(SupabaseAuthRepository.deletionError(Boom(), signedOutIsKnown: false) == .failed)
    }

    @Test("Someone else's session is unauthorized, not a failure to retry")
    func unauthorized() {
        #expect(SupabaseAuthRepository.deletionError(RepositoryError.unauthorized, signedOutIsKnown: false) == .probablyDeleted)
        #expect(SupabaseAuthRepository.deletionError(RepositoryError.unauthorized, signedOutIsKnown: true) == .notSignedIn)
    }
}
