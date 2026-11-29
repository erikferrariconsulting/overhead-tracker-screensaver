import AppKit
import SwiftUI
import MapKit
import Combine
import AirAboveScreensaverCore
import CoreImage.CIFilterBuiltins
import ImageIO

@MainActor
struct FlightArtworkTileView: View {
    let flight: Flight
    let accentColor: Color
    let width: Double
    @State private var artwork: CachedArtwork?
    @State private var sourceQRCode: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.black.opacity(0.35))
                if let image = artwork?.image {
                    if let pageURL = artwork?.pageURL {
                        Link(destination: pageURL) {
                            Image(nsImage: image).resizable().scaledToFit()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Open original photo of aircraft \(flight.registration)")
                    } else {
                        Image(nsImage: image).resizable().scaledToFit()
                            .accessibilityLabel("Aircraft \(flight.registration)")
                    }
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "airplane")
                            .font(.system(size: 28))
                        Text("No matching photo")
                            .font(.caption)
                    }
                    .foregroundStyle(.white.opacity(0.55))
                }
            }
            .frame(width: width, height: width * 2 / 3)
            .clipShape(.rect(cornerRadius: 14))
            if let credit = artwork?.attribution {
                if let pageURL = artwork?.pageURL {
                    Link(credit, destination: pageURL)
                        .help("View the original photo and photographer credit")
                } else {
                    Text(credit)
                }
            }
            if let sourceQRCode {
                HStack(spacing: 8) {
                    Image(nsImage: sourceQRCode).interpolation(.none)
                        .resizable().scaledToFit().frame(width: 96, height: 96)
                        .padding(8).background(.white)
                    Text("Scan to view\noriginal photo").font(.caption)
                }
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.white.opacity(0.85))
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: width, alignment: .leading)
        .task(id: artworkKey) {
            artwork = FlightArtworkFetcher.cachedPhoto(for: flight)
            sourceQRCode = nil
            let loaded = await FlightArtworkFetcher.loadAircraftPhoto(flight: flight)
            guard !Task.isCancelled else { return }
            if Bundle.main.bundleIdentifier != "com.erikferrari.airabove.app",
               let url = loaded?.pageURL, url.host == "www.planespotters.net" {
                // The real screensaver exits on interaction, so provide a visible link alternative.
                guard let code = Self.qrCode(for: url) else { artwork = nil; return }
                sourceQRCode = code
            }
            artwork = loaded
        }
        .onDisappear {
            artwork = nil
            sourceQRCode = nil
        }
    }

    private static func qrCode(for url: URL) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    private var artworkKey: String {
        [flight.id, flight.hex ?? "", flight.registration, flight.aircraftType].joined(separator: "|")
    }
}

@MainActor
final class FlightImageCache {
    static let shared = FlightImageCache()
    private final class Box: NSObject {
        let value: CachedArtwork
        init(_ value: CachedArtwork) { self.value = value }
    }
    private let artworks = NSCache<NSString, Box>()
    private var generation = 0
    private let disk: BoundedDiskCache
    init(disk: BoundedDiskCache = .artwork) {
        self.disk = disk
        artworks.countLimit = 256
        artworks.totalCostLimit = 64_000_000
        Task { _ = await disk.usageBytes() }
    }

    func image(for key: String) -> NSImage? { artwork(for: key)?.image }
    func artwork(for key: String) -> CachedArtwork? {
        guard let value = artworks.object(forKey: key as NSString)?.value else { return nil }
        guard value.expiresAt > Date() else {
            artworks.removeObject(forKey: key as NSString)
            return nil
        }
        return value
    }
    private func remember(_ value: CachedArtwork, key: String) {
        let pixels = value.image?.representations.map { max(0, $0.pixelsWide) * max(0, $0.pixelsHigh) * 4 }.max() ?? 0
        artworks.setObject(Box(value), forKey: key as NSString, cost: pixels + (value.imageData?.count ?? 0))
    }
    func load(_ key: String) async -> CachedArtwork? {
        if let value = artwork(for: key) { return value }
        guard key.hasPrefix("commons:") else { return nil }
        let epoch = generation
        guard let record = await disk.loadValue(key, as: ArtworkMetadata.self), !Task.isCancelled,
              epoch == generation,
              record.expiresAt > Date() else { return nil }
        let bytes = record.imageData
        let image = if let bytes { await ArtworkImageDecoder.image(from: bytes) } else { nil as NSImage? }
        guard record.notFound == true || image != nil, !Task.isCancelled, epoch == generation else { return nil }
        let value = CachedArtwork(image: image, attribution: record.attribution, notFound: record.notFound ?? false,
                                  pageURL: record.pageURL, expiresAt: record.expiresAt, imageData: bytes)
        remember(value, key: key)
        return value
    }
    func store(_ value: CachedArtwork, for key: String) async {
        guard !Task.isCancelled else { return }
        // Planespotters binaries belong only to the view currently displaying them.
        guard value.image == nil || !key.hasPrefix("planespotters:") else { return }
        remember(value, key: key)
        // Store original downloaded bytes, avoiding PNG encoding on the UI thread.
        guard key.hasPrefix("commons:"), value.imageData != nil || value.notFound else { return }
        let record = ArtworkMetadata(attribution: value.attribution, notFound: value.notFound,
                                     pageURL: value.pageURL, expiresAt: value.expiresAt, imageData: value.imageData)
        await disk.storeValue(record, key: key, expiresAt: value.expiresAt)
    }
    func store(_ image: NSImage, attribution: String? = nil, for key: String) {
        // Bundled logos never need a second copy on disk.
        remember(CachedArtwork(image: image, attribution: attribution, notFound: false,
                               expiresAt: .distantFuture), key: key)
    }
    func clear() async {
        generation += 1
        artworks.removeAllObjects()
        await disk.clear()
    }
}

@MainActor
enum ArtworkCacheControls {
    static func clear() async { await FlightArtworkFetcher.clearCache() }
}

@MainActor
enum FlightArtworkFetcher {
    static func loadAirlineLogo(prefix: String) async -> NSImage? {
        let code = prefix.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.count >= 2 else { return nil }

        // Prefer vetted vector assets bundled into each host target. Resolving
        // this class's bundle also works inside the system screensaver host.
        let assetBundle = Bundle(for: AirportDatabase.self)
        if let image = assetBundle.image(forResource: NSImage.Name("Airline" + code)) {
            return image
        }

        // Keep the broader local collection for airlines not curated yet.
        if let bundle = findSPMBundle(named: "AirlineLogos"),
           let logoURL = bundle.url(forResource: code, withExtension: "png", subdirectory: "logos"),
           let image = NSImage(contentsOf: logoURL) {
            return image
        }

        return nil
    }

    private struct PendingArtwork {
        let id: UUID
        let task: Task<CachedArtwork?, Never>
        var consumers: Set<UUID>
    }
    static func clearCache() async {
        let tasks = pending.values.map(\.task)
        for task in tasks { task.cancel() }
        pending.removeAll()
        retryAt.removeAll()
        // Drain cancelled writers before clearing the disk cache.
        for task in tasks { _ = await task.value }
        await FlightImageCache.shared.clear()
        // Remove HTTP responses persisted by releases that used URLSession.shared.
        URLCache.shared.removeAllCachedResponses()
    }

    private static var pending: [String: PendingArtwork] = [:]
    private static var retryAt: [String: Date] = [:]

    private static func planespottersKey(for flight: Flight) -> String {
        "planespotters:v4:" + flight.aircraftType + ":" + String(flight.isHelicopter) + ":" + PlanespottersPhoto.lookupURLs(registration: flight.registration, hex: flight.hex)
            .map(\.absoluteString).joined(separator: "|")
    }

    static func cachedPhoto(for flight: Flight) -> CachedArtwork? {
        let keys = [planespottersKey(for: flight)] + photoSearchCandidates(for: flight).map(\.cacheKey)
        return keys.compactMap { FlightImageCache.shared.artwork(for: $0) }.first { !$0.notFound }
    }

    static func loadAircraftPhoto(flight: Flight) async -> CachedArtwork? {
        let key = planespottersKey(for: flight)
        retryAt = retryAt.filter { $0.value > Date() }
        if retryAt[key] != nil { return cachedPhoto(for: flight) }
        let consumer = UUID()
        let request: PendingArtwork
        if let existing = pending[key] {
            request = existing
        } else {
            guard pending.count < 4, !Task.isCancelled else { return cachedPhoto(for: flight) }
            request = PendingArtwork(id: UUID(), task: Task { await fetchAircraftPhoto(flight: flight) }, consumers: [])
            pending[key] = request
        }
        pending[key]?.consumers.insert(consumer)
        let result = await withTaskCancellationHandler {
            await request.task.value
        } onCancel: {
            Task { @MainActor in release(key: key, id: request.id, consumer: consumer) }
        }
        release(key: key, id: request.id, consumer: consumer)
        if !Task.isCancelled, result == nil { retryAt[key] = Date().addingTimeInterval(60) }
        return result
    }

    private static func release(key: String, id: UUID, consumer: UUID) {
        guard pending[key]?.id == id else { return }
        pending[key]?.consumers.remove(consumer)
        if pending[key]?.consumers.isEmpty == true { pending.removeValue(forKey: key)?.task.cancel() }
    }

    private static func fetchAircraftPhoto(flight: Flight) async -> CachedArtwork? {
        let key = planespottersKey(for: flight)
        if let cached = FlightImageCache.shared.artwork(for: key) {
            if !cached.notFound { return cached }
        } else {
            do {
                if let photo = try await PlanespottersPhotoClient.shared.photo(registration: flight.registration, hex: flight.hex, aircraftType: flight.aircraftType, isRotorcraft: flight.isHelicopter) {
                    var request = URLRequest(url: photo.imageURL, timeoutInterval: 12)
                    request.setValue("AirAbove/1.0 (mailto:support@erikferrari.com)", forHTTPHeaderField: "User-Agent")
                    let (data, response) = try await PlanespottersPhotoClient.artworkSession.data(for: request)
                    if (response as? HTTPURLResponse)?.statusCode == 200, data.count < 2_000_000,
                       let image = await ArtworkImageDecoder.image(from: data) {
                        let artwork = CachedArtwork(image: image, attribution: photo.attribution,
                            notFound: false, pageURL: photo.pageURL)
                        return artwork // Released by the tile when its display ends.
                    }
                } else {
                    await FlightImageCache.shared.store(CachedArtwork(image: nil, attribution: nil, notFound: true,
                        expiresAt: Date().addingTimeInterval(15 * 60)), for: key)
                }
            } catch {
                if Task.isCancelled { return nil }
                // A temporary failure is not a permanent photo miss. Try Commons.
            }
        }
        for candidate in photoSearchCandidates(for: flight) {
            guard !Task.isCancelled else { return nil }
            if let cached = await FlightImageCache.shared.load(candidate.cacheKey) {
                if !cached.notFound { return cached }
                continue
            }
            if let fetched = await fetchCommonsPhoto(searchTerm: candidate.searchTerm, validateFor: flight) {
                await FlightImageCache.shared.store(fetched, for: candidate.cacheKey)
                if !fetched.notFound { return fetched }
            }
        }
        return nil
    }

    static func photoSearchCandidates(for flight: Flight) -> [PhotoSearchCandidate] {
        // Type-only fallbacks can show a different airline, as in the old Qantas card.
        // Search only for this aircraft and validate identifiers in the image metadata.
        var candidates: [PhotoSearchCandidate] = []
        for url in PlanespottersPhoto.lookupURLs(registration: flight.registration, hex: flight.hex) {
            let identifier = url.lastPathComponent
            let kind = url.deletingLastPathComponent().lastPathComponent
            candidates.append(PhotoSearchCandidate(cacheKey: "commons:v5:\(flight.aircraftType):\(flight.isHelicopter):\(kind):\(identifier)",
                searchTerm: "\"\(identifier)\""))
        }
        return candidates
    }

    nonisolated private static func fetchCommonsPhoto(searchTerm: String, validateFor flight: Flight? = nil) async -> CachedArtwork? {
        guard let url = commonsSearchURL(for: searchTerm) else { return nil }

        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("AirAboveScreensaver/1.0 (mailto:support@erikferrari.com)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await PlanespottersPhotoClient.artworkSession.data(for: request)
            if let httpResponse = response as? HTTPURLResponse, !(200...299).contains(httpResponse.statusCode) {
                return nil
            }

            guard data.count <= 2_000_000 else { return nil }
            let decoded = try JSONDecoder().decode(WikimediaCommonsSearchResponse.self, from: data)
            guard let page = decoded.bestPage,
                  let imageInfo = page.imageinfo?.first,
                  let photoURL = imageInfo.bestImageURL else {
                return .missing
            }

            if let flight = flight {
                guard isValidPhoto(imageInfo, for: flight) else {
                    return .missing
                }
            }

            guard let attribution = imageInfo.bestAttribution,
                  let pageURL = imageInfo.descriptionurl,
                  pageURL.scheme == "https", pageURL.host == "commons.wikimedia.org" else { return .missing }

            var photoRequest = URLRequest(url: photoURL, timeoutInterval: 12)
            photoRequest.setValue("AirAboveScreensaver/1.0 (mailto:support@erikferrari.com)", forHTTPHeaderField: "User-Agent")

            let (photoData, photoResponse) = try await PlanespottersPhotoClient.artworkSession.data(for: photoRequest)
            if let httpPhotoResponse = photoResponse as? HTTPURLResponse, !(200...299).contains(httpPhotoResponse.statusCode) {
                return nil
            }

            guard photoData.count <= 5_000_000, let image = await ArtworkImageDecoder.image(from: photoData) else { return nil }
            return CachedArtwork(image: image, attribution: attribution, notFound: false, pageURL: pageURL, imageData: photoData)
        } catch {
            return nil
        }
    }

    nonisolated private static func isValidPhoto(_ imageInfo: WikimediaCommonsImageInfo, for flight: Flight) -> Bool {
        var metadataText = ""
        if let title = imageInfo.extmetadata?["ObjectName"]?.plainTextValue {
            metadataText += " " + title
        }
        if let desc = imageInfo.extmetadata?["ImageDescription"]?.plainTextValue {
            metadataText += " " + desc
        }
        if let cats = imageInfo.extmetadata?["Categories"]?.plainTextValue {
            metadataText += " " + cats
        }
        metadataText = metadataText.lowercased()
        let identifiers = PlanespottersPhoto.lookupURLs(registration: flight.registration, hex: flight.hex)
            .map { $0.lastPathComponent.lowercased() }
        guard identifiers.contains(where: { metadataText.contains($0) }) else { return false }
        guard PlanespottersPhoto.matchesAircraftType(metadataText, aircraftType: flight.aircraftType,
                                                   isRotorcraft: flight.isHelicopter) else { return false }
        guard let family = aircraftFamilyLabel(for: flight.aircraftType) else { return true }

        let type = flight.aircraftType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let familyLower = family.lowercased()

        var manufacturers: [String] = []
        if type.hasPrefix("a3") || type.hasPrefix("a2") {
            manufacturers.append("airbus")
        } else if type.hasPrefix("b7") || type.hasPrefix("b3") {
            manufacturers.append("boeing")
        } else if type.hasPrefix("e1") || type.hasPrefix("e7") || type.hasPrefix("e9") || type.hasPrefix("e2") {
            manufacturers.append("embraer")
        } else if type.hasPrefix("crj") {
            manufacturers.append("bombardier")
            manufacturers.append("crj")
        } else if type.hasPrefix("dh") {
            manufacturers.append("de havilland")
            manufacturers.append("dash")
        } else if type.hasPrefix("at") {
            manufacturers.append("atr")
        }

        for m in ["airbus", "boeing", "corporation", "embraer", "bombardier", "de havilland", "atr"] {
            if familyLower.contains(m) {
                manufacturers.append(m)
            }
        }

        if !manufacturers.isEmpty {
            let hasManufacturer = manufacturers.contains { manufacturer in
                metadataText.contains(manufacturer)
            }
            if !hasManufacturer {
                return false
            }
        }

        var typeKeywords: [String] = [type]
        let words = familyLower.split(separator: " ").map { String($0) }
        for word in words {
            if word.hasPrefix("a3") || word.hasPrefix("a2") || word.hasPrefix("b7") || word.contains("737") || word.contains("747") || word.contains("777") || word.contains("787") || word.hasPrefix("e-") || word.hasPrefix("e1") || word.contains("crj") || word.contains("dash") || word.contains("atr") {
                typeKeywords.append(word)
            }
        }

        let hasTypeKeyword = typeKeywords.contains { kw in
            metadataText.contains(kw)
        }

        return hasTypeKeyword
    }
}

struct CachedArtwork: Sendable {
    let image: NSImage?
    let attribution: String?
    let notFound: Bool
    var pageURL: URL? = nil
    var expiresAt: Date = Date().addingTimeInterval(60 * 60)
    var imageData: Data? = nil
    static var missing: CachedArtwork {
        CachedArtwork(image: nil, attribution: nil, notFound: true, expiresAt: Date().addingTimeInterval(15 * 60))
    }

}

private struct ArtworkMetadata: Codable, Sendable {
    let attribution: String?
    let notFound: Bool?
    let pageURL: URL?
    let expiresAt: Date
    let imageData: Data?
}

struct PhotoSearchCandidate {
    let cacheKey: String
    let searchTerm: String
}

private struct WikimediaCommonsSearchResponse: Decodable {
    let query: WikimediaCommonsQuery?

    var bestPage: WikimediaCommonsPage? {
        guard let query else { return nil }
        if let pageids = query.pageids {
            for pageid in pageids {
                if let page = query.pages[pageid] {
                    return page
                }
            }
        }
        return query.pages.values.first
    }
}

private struct WikimediaCommonsQuery: Decodable {
    let pageids: [String]?
    let pages: [String: WikimediaCommonsPage]
}

private struct WikimediaCommonsPage: Decodable {
    let pageid: Int?
    let title: String?
    let imageinfo: [WikimediaCommonsImageInfo]?
}

private struct WikimediaCommonsImageInfo: Decodable {
    let thumburl: URL?
    let url: URL?
    let descriptionurl: URL?
    let extmetadata: [String: WikimediaCommonsMetadata]?

    var bestImageURL: URL? {
        thumburl ?? url
    }

    var bestAttribution: String? {
        let artist = extmetadata?["Artist"]?.plainTextValue
        let license = extmetadata?["LicenseShortName"]?.plainTextValue ?? extmetadata?["UsageTerms"]?.plainTextValue
        // Only accept metadata with a recognised reusable licence. Missing author
        // information is acceptable only for public-domain/CC0 works.
        guard let license, !license.isEmpty else { return nil }
        let normalized = license.lowercased()
        let isPublicDomain = ["public domain", "cc0"].contains(normalized)
        let supported = ["cc by 2.0", "cc by 2.5", "cc by 3.0", "cc by 4.0",
                         "cc by-sa 2.0", "cc by-sa 2.5", "cc by-sa 3.0", "cc by-sa 4.0"]
        guard isPublicDomain || supported.contains(normalized) else { return nil }
        guard isPublicDomain || artist?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { return nil }
        let title = extmetadata?["ObjectName"]?.plainTextValue
        var parts: [String] = []

        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            parts.append(title)
        }
        if let artist = artist?.trimmingCharacters(in: .whitespacesAndNewlines), !artist.isEmpty {
            parts.append("by \(artist)")
        }
        if !license.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(license)
        }
        parts.append("Wikimedia Commons")

        return parts.joined(separator: " • ")
    }
}

private struct WikimediaCommonsMetadata: Decodable {
    let value: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            value = nil
            return
        }

        if let stringValue = try? container.decode(String.self) {
            value = stringValue
            return
        }

        if let doubleValue = try? container.decode(Double.self) {
            value = String(doubleValue)
            return
        }

        if let intValue = try? container.decode(Int.self) {
            value = String(intValue)
            return
        }

        if let boolValue = try? container.decode(Bool.self) {
            value = String(boolValue)
            return
        }

        value = nil
    }

    var plainTextValue: String? {
        guard let value else { return nil }
        return value.htmlToPlainText()
    }
}

private extension String {
    func htmlToPlainText() -> String { HTMLPlainText.decode(self) }
}

private extension WikimediaCommonsSearchResponse {
    static func searchURL(for term: String) -> URL? {
        var components = URLComponents(string: "https://commons.wikimedia.org/w/api.php")
        components?.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "generator", value: "search"),
            URLQueryItem(name: "gsrsearch", value: term),
            URLQueryItem(name: "gsrnamespace", value: "6"),
            URLQueryItem(name: "gsrlimit", value: "10"),
            URLQueryItem(name: "prop", value: "imageinfo"),
            URLQueryItem(name: "iiprop", value: "url|extmetadata"),
            URLQueryItem(name: "iiurlwidth", value: "480")
        ]
        return components?.url
    }
}

private extension FlightArtworkFetcher {
    nonisolated static func commonsSearchURL(for term: String) -> URL? {
        WikimediaCommonsSearchResponse.searchURL(for: term)
    }
}


private enum ArtworkImageDecoder {
    /// A nonisolated async operation performs eager ImageIO decoding away from UI work.
    static func image(from data: Data) async -> NSImage? {
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 4096, height <= 4096,
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: width, height: height))
    }
}
