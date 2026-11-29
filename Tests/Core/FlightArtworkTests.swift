import XCTest
import CryptoKit
@testable import AirAboveScreensaverCore

final class FlightArtworkTests: XCTestCase {
    func testUnusableCurrentEnvelopeDoesNotDiscardFreshLegacyFallback() async throws {
        struct Legacy: Encodable { let expiresAt: Date; let data: Data }
        for legacyFirst in [true, false] {
            for corrupt in [true, false] {
                let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: root) }
                let directory = root.appendingPathComponent("photos")
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let key = "commons:fallback"
                let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
                let payload = Data("valid retained artwork".utf8)
                let legacy = try JSONEncoder().encode(Legacy(expiresAt: Date().addingTimeInterval(600), data: payload))
                var current = Data("AABVC001".utf8)
                var bits = Date().addingTimeInterval(-60).timeIntervalSince1970.bitPattern.bigEndian
                withUnsafeBytes(of: &bits) { current.append(contentsOf: $0) }
                current.append(Data("expired artwork".utf8))
                if corrupt { current = Data("broken header".utf8) }
                let files = [(directory.appendingPathComponent(hash + ".json"), legacy),
                             (directory.appendingPathComponent(hash + ".cache"), current)]
                for (url, bytes) in legacyFirst ? files : Array(files.reversed()) {
                    try bytes.write(to: url)
                }
                let cache = BoundedDiskCache(name: "photos", maximumBytes: payload.count + 16, root: root)
                let restored = await cache.load(key)
                XCTAssertEqual(restored, payload, "Legacy first: \(legacyFirst), corrupt: \(corrupt)")
                let usage = await cache.usageBytes()
                XCTAssertEqual(usage, payload.count + 16, "Count the migrated destination once")
            }
        }
    }

    func testFreshCurrentEnvelopeWinsOverLegacyFallback() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let key = "current-photo"
        let current = Data("current artwork".utf8)
        let first = BoundedDiskCache(name: "photos", maximumBytes: current.count + 16, root: root)
        await first.store(current, key: key, expiresAt: Date().addingTimeInterval(600))
        struct Legacy: Encodable { let expiresAt: Date; let data: Data }
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let legacyURL = root.appendingPathComponent("photos").appendingPathComponent(hash + ".json")
        try JSONEncoder().encode(Legacy(expiresAt: Date().addingTimeInterval(600),
            data: Data("old".utf8))).write(to: legacyURL)
        let reopened = BoundedDiskCache(name: "photos", maximumBytes: current.count + 16, root: root)
        let result = await reopened.load(key)
        XCTAssertEqual(result, current)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyURL.path))
        let usage = await reopened.usageBytes()
        XCTAssertEqual(usage, current.count + 16)
    }

    func testDiskCacheStoresRawBytesAndMigratesLegacyJSON() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("test")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let key = "legacy-photo"
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let payload = Data(repeating: 123, count: 10000)
        struct Legacy: Encodable { let expiresAt: Date; let data: Data }
        let old = directory.appendingPathComponent(hash).appendingPathExtension("json")
        try JSONEncoder().encode(Legacy(expiresAt: Date().addingTimeInterval(60), data: payload)).write(to: old)
        let cache = BoundedDiskCache(name: "test", maximumBytes: 100000, root: root)
        let migrated = await cache.load(key)
        XCTAssertEqual(migrated, payload)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        let bytes = await cache.usageBytes()
        XCTAssertEqual(bytes, payload.count + 16, "The cache envelope must not base64-encode the payload")
        struct Photo: Codable, Sendable, Equatable { let data: Data; let credit: String }
        let photo = Photo(data: payload, credit: "Photographer & licence")
        await cache.storeValue(photo, key: "typed", expiresAt: Date().addingTimeInterval(60))
        let restored = await cache.loadValue("typed", as: Photo.self)
        XCTAssertEqual(restored, photo)
        let total = await cache.usageBytes()
        XCTAssertLessThan(total, payload.count * 2 + 1000, "Typed photo metadata must use binary Data encoding")
    }

    func testHTMLMetadataExtractsTextWithoutRenderingMarkup() {
        XCTAssertEqual(HTMLPlainText.decode(" <a href='https://example.com'>Jane &amp; John</a> &#169; &#x1F681; "), "Jane & John © 🚁")
        XCTAssertEqual(HTMLPlainText.decode("&lt;literal&gt; &amp;quot;"), "<literal> &quot;")
        XCTAssertEqual(HTMLPlainText.decode("&#9999999999; &unknown;"), "&#9999999999; &unknown;")
    }

    func testExtremeWeatherNumbersDoNotTrapIntegerFormatting() throws {
        let data = Data("""
        [{"icaoId":"YSSY","obsTime":10000,"lat":0,"lon":0,
          "temp":1e300,"wspd":1e300,"wgst":1e300,"wdir":"90","visib":"Inf+"}]
        """.utf8)
        let report = try XCTUnwrap(AirportWeather.nearest(in: data, latitude: 0,
            longitude: 0, now: Date(timeIntervalSince1970: 11000)))
        XCTAssertEqual(report.temperature, "Temperature unavailable")
        XCTAssertEqual(report.wind, "Not reported")
        XCTAssertEqual(report.visibility, "Not reported")
    }

    func testWeatherValuesRejectNonFiniteNumbers() throws {
        for text in ["NaN", "Inf", "-Inf", "Infinity", "1e999"] {
            let data = try JSONEncoder().encode(text)
            let value = try JSONDecoder().decode(AirportWeather.WeatherValue.self, from: data)
            XCTAssertNil(value.number, "Invalid weather number: \(text)")
        }
        for number in [Double.nan, .infinity, -.infinity] {
            XCTAssertNil(AirportWeather.WeatherValue.number(number).number)
        }
        XCTAssertEqual(AirportWeather.WeatherValue.text("90").number, 90)
        XCTAssertEqual(AirportWeather.WeatherValue.number(270).number, 270)
    }

    func testAirportWeatherDecodesVariableWindsAndMetricVisibility() throws {
        let data = Data("""
        [{"icaoId":"YSSY","obsTime":10000,"lat":-33.946,"lon":151.173,
          "temp":25,"wdir":"VRB","wspd":10,"wgst":18,"visib":"6+","cover":"CLR",
          "rawOb":"METAR YSSY 9999 NCD"}]
        """.utf8)
        let report = try XCTUnwrap(AirportWeather.nearest(in: data, latitude: -33.9,
            longitude: 151.2, now: Date(timeIntervalSince1970: 11000)))
        XCTAssertEqual(report.temperature, "25°C")
        XCTAssertEqual(report.wind, "Variable 10 · gust 18 kt")
        XCTAssertEqual(report.visibility, "10+ km")
        XCTAssertEqual(report.conditions, "Clear skies")
        XCTAssertNil(try AirportWeather.nearest(in: data, latitude: 0, longitude: 0,
            now: Date(timeIntervalSince1970: 11000)))
        XCTAssertNil(try AirportWeather.nearest(in: data, latitude: -33.9, longitude: 151.2,
            now: Date(timeIntervalSince1970: 21000)))
    }

    func testAirportWeatherHandlesInvalidWindDirectionWithoutCrashing() throws {
        for direction in ["NaN", "Inf", "-Inf", "Infinity", "1e999", "unavailable"] {
            let data = Data("""
            [{"icaoId":"YSSY","obsTime":10000,"lat":0,"lon":0,
              "wdir":"\(direction)","wspd":10,"wgst":18,"visib":"\(direction)"}]
            """.utf8)
            let report = try XCTUnwrap(AirportWeather.nearest(in: data, latitude: 0,
                longitude: 0, now: Date(timeIntervalSince1970: 11000)))
            XCTAssertEqual(report.wind, "Direction unknown 10 · gust 18 kt", direction)
            XCTAssertEqual(report.visibility, "Not reported", direction)
        }
    }

    func testAirportWeatherSelectsNearestCurrentReportAndHandlesMissingFields() throws {
        let data = Data("""
        [{"icaoId":"FAR1","obsTime":10000,"lat":0,"lon":0.5,"wdir":90,"wspd":5,"visib":2},
         {"icaoId":"NEAR","obsTime":10000,"lat":0,"lon":0.1,"wdir":0,"wspd":0},
         {"icaoId":"FUTR","obsTime":12000,"lat":0,"lon":0}]
        """.utf8)
        let report = try XCTUnwrap(AirportWeather.nearest(in: data, latitude: 0, longitude: 0,
            now: Date(timeIntervalSince1970: 11000)))
        XCTAssertEqual(report.icaoId, "NEAR")
        XCTAssertEqual(report.wind, "Calm")
        XCTAssertEqual(report.visibility, "Not reported")
        XCTAssertEqual(report.temperature, "Temperature unavailable")
        let far = try XCTUnwrap(AirportWeather.nearest(in: data, latitude: 0, longitude: 0.5,
            now: Date(timeIntervalSince1970: 11000)))
        XCTAssertEqual(far.wind, "E 5 kt")
        XCTAssertEqual(far.visibility, "3.2 km")
    }

    func testReusedHelicopterRegistrationRejectsHistoricalAirlinerPhoto() throws {
        let json = """
        {"photos":[{"thumbnail":{"src":"https://t.plnspttrs.net/22118/242054_2e94d936db_t.jpg"},
        "link":"https://www.planespotters.net/photo/242054/vh-tjg-qantas-boeing-737-476",
        "photographer":"Mehdi Nazarinia"}]}
        """
        XCTAssertNil(try PlanespottersPhoto.decode(Data(json.utf8), aircraftType: "A139"))
        XCTAssertTrue(PlanespottersPhoto.matchesAircraftType("vh-tjg-agustawestland-aw139", aircraftType: "A139", isRotorcraft: true))
        XCTAssertFalse(PlanespottersPhoto.matchesAircraftType("vh-tjg-boeing-737", aircraftType: "A139", isRotorcraft: true))
        XCTAssertFalse(PlanespottersPhoto.matchesAircraftType("vh-tjg", aircraftType: "A139", isRotorcraft: true))
    }

    func testFixedWingPhotosRejectConflictingTypesAndAcceptProviderNames() {
        for (type, slug) in [("A320", "airbus-a320-232"), ("A21N", "airbus-a321-251nx"),
                             ("B734", "boeing-737-476"), ("B738", "boeing-737-838"),
                             ("B789", "boeing-787-9"), ("DH8D", "de-havilland-canada-dash-8-402")] {
            XCTAssertTrue(PlanespottersPhoto.matchesAircraftType(slug, aircraftType: type, isRotorcraft: false), type)
        }
        for (type, slug) in [("A320", "boeing-737-800"), ("B738", "airbus-a320-232"),
                             ("A320", "vh-abc"), ("C172", "boeing-737-800"), ("B789", "boeing-777-300")] {
            XCTAssertFalse(PlanespottersPhoto.matchesAircraftType(slug, aircraftType: type, isRotorcraft: false), type)
        }
    }

    func testArtworkTransfersCannotUseSecondaryHTTPCache() {
        let configuration = PlanespottersPhotoClient.artworkSession.configuration
        XCTAssertNil(configuration.urlCache)
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertEqual(configuration.requestCachePolicy, .reloadIgnoringLocalCacheData)
    }

    func testDiskCachePersistsAndClearRemovesEntries() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = BoundedDiskCache(name: "test", maximumBytes: 4096, root: root)
        let payload = Data("verified photo and credit".utf8)
        await first.store(payload, key: "photo", expiresAt: Date().addingTimeInterval(60))
        let reopened = BoundedDiskCache(name: "test", maximumBytes: 4096, root: root)
        let value = await reopened.load("photo")
        XCTAssertEqual(value, payload)
        await reopened.clear()
        let cleared = await reopened.load("photo")
        let bytes = await reopened.usageBytes()
        XCTAssertNil(cleared)
        XCTAssertEqual(bytes, 0)
    }

    func testDiskCacheExpiresAcrossRestartAndEnforcesByteBudget() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        let cache = BoundedDiskCache(name: "test", maximumBytes: 2000, root: root, now: { now })
        await cache.store(Data(repeating: 1, count: 1100), key: "one", expiresAt: now.addingTimeInterval(30))
        await cache.store(Data(repeating: 2, count: 1100), key: "two", expiresAt: now.addingTimeInterval(30))
        let bytes = await cache.usageBytes()
        XCTAssertLessThanOrEqual(bytes, 2000)
        let one = await cache.load("one")
        let two = await cache.load("two")
        XCTAssertEqual([one, two].compactMap { $0 }.count, 1)
        let later = BoundedDiskCache(name: "test", maximumBytes: 2000, root: root, now: { now.addingTimeInterval(31) })
        let expired = await later.load("two")
        let remaining = await later.usageBytes()
        XCTAssertNil(expired)
        XCTAssertEqual(remaining, 0)
    }

    func testArtworkCleanupPreservesUnrelatedFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = root.appendingPathComponent("flight-artwork-cache-v3")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        let unrelated = root.appendingPathComponent("airlines_cache_v1.json")
        try Data("keep".utf8).write(to: unrelated)
        let cache = BoundedDiskCache(name: "artwork-v4", maximumBytes: 2000, root: root)
        _ = await cache.usageBytes()
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    func testPhotoUsesStandardThumbnailAndPreservesCreditAndLink() throws {
        let json = """
        {"photos":[{"thumbnail":{"src":"https://t.plnspttrs.net/123/photo_t.jpg"},
        "thumbnail_large":{"src":"https://t.plnspttrs.net/123/photo_280.jpg"},
        "link":"https://www.planespotters.net/photo/123/vh-vyb","photographer":" Test Photographer "}]}
        """
        let photo = try XCTUnwrap(PlanespottersPhoto.decode(Data(json.utf8)))
        XCTAssertTrue(photo.imageURL.path.hasSuffix("photo_t.jpg"))
        XCTAssertEqual(photo.attribution, "© Test Photographer · Planespotters.net")
        XCTAssertEqual(photo.pageURL.absoluteString, "https://www.planespotters.net/photo/123/vh-vyb")
    }

    func testCurrentPlanespottersCDNIsAcceptedWithoutRewritingURLs() throws {
        let source = "https://cdn.planespotters.net/123/photo_t.jpg?original=1"
        let json = """
        {"photos":[{"thumbnail":{"src":"\(source)"},
        "link":"https://www.planespotters.net/photo/123/vh-abc-boeing-737-800","photographer":"Test"}]}
        """
        let photo = try XCTUnwrap(PlanespottersPhoto.decode(Data(json.utf8), aircraftType: "B738"))
        XCTAssertEqual(photo.imageURL.absoluteString, source)
    }

    func testEmptyPhotosAndInvalidCreditsAreNotDisplayed() throws {
        XCTAssertNil(try PlanespottersPhoto.decode(Data("{\"photos\":[]}".utf8)))
        for (host, credit) in [("t.plnspttrs.net", " "), ("untrusted.example", "Name")] {
            let json = """
            {"photos":[{"thumbnail":{"src":"https://\(host)/photo.jpg"},
            "link":"https://www.planespotters.net/photo/123","photographer":"\(credit)"}]}
            """
            XCTAssertNil(try PlanespottersPhoto.decode(Data(json.utf8)))
        }
        XCTAssertThrowsError(try PlanespottersPhoto.decode(Data("{\"error\":\"unavailable\"}".utf8)))
    }

    func testLookupPrefersExactRegistrationThenHexAndRejectsUnknownIdentifiers() {
        let urls = PlanespottersPhoto.lookupURLs(registration: " vh-vyb ", hex: "7C6C3A")
        XCTAssertEqual(urls.map(\.absoluteString), [
            "https://api.planespotters.net/pub/photos/reg/VH-VYB",
            "https://api.planespotters.net/pub/photos/hex/7c6c3a"
        ])
        for registration in ["Unknown", "---", "", "../../private"] {
            XCTAssertTrue(PlanespottersPhoto.lookupURLs(registration: registration, hex: "~abc12").isEmpty)
        }
    }

    func testLaptopCardOccupiesAboutHalfTheWindow() {
        let layout = FlightCardLayout(windowWidth: 1092, windowHeight: 903)
        XCTAssertEqual(layout.width, 560)
        XCTAssertEqual(layout.titleSize, 34)
        XCTAssertTrue(layout.compact)
        XCTAssertLessThan(layout.width, 1092 * 0.55)
    }

    func testTinyScreensaverPreviewScalesCardAndConnectorTogether() {
        let layout = FlightCardLayout(windowWidth: 240, windowHeight: 180)
        XCTAssertLessThan(layout.scale, 1)
        XCTAssertLessThanOrEqual((layout.width + 2 * layout.margin) * layout.scale, 240)
        XCTAssertEqual(layout.anchorX(alignedRight: false, windowWidth: 240),
                       layout.scale * (layout.margin + layout.width / 2))
    }

    func testSmallAndLargeLayoutsStayWithinWindowAndShareConnectorGeometry() {
        for (width, height) in [(720.0, 560.0), (1092, 903), (1600, 900), (2560, 1440)] {
            let layout = FlightCardLayout(windowWidth: width, windowHeight: height)
            XCTAssertLessThanOrEqual(layout.width + 2 * layout.margin, width)
            XCTAssertEqual(layout.anchorX(alignedRight: false, windowWidth: width), layout.margin + layout.width / 2)
            XCTAssertEqual(layout.anchorX(alignedRight: true, windowWidth: width), width - layout.margin - layout.width / 2)
        }
        XCTAssertEqual(FlightCardLayout(windowWidth: 2560, windowHeight: 1440).width, 760)
        XCTAssertTrue(FlightCardLayout(windowWidth: 1600, windowHeight: 600).compact)
    }
}
