import Foundation
import InItCore
import Testing

@Suite("Pod roster: who is drawn in a circle's pod")
struct PodRosterTests {
    private func id(_ n: Int) -> UserID {
        UserID(UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))!)
    }

    private func people(_ count: Int, ownerIndex: Int = 0) -> [PodCandidate] {
        (0 ..< count).map { index in
            PodCandidate(
                userID: id(index + 1),
                displayName: "Member \(index + 1)",
                appearance: MiloAppearance(colorID: ["matcha", "peach", "sky", "lilac"][index % 4]),
                role: index == ownerIndex ? .owner : .member
            )
        }
    }

    @Test("A small circle seats every member, with their own look")
    func small() {
        let members = people(4)
        let roster = PodRoster.make(candidates: members, viewer: id(2), limit: 8)
        #expect(roster.access == .open)
        #expect(roster.seats.count == 4)
        #expect(roster.overflow == 0)
        #expect(roster.memberCount == 4)
        #expect(Set(roster.seats.map(\.userID)) == Set(members.map(\.userID)))
        for seat in roster.seats {
            let original = members.first { $0.userID == seat.userID }
            #expect(seat.appearance == original?.appearance, "a circle never restyles a member's Milo")
        }
        #expect(roster.seats.filter(\.isViewer).map(\.userID) == [id(2)])
    }

    @Test("The viewer sits in the middle of the row")
    func viewerCentred() {
        let roster = PodRoster.make(candidates: people(5), viewer: id(1), limit: 8)
        #expect(roster.seats[2].isViewer)
        let onlyMe = PodRoster.make(candidates: people(1), viewer: id(1), limit: 8)
        #expect(onlyMe.seats.map(\.isViewer) == [true])
    }

    @Test("A large circle shows a representative few and counts the rest exactly")
    func large() {
        let roster = PodRoster.make(candidates: people(28, ownerIndex: 20), viewer: id(15), limit: 5)
        #expect(roster.seats.count == 5)
        #expect(roster.overflow == 23)
        #expect(roster.memberCount == 28)
        let seated = Set(roster.seats.map(\.userID))
        #expect(seated.contains(id(15)), "the viewer always has a seat")
        #expect(seated.contains(id(21)), "the owner is among the representatives")
    }

    @Test("When only some members were loaded, the count still matches the circle's real size")
    func partialLoad() {
        let roster = PodRoster.make(candidates: people(6), viewer: id(1), memberCount: 1204, limit: 5)
        #expect(roster.seats.count == 5)
        #expect(roster.memberCount == 1204)
        #expect(roster.overflow == 1199)
    }

    @Test("Membership changes change the pod: a new member appears, a departed one is gone")
    func membershipChanges() {
        var members = people(3)
        let before = PodRoster.make(candidates: members, viewer: id(1), limit: 8)
        members.append(PodCandidate(userID: id(9), displayName: "New", appearance: MiloAppearance(hatID: "beanie")))
        let joined = PodRoster.make(candidates: members, viewer: id(1), limit: 8)
        #expect(joined.seats.count == before.seats.count + 1)
        #expect(joined.seats.contains { $0.userID == id(9) && $0.appearance.hatID == "beanie" })
        members.removeAll { $0.userID == id(2) }
        let left = PodRoster.make(candidates: members, viewer: id(1), limit: 8)
        #expect(!left.seats.contains { $0.userID == id(2) })
        #expect(left.memberCount == 3)
    }

    @Test("Seating order is stable: the same members always sit in the same places")
    func stable() {
        let members = people(12)
        let first = PodRoster.make(candidates: members, viewer: id(4), limit: 5)
        let second = PodRoster.make(candidates: members, viewer: id(4), limit: 5)
        #expect(first == second)
        #expect(PodRoster.make(candidates: members + members, viewer: id(4), limit: 5) == first, "duplicates don't take two seats")
    }

    @Test("An empty circle has an open, empty pod")
    func empty() {
        let roster = PodRoster.make(candidates: [], viewer: id(1), limit: 8)
        #expect(roster.seats.isEmpty)
        #expect(roster.overflow == 0)
        #expect(roster.memberCount == 0)
        #expect(roster.access == .open)
    }

    @Test("Blocked people are removed from the pod and from its count, in both directions")
    func blocked() {
        let members = people(5)
        let roster = PodRoster.make(candidates: members, viewer: id(1), blocked: [id(3)], limit: 8)
        #expect(!roster.seats.contains { $0.userID == id(3) })
        #expect(roster.seats.count == 4)
        #expect(roster.overflow == 0, "a blocked member is not hinted at through a '+1 more'")
        #expect(roster.memberCount == 4)

        var book = BlockBook()
        book.setBlocked(true, user: id(1), by: id(3))
        #expect(book.hidden(from: id(1)) == [id(3)], "being blocked hides them from you too")
        #expect(book.hidden(from: id(3)) == [id(1)])
        #expect(book.hidden(from: id(2)).isEmpty)
        book.setBlocked(false, user: id(1), by: id(3))
        #expect(book.hidden(from: id(1)).isEmpty)
        book.setBlocked(true, user: id(3), by: id(3))
        #expect(book.blocked(by: id(3)).isEmpty, "nobody can block themselves")
    }

    @Test("A member who hides their Milo is counted but not drawn; the viewer always sees their own")
    func hiddenMilo() {
        var members = people(4)
        members[1].hidesMilo = true
        let roster = PodRoster.make(candidates: members, viewer: id(1), limit: 8)
        #expect(!roster.seats.contains { $0.userID == id(2) })
        #expect(roster.seats.count == 3)
        #expect(roster.overflow == 1)
        #expect(roster.memberCount == 4)
        let asThem = PodRoster.make(candidates: members, viewer: id(2), limit: 8)
        #expect(asThem.seats.contains { $0.userID == id(2) && $0.isViewer })
    }

    @Test("Only members see into a circle's pod, whatever kind of circle it is")
    func privacy() {
        for visibility in CircleVisibility.allCases {
            #expect(PodRoster.access(visibility: visibility, viewerIsMember: false) == .closed, "\(visibility) roster is members-only")
            #expect(PodRoster.access(visibility: visibility, viewerIsMember: true) == .open)
        }
        let closed = PodRoster.closed(memberCount: 88)
        #expect(closed.seats.isEmpty)
        #expect(closed.memberCount == 88)
        #expect(closed.access == .closed)
    }

    @Test("A missing look draws the default Milo; unknown or retired cosmetics fall back per slot")
    func appearanceFallback() {
        let catalog = CosmeticCatalog.standard
        // Someone who never chose a look is Milo as he always was, leaf included.
        #expect(catalog.portable(nil) == MiloAppearance(headLeafID: "firstLeaf"))
        let fromNewerBuild = MiloAppearance(colorID: "peach", outfitID: "jetpack-2029", accessoryID: "glasses", hatID: "retired-hat")
        let safe = catalog.portable(fromNewerBuild)
        #expect(safe.colorID == "peach")
        #expect(safe.accessoryID == "glasses")
        #expect(safe.outfitID == "classic")
        #expect(safe.hatID == "none")
        let roster = PodRoster.make(
            candidates: [
                PodCandidate(userID: id(1), displayName: "A", appearance: nil),
                PodCandidate(userID: id(2), displayName: "B", appearance: fromNewerBuild)
            ],
            viewer: id(1),
            limit: 8
        )
        #expect(roster.seats.first { $0.userID == id(1) }?.appearance == MiloAppearance(headLeafID: "firstLeaf"))
        #expect(roster.seats.first { $0.userID == id(2) }?.appearance == safe)
    }

    @Test("A look is a small, versioned set of ids and carries nothing private")
    func descriptor() throws {
        let look = MiloAppearance(colorID: "sky", outfitID: "scholar", accessoryID: "glasses", hatID: "none")
        let data = try JSONEncoder().encode(look)
        #expect(data.count < 400, "small enough to sync cheaply")
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(json.keys) == [
            "version",
            "colorID",
            "outfitID",
            "accessoryID",
            "hatID",
            "expressionID",
            "shoesID",
            "backgroundID",
            "decorationID",
            "headLeafID"
        ])
        #expect(json["version"] as? Int == MiloAppearance.currentVersion)
        #expect(try JSONDecoder().decode(MiloAppearance.self, from: data) == look)

        // Saved before versions existed.
        let legacy = try JSONDecoder().decode(
            MiloAppearance.self,
            from: Data(#"{"colorID":"peach","outfitID":"gym","accessoryID":"bow"}"#.utf8)
        )
        #expect(legacy.version == 1)
        #expect(legacy.colorID == "peach" && legacy.outfitID == "gym" && legacy.hatID == "none")
        // Written by a newer build with a slot this one doesn't know.
        let newer = try JSONDecoder().decode(
            MiloAppearance.self,
            from: Data(#"{"version":7,"colorID":"lilac","tailID":"curly","hatID":"cap"}"#.utf8)
        )
        #expect(newer.version == MiloAppearance.currentVersion)
        #expect(newer.colorID == "lilac" && newer.hatID == "cap")
    }
}
