import Foundation
import CryptoKit

/// File operations and serialization stay on this actor, never the UI actor.
/// Each entry is one atomic file, keeping payload, expiry and attribution together.
public actor BoundedDiskCache {
    public static let artwork = BoundedDiskCache(name: "artwork-v4", maximumBytes: 100_000_000)
    public static let routes = BoundedDiskCache(name: "routes-v1", maximumBytes: 2_000_000)
    private struct LegacyEntry: Codable { let expiresAt: Date; let data: Data }
    private let directory: URL
    private let maximumBytes: Int
    private let now: @Sendable () -> Date
    private var prepared = false
    public private(set) var hits = 0
    public private(set) var misses = 0

    public init(name: String, maximumBytes: Int, root: URL? = nil,
                now: @escaping @Sendable () -> Date = { Date() }) {
        let base = root ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.airabove.screensaver")
        directory = base.appendingPathComponent(name, isDirectory: true)
        self.maximumBytes = maximumBytes
        self.now = now
    }

    private static let magic = Data("AABVC001".utf8)
    private static let headerSize = 16

    private func file(_ key: String, extension suffix: String = "cache") -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(hash).appendingPathExtension(suffix)
    }

    private func prepare() {
        guard !prepared else { return }
        prepared = true
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Only retire known obsolete artwork directories; leave other caches alone.
        if directory.lastPathComponent == "artwork-v4" {
            for version in ["v1", "v2", "v3"] {
                try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()
                    .appendingPathComponent("flight-artwork-cache-" + version))
            }
        }
        prune()
    }

    private static func expiry(in header: Data) -> Date? {
        guard header.count >= headerSize, header.prefix(8) == magic else { return nil }
        let bits = header.dropFirst(8).prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        let seconds = Double(bitPattern: bits)
        return seconds.isFinite ? Date(timeIntervalSince1970: seconds) : nil
    }

    private static func expiry(at url: URL) -> Date? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: headerSize) else { return nil }
        return expiry(in: header)
    }

    public func load(_ key: String) -> Data? {
        prepare()
        let url = file(key)
        if let data = try? Data(contentsOf: url), let expiry = Self.expiry(in: data), expiry > now() {
            hits += 1
            try? FileManager.default.setAttributes([.modificationDate: now()], ofItemAtPath: url.path)
            return Data(data.dropFirst(Self.headerSize))
        }
        try? FileManager.default.removeItem(at: url)
        // Migrate old JSON envelopes once, preserving their original expiry.
        let legacyURL = file(key, extension: "json")
        if let data = try? Data(contentsOf: legacyURL),
           let legacy = try? JSONDecoder().decode(LegacyEntry.self, from: data), legacy.expiresAt > now() {
            store(legacy.data, key: key, expiresAt: legacy.expiresAt)
            try? FileManager.default.removeItem(at: legacyURL)
            hits += 1
            return legacy.data
        }
        misses += 1
        try? FileManager.default.removeItem(at: legacyURL)
        return nil
    }

    public func store(_ data: Data, key: String, expiresAt: Date) {
        prepare()
        guard expiresAt > now(), expiresAt.timeIntervalSince1970.isFinite,
              data.count + Self.headerSize <= maximumBytes else { return }
        let encoded = Self.envelope(data, expiresAt: expiresAt)
        try? encoded.write(to: file(key), options: .atomic)
        prune()
    }

    private static func envelope(_ data: Data, expiresAt: Date) -> Data {
        var encoded = magic
        var bits = expiresAt.timeIntervalSince1970.bitPattern.bigEndian
        withUnsafeBytes(of: &bits) { encoded.append(contentsOf: $0) }
        encoded.append(data)
        return encoded
    }

    public func loadValue<T: Decodable & Sendable>(_ key: String, as type: T.Type) -> T? {
        guard let data = load(key) else { return nil }
        return (try? PropertyListDecoder().decode(type, from: data)) ?? (try? JSONDecoder().decode(type, from: data))
    }

    public func storeValue<T: Encodable & Sendable>(_ value: T, key: String, expiresAt: Date) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(value) else { return }
        store(data, key: key, expiresAt: expiresAt)
    }

    public func clear() {
        prepare()
        for url in files() { try? FileManager.default.removeItem(at: url) }
    }

    public func usageBytes() -> Int {
        prepare()
        prune()
        return files().reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private func files() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
    }

    private func prune() {
        var retained: [URL: (size: Int, modified: Date)] = [:]
        for candidate in files() {
            var url = candidate
            let expiry: Date?
            if url.pathExtension == "cache" {
                expiry = Self.expiry(at: url)
            } else if let data = try? Data(contentsOf: url),
                      let entry = try? JSONDecoder().decode(LegacyEntry.self, from: data) {
                expiry = entry.expiresAt
                if entry.expiresAt > now(), entry.data.count + Self.headerSize <= maximumBytes {
                    let migrated = url.deletingPathExtension().appendingPathExtension("cache")
                    if let currentExpiry = Self.expiry(at: migrated), currentExpiry > now() {
                        try? FileManager.default.removeItem(at: url)
                        continue
                    }
                    let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                    do {
                        try Self.envelope(entry.data, expiresAt: entry.expiresAt).write(to: migrated, options: .atomic)
                        if let modified { try? FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: migrated.path) }
                    } catch { continue }
                    try? FileManager.default.removeItem(at: url)
                    url = migrated
                }
            } else { expiry = nil }
            guard let expiry, expiry > now(),
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            // Migration can visit the same destination again later in this scan.
            retained[url] = (values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
        var total = retained.values.reduce(0) { $0 + $1.size }
        for (url, values) in retained.sorted(by: { $0.value.modified < $1.value.modified }) where total > maximumBytes {
            try? FileManager.default.removeItem(at: url)
            total -= values.size
        }
    }
}
