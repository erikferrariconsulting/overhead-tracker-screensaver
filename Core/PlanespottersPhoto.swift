import Foundation

public struct PlanespottersPhoto: Codable, Equatable, Sendable {
    public let imageURL: URL
    public let pageURL: URL
    public let photographer: String
    public var attribution: String { "© \(photographer) · Planespotters.net" }

    public static func decode(_ data: Data, aircraftType: String = "", isRotorcraft: Bool = false) throws -> PlanespottersPhoto? {
        struct Response: Decodable {
            struct Photo: Decodable {
                struct Thumbnail: Decodable { let src: URL }
                let thumbnail: Thumbnail
                let link: URL
                let photographer: String
            }
            let photos: [Photo]
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        for photo in response.photos {
            let credit = photo.photographer.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !credit.isEmpty,
                  photo.thumbnail.src.scheme == "https", ["t.plnspttrs.net", "cdn.planespotters.net"].contains(photo.thumbnail.src.host ?? ""),
                  photo.link.scheme == "https", photo.link.host == "www.planespotters.net",
                  photo.link.path.hasPrefix("/photo/") else { continue }
            guard matchesAircraftType(photo.link.path, aircraftType: aircraftType, isRotorcraft: isRotorcraft) else { continue }
            // Use only the API's standard thumbnail, never the original/full-size photo.
            return Self(imageURL: photo.thumbnail.src, pageURL: photo.link, photographer: credit)
        }
        return nil
    }

    /// Registrations can be reused. Require type evidence in provider metadata
    /// instead of accepting a registration match alone.
    public static func matchesAircraftType(_ metadata: String, aircraftType: String, isRotorcraft: Bool) -> Bool {
        let type = aircraftType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let aliases: [String: [String]] = [
            "A139": ["a139", "aw139", "agusta139", "agustawestland139", "leonardo139"],
            "A169": ["a169", "aw169"], "A189": ["a189", "aw189"],
            "A109": ["a109", "aw109"], "R44": ["r44", "robinson44"],
            "R22": ["r22", "robinson22"], "R66": ["r66", "robinson66"],
            "EC35": ["ec135", "h135"], "EC45": ["ec145", "h145"],
            "AS50": ["as350", "h125"], "B06": ["bell206", "b206"],
            "B407": ["bell407", "b407"], "B429": ["bell429", "b429"]
        ]
        if type.isEmpty, !isRotorcraft { return true }
        if !isRotorcraft, aliases[type] == nil {
            return matchesFixedWingType(metadata, aircraftType: type)
        }
        guard !type.isEmpty, type != "UNKNOWN" else { return false }
        let compact = metadata.lowercased().filter { $0.isLetter || $0.isNumber }
        return (aliases[type] ?? [type.lowercased()]).contains { compact.contains($0) }
    }

    private static func matchesFixedWingType(_ metadata: String, aircraftType: String) -> Bool {
        // Provider slugs use marketing names, not always ICAO designators.
        // Match families conservatively: customer suffixes such as 737-476 must work.
        let families: [String: [String]] = [
            "A220": ["A220", "BCS1", "BCS3"],
            "A318": ["A318"], "A319": ["A319", "A19N"],
            "A320": ["A320", "A20N"], "A321": ["A321", "A21N"],
            "A330": ["A332", "A333", "A338", "A339"],
            "A340": ["A342", "A343", "A345", "A346"], "A350": ["A359", "A35K"],
            "A380": ["A388"], "707": ["B703"], "717": ["B712"],
            "727": ["B721", "B722"],
            "737": ["B731", "B732", "B733", "B734", "B735", "B736", "B737", "B738", "B739", "B37M", "B38M", "B39M", "B3XM"],
            "747": ["B741", "B742", "B743", "B744", "B748", "B74S"],
            "757": ["B752", "B753"], "767": ["B762", "B763", "B764"],
            "777": ["B772", "B773", "B77L", "B77W", "B778", "B779"],
            "787": ["B788", "B789", "B78X"],
            "EMBRAER170": ["E170"], "EMBRAER175": ["E75L", "E75S"],
            "EMBRAER190": ["E190", "E290"], "EMBRAER195": ["E195", "E295"],
            "ATR42": ["AT43", "AT44", "AT45", "AT46"], "ATR72": ["AT72", "AT73", "AT75", "AT76"],
            "DASH8": ["DH8A", "DH8B", "DH8C", "DH8D"]
        ]
        let compact = metadata.uppercased().filter { $0.isLetter || $0.isNumber }
        let expected = families.first { $0.value.contains(aircraftType) }?.key
        let mentioned = Set(families.keys.filter { family in
            if family.first?.isNumber == true { return compact.contains("BOEING" + family) || compact.contains("B" + family) }
            return compact.contains(family)
        })
        // An explicit conflicting family is never an acceptable registration match.
        if !mentioned.isEmpty { return expected.map { mentioned == [$0] } ?? false }
        if let expected {
            return compact.contains(expected) // Supports abbreviated provider descriptions.
        }
        // Unknown models need positive type evidence, rather than an unchecked photo.
        guard !aircraftType.isEmpty, aircraftType != "UNKNOWN" else { return false }
        return compact.contains(aircraftType)
    }

    public static func lookupURLs(registration: String, hex: String?) -> [URL] {
        var paths: [String] = []
        let registration = registration.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if (3...12).contains(registration.count), registration != "UNKNOWN",
           registration.utf8.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) || $0 == 45 }),
           registration.utf8.contains(where: { $0 != 45 }) {
            paths.append("reg/\(registration)")
        }
        if let hex = hex?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           hex.count == 6, hex.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) {
            paths.append("hex/\(hex)")
        }
        return paths.compactMap { URL(string: "https://api.planespotters.net/pub/photos/\($0)") }
    }
}

public actor PlanespottersPhotoClient {
    public static let shared = PlanespottersPhotoClient()
    /// All artwork transfers bypass URLCache. Persistence belongs only to BoundedDiskCache.
    public static let artworkSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration)
    }()

    private let session: URLSession
    private var retryAt = Date.distantPast

    public init(session: URLSession? = nil) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.urlCache = nil
        self.session = session ?? URLSession(configuration: configuration)
    }

    public func photo(registration: String, hex: String?, aircraftType: String = "", isRotorcraft: Bool = false) async throws -> PlanespottersPhoto? {
        guard Date() >= retryAt else { throw FlightFeedError.coolingDown(until: retryAt) }
        for url in PlanespottersPhoto.lookupURLs(registration: registration, hex: hex) {
            try Task.checkCancellation()
            var request = URLRequest(url: url)
            request.setValue("AirAbove/1.0 (mailto:support@erikferrari.com)", forHTTPHeaderField: "User-Agent")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw FlightFeedError.invalidResponse }
            if response.statusCode == 404 { continue }
            guard response.statusCode == 200 else {
                let delay = AdsbLolClient.retryAfter(response, now: Date()) ?? 60
                retryAt = Date().addingTimeInterval(max(60, delay))
                throw FlightFeedError.httpStatus(response.statusCode, retryAfter: delay)
            }
            if let photo = try PlanespottersPhoto.decode(data, aircraftType: aircraftType, isRotorcraft: isRotorcraft) { return photo }
        }
        return nil
    }
}
