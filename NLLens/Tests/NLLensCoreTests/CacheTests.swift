import XCTest
@testable import NLLensCore

final class CacheTests: XCTestCase {

    private var url: URL!

    override func setUp() {
        super.setUp()
        url = temporaryCacheURL()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
        super.tearDown()
    }

    func testStoreFlushAndReloadRoundTrip() async throws {
        let cache = TranslationCache(fileURL: url)
        try await cache.load()
        await cache.store(nl: "Instellingen", en: "Settings")
        await cache.store(nl: "Openen", en: "Open")
        _ = try await cache.flush()

        let reloaded = TranslationCache(fileURL: url)
        try await reloaded.load()

        let hit = await reloaded.lookup("Instellingen")
        XCTAssertEqual(hit?.en, "Settings")
        let count = await reloaded.count
        XCTAssertEqual(count, 2)
    }

    func testLookupIsCaseAndWhitespaceInsensitive() async throws {
        let cache = TranslationCache(fileURL: url)
        try await cache.load()
        await cache.store(nl: "Mijn Gegevens", en: "My details")

        let variants = ["mijn gegevens", "  Mijn   Gegevens  ", "MIJN GEGEVENS"]
        for variant in variants {
            let hit = await cache.lookup(variant)
            XCTAssertEqual(hit?.en, "My details", "failed for \(variant)")
        }
    }

    func testLaterEntryWins() async throws {
        let cache = TranslationCache(fileURL: url)
        try await cache.load()
        await cache.store(nl: "Afsluiten", en: "Close")
        _ = try await cache.flush()
        await cache.store(nl: "Afsluiten", en: "Exit")
        _ = try await cache.flush()

        let reloaded = TranslationCache(fileURL: url)
        try await reloaded.load()
        let hit = await reloaded.lookup("Afsluiten")
        XCTAssertEqual(hit?.en, "Exit")
    }

    func testPinnedCorrectionSurvivesLaterModelResult() async throws {
        let cache = TranslationCache(fileURL: url)
        try await cache.load()
        await cache.pin(nl: "Storting", en: "Deposit")
        _ = try await cache.flush()

        // A later model run disagrees; the hand correction must hold.
        await cache.store(nl: "Storting", en: "Dumping")
        _ = try await cache.flush()
        let live = await cache.lookup("Storting")
        XCTAssertEqual(live?.en, "Deposit")

        let reloaded = TranslationCache(fileURL: url)
        try await reloaded.load()
        let persisted = await reloaded.lookup("Storting")
        XCTAssertEqual(persisted?.en, "Deposit", "pin must survive reload too")
    }

    func testCorruptLineIsSkippedNotFatal() async throws {
        let cache = TranslationCache(fileURL: url)
        try await cache.load()
        await cache.store(nl: "Openen", en: "Open")
        _ = try await cache.flush()

        // Simulate a process killed mid-append.
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"k":"broken","nl":"x"#.utf8))
        try handle.close()

        let reloaded = TranslationCache(fileURL: url)
        try await reloaded.load()
        let hit = await reloaded.lookup("Openen")
        XCTAssertEqual(hit?.en, "Open", "good entries must survive a torn tail")
    }

    func testCompactionShrinksTheLog() async throws {
        let cache = TranslationCache(fileURL: url)
        try await cache.load()

        // Rewrite the same few keys many times to build up dead lines.
        for round in 0..<80 {
            await cache.store(nl: "Knop", en: "Button \(round)")
            await cache.store(nl: "Menu", en: "Menu \(round)")
            _ = try await cache.flush()
        }

        let lines = await cache.storedLineCount
        let entries = await cache.count
        XCTAssertEqual(entries, 2)
        XCTAssertLessThan(lines, 80, "log should have been compacted, got \(lines)")

        let reloaded = TranslationCache(fileURL: url)
        try await reloaded.load()
        let hit = await reloaded.lookup("Knop")
        XCTAssertEqual(hit?.en, "Button 79", "compaction must keep the newest value")
    }

    func testPartitionSplitsHitsFromMisses() async throws {
        let cache = TranslationCache(fileURL: url)
        try await cache.load()
        await cache.store(nl: "Openen", en: "Open")

        let blocks = [
            TextBlock(id: 0, text: "Openen", box: BoundingBox(x: 0, y: 0, width: 1, height: 1)),
            TextBlock(id: 1, text: "Annuleren", box: BoundingBox(x: 0, y: 0, width: 1, height: 1)),
        ]
        let result = await cache.partition(blocks: blocks)
        XCTAssertEqual(result.hits.count, 1)
        XCTAssertEqual(result.misses.map(\.text), ["Annuleren"])
    }
}

/// The app and its share-sheet extension are two processes with one cache
/// file. Each of these is one of them losing the other's work.
final class SharedFileTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testTheAppSeesWhatTheExtensionTranslated() async throws {
        let file = folder.appendingPathComponent("cache.jsonl")
        let app = TranslationCache(fileURL: file)
        let share = TranslationCache(fileURL: file)
        try await app.refresh()

        await share.store(nl: "Betalen", en: "Pay")
        try await share.flush()

        try await app.refresh()
        let found = await app.lookup("Betalen")
        XCTAssertEqual(found?.en, "Pay")
    }

    func testTidyingUpDoesNotEraseWhatTheOtherWrote() async throws {
        let file = folder.appendingPathComponent("cache.jsonl")
        let app = TranslationCache(fileURL: file)
        let share = TranslationCache(fileURL: file)
        // Enough superseded lines that the app's next save rewrites the file.
        for count in 0..<200 { await app.store(nl: "Teller", en: "Counter \(count)") }
        try await share.refresh()
        await share.store(nl: "Opzeggen", en: "Cancel")
        try await share.flush()

        try await app.flush()

        let fresh = TranslationCache(fileURL: file)
        try await fresh.refresh()
        let kept = await fresh.lookup("Opzeggen")
        let latest = await fresh.lookup("Teller")
        XCTAssertEqual(kept?.en, "Cancel")
        XCTAssertEqual(latest?.en, "Counter 199")
    }

    func testRefreshingKeepsWhatIsNotSavedYet() async throws {
        let file = folder.appendingPathComponent("cache.jsonl")
        let app = TranslationCache(fileURL: file)
        let share = TranslationCache(fileURL: file)
        await app.store(nl: "Huur", en: "Rent")
        await share.pin(nl: "Borg", en: "Deposit")
        try await share.flush()

        try await app.refresh()
        try await app.flush()

        try await share.refresh()
        let rent = await share.lookup("Huur")
        let deposit = await share.lookup("Borg")
        XCTAssertEqual(rent?.en, "Rent")
        XCTAssertEqual(deposit?.pinned, true)
    }

    func testFactsLearnedInTheExtensionSurviveTheApp() async throws {
        let file = folder.appendingPathComponent("memory.jsonl")
        let app = MemoryStore(fileURL: file)
        let share = MemoryStore(fileURL: file)
        try await app.record([MemoryFact(key: "housing", label: "Housing", value: "Rents")])
        try await share.record([MemoryFact(key: "energy-provider", label: "Provider", value: "Zon")])

        // Removing one rewrites the whole file.
        try await app.forget(key: "housing")

        let fresh = MemoryStore(fileURL: file)
        try await fresh.refresh()
        let left = await fresh.all.map(\.key)
        XCTAssertEqual(left, ["energy-provider"])
    }
}
