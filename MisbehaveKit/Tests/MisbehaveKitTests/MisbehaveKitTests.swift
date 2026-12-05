import CloudKit
import Foundation
import ImageIO
import Testing
@testable import MisbehaveKit

private func makeConnection(id: String = "conn-1", side: Side = .owner, events: [PointEvent] = []) -> Connection {
    Connection(
        id: id,
        zoneOwner: CKCurrentUserDefaultName,
        side: side,
        phase: .active,
        myRole: .goodboy,
        myName: "Me",
        partnerRole: .goodgirl,
        partnerName: "Anna",
        events: events
    )
}

@Suite struct ScoreTests {
    @Test func scoreIsTheSumOfTheOtherSidesDeltas() {
        let connection = makeConnection(side: .owner, events: [
            PointEvent(from: .participant, delta: 1),
            PointEvent(from: .participant, delta: 1),
            PointEvent(from: .participant, delta: -1),
            PointEvent(from: .owner, delta: 1),
        ])
        #expect(connection.myScore == 1)
        #expect(connection.partnerScore == 1)
    }

    @Test func theSameConnectionReadsMirroredFromTheOtherSide() {
        let events = [PointEvent(from: .owner, delta: 1), PointEvent(from: .owner, delta: 1), PointEvent(from: .participant, delta: -1)]
        let owner = makeConnection(side: .owner, events: events)
        let participant = makeConnection(side: .participant, events: events)
        #expect(owner.myScore == participant.partnerScore)
        #expect(owner.partnerScore == participant.myScore)
        #expect(participant.myScore == 2)
    }

    @Test func anEventCountsOnlyOnce() {
        var connection = makeConnection()
        let event = PointEvent(id: "e1", from: .participant, delta: 1)
        let first = connection.insert(event)
        let second = connection.insert(event)
        #expect(first == .added)
        #expect(second == .unchanged)
        #expect(connection.myScore == 1)
    }

    @Test func theWidgetNoteIsTheNewestOneFromThePartner() {
        let connection = makeConnection(side: .owner, events: [
            PointEvent(id: "a", from: .participant, delta: 1, comment: "older", createdAt: Date(timeIntervalSince1970: 10)),
            PointEvent(id: "b", from: .participant, delta: -1, comment: "newer", createdAt: Date(timeIntervalSince1970: 20)),
            PointEvent(id: "c", from: .participant, delta: 1, createdAt: Date(timeIntervalSince1970: 30)),
            PointEvent(id: "d", from: .owner, delta: 1, comment: "mine", createdAt: Date(timeIntervalSince1970: 40)),
        ])
        #expect(connection.latestReceivedNote?.comment == "newer")
    }

    @Test func aConfirmedCopyClearsTheUnsentFlag() {
        var connection = makeConnection()
        connection.insert(PointEvent(id: "e1", from: .owner, delta: 1, unsent: true))
        #expect(connection.hasUnsentEvents)
        let changed = connection.insert(PointEvent(id: "e1", from: .owner, delta: 1))
        #expect(changed == .confirmed)
        #expect(!connection.hasUnsentEvents)
        #expect(connection.events.count == 1)
    }
}

@Suite struct EditAndDeleteTests {
    @Test func aChangedNoteFromThePartnerReplacesTheOldOne() {
        var connection = makeConnection(events: [PointEvent(id: "e1", from: .participant, delta: 1, comment: "old")])
        let edited = Date(timeIntervalSince1970: 500)
        let result = connection.insert(PointEvent(id: "e1", from: .participant, delta: 1, comment: "new", editedAt: edited))
        #expect(result == .edited)
        #expect(connection.events.count == 1)
        #expect(connection.events[0].comment == "new")
        #expect(connection.events[0].editedAt == edited)
        #expect(connection.myScore == 1)
    }

    @Test func aNoteChangedHereWinsUntilCloudKitHasIt() {
        var connection = makeConnection(events: [PointEvent(id: "e1", from: .owner, delta: 1, comment: "new", unsent: true)])
        #expect(connection.insert(PointEvent(id: "e1", from: .owner, delta: 1, comment: "old")) == .unchanged)
        #expect(connection.events[0].comment == "new")
        #expect(connection.events[0].unsent)
        #expect(connection.insert(PointEvent(id: "e1", from: .owner, delta: 1, comment: "new")) == .confirmed)
        #expect(!connection.events[0].unsent)
    }

    @Test func aPointTakenBackHereDoesNotComeBack() {
        var connection = makeConnection(events: [PointEvent(id: "e1", from: .owner, delta: 1, comment: "oops")])
        connection.removeEvent("e1")
        connection.pendingDeletions.insert("e1")
        #expect(connection.hasUnsentEvents)
        #expect(connection.insert(PointEvent(id: "e1", from: .owner, delta: 1, comment: "oops")) == .unchanged)
        #expect(connection.events.isEmpty)
        #expect(connection.partnerScore == 0)
    }

    @Test func pointsCanOnlyBeTakenBackForTwoMinutes() {
        let given = Date(timeIntervalSince1970: 1000)
        let event = PointEvent(from: .owner, delta: 1, createdAt: given)
        #expect(event.canBeDeleted(at: given.addingTimeInterval(119)))
        #expect(!event.canBeDeleted(at: given.addingTimeInterval(121)))
    }

    @Test func theSnapshotCarriesOutEditsAndDeletionsFromTheInbox() {
        var state = StoreState()
        state.connections = [makeConnection(events: [
            PointEvent(id: "kept", from: .participant, delta: 1, comment: "old"),
            PointEvent(id: "gone", from: .participant, delta: 1, comment: "oops"),
        ])]
        var zone = ZoneInbox()
        zone.insert(PointEvent(id: "kept", from: .participant, delta: 1, comment: "new"))
        zone.delete("gone")
        var inbox = Inbox()
        inbox.zones["conn-1"] = zone

        state.absorb(inbox)
        #expect(state.connections[0].events.map(\.id) == ["kept"])
        #expect(state.connections[0].events[0].comment == "new")
        #expect(state.connections[0].myScore == 1)

        // Once the app has both, the inbox lets go of them.
        inbox.prune(against: state)
        #expect(inbox.zones["conn-1"]?.events.isEmpty == true)
        #expect(inbox.zones["conn-1"]?.deletedEventIDs.isEmpty == true)
    }

    @Test func pruningKeepsAnEditTheAppHasNotSeen() {
        var state = StoreState()
        state.connections = [makeConnection(events: [PointEvent(id: "e1", from: .participant, delta: 1, comment: "old")])]
        var zone = ZoneInbox()
        zone.insert(PointEvent(id: "e1", from: .participant, delta: 1, comment: "new"))
        var inbox = Inbox()
        inbox.zones["conn-1"] = zone
        inbox.prune(against: state)
        #expect(inbox.zones["conn-1"]?.events.map(\.comment) == ["new"])
    }

    @Test func olderInboxFilesStillLoad() throws {
        let json = #"{"zones":{"conn-1":{"events":[]}}}"#
        let inbox = try JSONDecoder().decode(Inbox.self, from: Data(json.utf8))
        #expect(inbox.zones["conn-1"]?.deletedEventIDs.isEmpty == true)
    }

    @Test func changesReadAsTakenBackAndNewNotes() {
        let changes = [PointChangeSummary(connectionID: "c", partnerName: "Anna", role: .goodboy, editedComments: ["made coffee"], takenBack: [1])]
        let text = PushText.content(forChanges: changes)
        #expect(text?.title == "Anna")
        #expect(text?.body == "Took back the +1 goodboy point\nChanged a note: \u{201C}made coffee\u{201D}")
    }
}

@Suite struct StoreTests {
    private func temporaryStore() -> LocalStore {
        LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    @Test func stateSurvivesARoundTrip() throws {
        let store = temporaryStore()
        var state = StoreState()
        state.profile = LocalProfile(role: .goodgirl, displayName: "Mia")
        state.connections = [makeConnection(events: [PointEvent(from: .participant, delta: 1)])]
        try store.saveState(state)
        #expect(store.loadState() == state)
    }

    @Test func olderEventsWithoutANoteStillLoad() throws {
        let json = #"{"id":"e1","from":"owner","delta":1,"createdAt":0}"#
        let event = try JSONDecoder().decode(PointEvent.self, from: Data(json.utf8))
        #expect(event.comment == "")
    }

    @Test func aMissingFileIsAnEmptyState() {
        #expect(temporaryStore().loadState() == StoreState())
    }

    @Test func olderFilesWithoutNewFieldsStillLoad() throws {
        let json = #"{"connections":[],"profile":{"role":"goodboy","displayName":""}}"#
        let state = try JSONDecoder().decode(StoreState.self, from: Data(json.utf8))
        #expect(state.profile?.role == .goodboy)
        #expect(state.prefs == Prefs())
    }

    @Test func theSnapshotMergesTheInbox() throws {
        let store = temporaryStore()
        var state = StoreState()
        state.connections = [makeConnection(events: [PointEvent(id: "known", from: .participant, delta: 1)])]
        try store.saveState(state)

        var zone = ZoneInbox()
        zone.insert(PointEvent(id: "known", from: .participant, delta: 1))
        zone.insert(PointEvent(id: "new", from: .participant, delta: 1))
        var inbox = Inbox()
        inbox.zones["conn-1"] = zone
        inbox.zones["gone"] = ZoneInbox()
        try store.saveInbox(inbox)

        #expect(store.snapshot().connections[0].myScore == 2)
    }

    @Test func pruningDropsUnknownZonesAndKnownEvents() {
        var state = StoreState()
        state.connections = [makeConnection(events: [PointEvent(id: "known", from: .participant, delta: 1)])]
        var zone = ZoneInbox()
        zone.insert(PointEvent(id: "known", from: .participant, delta: 1))
        zone.insert(PointEvent(id: "new", from: .participant, delta: -1))
        var inbox = Inbox()
        inbox.zones["conn-1"] = zone
        inbox.zones["gone"] = ZoneInbox()
        inbox.prune(against: state)
        #expect(inbox.zones.keys.sorted() == ["conn-1"])
        #expect(inbox.zones["conn-1"]?.events.map(\.id) == ["new"])
    }
}

@Suite struct CloudSchemaTests {
    private let zoneID = CKRecordZone.ID(zoneName: "conn-1", ownerName: CKCurrentUserDefaultName)

    @Test func aPointSurvivesTheRecordRoundTrip() {
        let event = PointEvent(id: "e1", from: .participant, delta: -1, createdAt: Date(timeIntervalSince1970: 1000))
        let record = CloudSchema.pointRecord(event, in: zoneID)
        #expect(record.recordType == "PointFromParticipant")
        #expect(CloudSchema.event(from: record) == event)
    }

    @Test func aNoteTravelsWithThePoint() {
        let event = PointEvent(id: "e2", from: .owner, delta: 1, comment: "made me coffee", createdAt: Date(timeIntervalSince1970: 1000))
        let record = CloudSchema.pointRecord(event, in: zoneID)
        #expect(CloudSchema.hasComment(record))
        #expect(CloudSchema.event(from: record) == event)
    }

    @Test func aPointCanGoOutWithoutItsNote() {
        let event = PointEvent(id: "e3", from: .owner, delta: -1, comment: "late again")
        let record = CloudSchema.pointRecord(event, in: zoneID, includingComment: false)
        #expect(!CloudSchema.hasComment(record))
        #expect(CloudSchema.event(from: record)?.comment == "")
    }

    @Test func notesAreOneTrimmedLine() {
        #expect(AppConfig.cleanComment("  so\nsweet \n") == "so sweet")
        #expect(AppConfig.cleanComment(String(repeating: "a", count: 500)).count == AppConfig.maxCommentLength)
    }

    @Test func deltasOtherThanOneAreIgnored() {
        let record = CKRecord(recordType: "PointFromOwner", recordID: CKRecord.ID(recordName: "e1", zoneID: zoneID))
        record["delta"] = Int64(500)
        #expect(CloudSchema.event(from: record) == nil)
    }

    @Test func aProfileSurvivesTheRecordRoundTrip() {
        let record = CloudSchema.profileRecord(side: .participant, role: .goodgirl, name: "Anna", in: zoneID)
        #expect(record.recordID.recordName == "participant")
        #expect(CloudSchema.profile(from: record) == .init(side: .participant, role: .goodgirl, name: "Anna"))
    }

    @Test func systemFieldsAreReusedOnlyForTheSameRecord() {
        let original = CloudSchema.profileRecord(side: .owner, role: .goodboy, name: "Ben", in: zoneID)
        let fields = CloudSchema.encodeSystemFields(of: original)
        let same = CloudSchema.profileRecord(side: .owner, role: .goodgirl, name: "Ben", in: zoneID, systemFields: fields)
        #expect(same.recordID == original.recordID)
        let other = CloudSchema.profileRecord(side: .participant, role: .goodgirl, name: "Ben", in: zoneID, systemFields: fields)
        #expect(other.recordID.recordName == "participant")
    }

    @Test func connectionLinksRoundTrip() throws {
        let url = try #require(AppConfig.connectionURL(id: "conn-ABC"))
        #expect(AppConfig.connectionID(from: url) == "conn-ABC")
        #expect(AppConfig.connectionID(from: URL(string: "https://example.com/conn-ABC")!) == nil)
    }
}

@Suite struct PushTextTests {
    @Test func signedNumbersUseARealMinus() {
        #expect(PushText.signed(3) == "+3")
        #expect(PushText.signed(-1) == "\u{2212}1")
    }

    @Test func aSinglePointNamesTheRole() {
        #expect(PushText.phrase(delta: 1, role: .goodgirl) == "+1 goodgirl point")
        #expect(PushText.phrase(delta: 3, role: .goodboy) == "+3 goodboy points")
        #expect(PushText.phrase(delta: -1, role: .goodboy) == "\u{2212}1 goodboy point")
    }

    @Test func scoresSayPoints() {
        #expect(PushText.points(12, role: .goodgirl) == "12 goodgirl points")
        #expect(PushText.points(1, role: .goodboy) == "1 goodboy point")
        #expect(PushText.points(-1, role: .goodboy) == "-1 goodboy point")
    }

    @Test func oneConnectionUsesThePartnerAsTitle() {
        let content = PushText.content(for: [PointSummary(connectionID: "a", partnerName: "Anna", role: .goodboy, delta: 2)])
        #expect(content?.title == "Anna")
        #expect(content?.body == "+2 goodboy points")
    }

    @Test func theNotesFollowThePoints() {
        let content = PushText.content(for: [PointSummary(connectionID: "a", partnerName: "Anna", role: .goodgirl, delta: 2, comments: ["coffee", "flowers"])])
        #expect(content?.body == "+2 goodgirl points\n\u{201C}coffee\u{201D}\n\u{201C}flowers\u{201D}")
    }

    @Test func aNicknameWinsOverThePartnersOwnName() {
        var connection = makeConnection()
        #expect(connection.partnerDisplayName == "Anna")
        connection.partnerNickname = "Bunny"
        #expect(connection.partnerDisplayName == "Bunny")
        connection.partnerNickname = ""
        #expect(connection.partnerShownName == "Anna")
    }

    @Test func severalConnectionsGetALineEach() {
        let content = PushText.content(for: [
            PointSummary(connectionID: "a", partnerName: "Anna", role: .goodboy, delta: 1),
            PointSummary(connectionID: "b", partnerName: nil, role: .goodboy, delta: -2),
        ])
        #expect(content?.title == nil)
        #expect(content?.body == "Anna: +1 goodboy point\nYour partner: \u{2212}2 goodboy points")
    }

    @Test func aScoreHasAMood() {
        #expect([-3, 0, 1, 4, 5, 14, 15].map(Mood.init(score:)) == [.naughty, .fresh, .good, .good, .great, .great, .best])
        #expect(Role.goodgirl.moodLine(.great) == "Purring loudly")
        #expect(Role.goodboy.moodLine(.naughty) == "In the doghouse")
    }

    @Test func nothingUnseenMeansNoText() {
        #expect(PushText.content(for: []) == nil)
    }

    @Test func unseenPointsAreSummedPerConnectionSinceTheAppWasOpen() {
        let opened = Date(timeIntervalSince1970: 1000)
        var state = StoreState()
        state.lastActiveAt = opened
        state.connections = [
            makeConnection(id: "conn-1", side: .owner, events: [
                PointEvent(id: "old", from: .participant, delta: 1, createdAt: opened.addingTimeInterval(-60)),
                PointEvent(id: "n1", from: .participant, delta: 1, createdAt: opened.addingTimeInterval(10)),
                PointEvent(id: "n2", from: .participant, delta: 1, createdAt: opened.addingTimeInterval(20)),
                PointEvent(id: "mine", from: .owner, delta: 1, createdAt: opened.addingTimeInterval(30)),
            ]),
            makeConnection(id: "conn-2", side: .participant, events: [
                PointEvent(id: "skewed", from: .owner, delta: -1, createdAt: opened.addingTimeInterval(-5)),
            ]),
        ]
        #expect(state.unseenSummaries().map(\.delta) == [2])
        #expect(state.unseenSummaries(alsoCounting: ["conn-2": ["skewed"]]).map(\.delta) == [2, -1])
        #expect(state.unseenSummaries(side: .participant, alsoCounting: ["conn-2": ["skewed"]]).map(\.connectionID) == ["conn-2"])
    }
}

@Suite struct LookTests {
    private let zoneID = CKRecordZone.ID(zoneName: "conn-1", ownerName: CKCurrentUserDefaultName)

    @Test func aStyleSurvivesTheRecordRoundTrip() {
        let style = ConnectionStyle(
            look: Look(palette: .matcha, pattern: .stars, typeface: .chalk, burst: .party),
            ownerMascot: "🦊",
            updatedAt: Date(timeIntervalSince1970: 1_000_000)
        )
        let record = CloudSchema.styleRecord(style, in: zoneID)
        #expect(record.recordType == "ConnectionStyle")
        #expect(record.recordID.recordName == "style")
        #expect(CloudSchema.style(from: record) == style)
    }

    @Test func unknownOptionsFallBackToTheDefault() throws {
        let json = #"{"look":{"palette":"glitterbomb","pattern":"stars"},"participantMascot":"🐸","updatedAt":"2026-10-20T10:00:00Z"}"#
        let style = try #require(ConnectionStyle.decode(payload: json))
        #expect(style.look.palette == .bubblegum)
        #expect(style.look.pattern == .stars)
        #expect(style.look.typeface == .rounded)
        #expect(style.participantMascot == "🐸")
    }

    @Test func mascotsComeFromTheStyleElseTheRole() {
        var connection = makeConnection(side: .participant)
        #expect(connection.myMascot == "🐶")
        #expect(connection.partnerMascot == "🐱")
        connection.style = ConnectionStyle(ownerMascot: "🦄", participantMascot: "🐻")
        #expect(connection.myMascot == "🐻")
        #expect(connection.partnerMascot == "🦄")
    }

    @Test func theNewerStyleFromTheInboxWins() {
        var state = StoreState()
        state.connections = [makeConnection()]
        state.connections[0].style = ConnectionStyle(look: Look(palette: .ocean), updatedAt: Date(timeIntervalSince1970: 10))
        var zone = ZoneInbox()
        zone.style = ConnectionStyle(look: Look(palette: .cocoa), updatedAt: Date(timeIntervalSince1970: 20))
        var inbox = Inbox()
        inbox.zones["conn-1"] = zone
        state.absorb(inbox)
        #expect(state.connections[0].look.palette == .cocoa)
    }

    @Test func onlyEmojiCountAsMascots() {
        #expect(Mascots.emoji(in: "🦊 fox") == "🦊")
        #expect(Mascots.emoji(in: "👩‍❤️‍👨") == "👩‍❤️‍👨")
        #expect(Mascots.emoji(in: "A") == nil)
        #expect(Mascots.emoji(in: "") == nil)
    }
}

@Suite struct PhotoTests {
    private func temporaryImages() -> PointImages {
        PointImages(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    /// A big, noisy PNG, like a photo straight from the library.
    private func bigPNG(width: Int = 4032, height: Int = 3024) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        for i in 0..<400 {
            context.setFillColor(CGColor(red: CGFloat(i % 7) / 7, green: CGFloat(i % 11) / 11, blue: CGFloat(i % 13) / 13, alpha: 1))
            context.fill(CGRect(x: (i * 97) % width, y: (i * 61) % height, width: 300, height: 200))
        }
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return output as Data
    }

    private func pixelSize(_ data: Data) -> (Int, Int) {
        let source = CGImageSourceCreateWithData(data as CFData, nil)!
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
        return (properties[kCGImagePropertyPixelWidth] as! Int, properties[kCGImagePropertyPixelHeight] as! Int)
    }

    @Test func photosAreScaledDownAndCompressed() throws {
        let original = bigPNG()
        let compressed = try #require(PointImages.compress(original))
        let (width, height) = pixelSize(compressed)
        #expect(width == 1440)
        #expect(height == 1080)
        #expect(compressed.count < original.count)
        #expect(compressed.count < 600_000)
    }

    @Test func savingMakesAThumbnailAndPruningKeepsWhatIsStillUsed() throws {
        let images = temporaryImages()
        let photo = try #require(PointImages.compress(bigPNG(width: 1200, height: 900)))
        try images.save(photo, for: "kept")
        try images.save(photo, for: "gone")
        #expect(images.exists("kept"))
        let thumbnail = try Data(contentsOf: images.thumbnailURL(for: "kept"))
        #expect(pixelSize(thumbnail).0 == PointImages.thumbnailPixelSize)

        images.prune(keeping: ["kept", "gone"], grace: 0)
        #expect(images.exists("gone"))
        images.prune(keeping: ["kept"], grace: 3600)
        #expect(images.exists("gone"), "a fresh file may belong to a point not merged yet")
        images.prune(keeping: ["kept"], grace: 0)
        #expect(!images.exists("gone"))
        #expect(!FileManager.default.fileExists(atPath: images.thumbnailURL(for: "gone").path))
        #expect(images.exists("kept"))
    }

    @Test func idsNeverLeaveTheFolder() {
        let images = temporaryImages()
        #expect(images.url(for: "../../evil").deletingLastPathComponent().path == images.directory.path)
    }

    @Test func aPhotoFlagArrivesWithTheRecord() {
        let zoneID = CKRecordZone.ID(zoneName: "conn-1", ownerName: CKCurrentUserDefaultName)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("p.jpg")
        let event = PointEvent(id: "e1", from: .owner, delta: 1, comment: "look", hasImage: true)
        let record = CloudSchema.pointRecord(event, in: zoneID, imageURL: file)
        #expect(CloudSchema.imageFile(of: record) == file)
        #expect(CloudSchema.event(from: record)?.hasImage == true)
        #expect(CloudSchema.event(from: CloudSchema.pointRecord(event, in: zoneID))?.hasImage == false)
    }

    @Test func aNoteChangeDoesNotUploadThePhotoAgain() {
        let zoneID = CKRecordZone.ID(zoneName: "conn-1", ownerName: CKCurrentUserDefaultName)
        let first = FileManager.default.temporaryDirectory.appendingPathComponent("first.jpg")
        let event = PointEvent(id: "e1", from: .owner, delta: 1, comment: "new", hasImage: true)
        let server = CloudSchema.pointRecord(event, in: zoneID, imageURL: first)
        let again = CloudSchema.pointRecord(event, in: zoneID, base: server, imageURL: FileManager.default.temporaryDirectory.appendingPathComponent("second.jpg"))
        #expect(CloudSchema.imageFile(of: again) == first)
    }

    @Test func theNotificationShowsTheNewestPhoto() {
        var state = StoreState()
        state.connections = [makeConnection(events: [
            PointEvent(id: "old", from: .participant, delta: 1, comment: "a", createdAt: Date(timeIntervalSince1970: 10), hasImage: true),
            PointEvent(id: "new", from: .participant, delta: 1, comment: "b", createdAt: Date(timeIntervalSince1970: 20), hasImage: true),
            PointEvent(id: "plain", from: .participant, delta: 1, comment: "c", createdAt: Date(timeIntervalSince1970: 30)),
        ])]
        #expect(state.unseenSummaries().first?.imageEventID == "new")
    }

    @Test func aPhotoLearnedLaterIsMerged() {
        var connection = makeConnection(events: [PointEvent(id: "e1", from: .participant, delta: 1, comment: "hi")])
        #expect(connection.insert(PointEvent(id: "e1", from: .participant, delta: 1, comment: "hi", hasImage: true)) == .edited)
        #expect(connection.events[0].hasImage)
    }
}
