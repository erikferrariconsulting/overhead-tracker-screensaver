import AppKit
import SwiftUI
import MapKit
import Combine
import AirAboveScreensaverCore

func findSPMBundle(named name: String) -> Bundle? {
    let owner = Bundle(for: AirlineDatabase.self)
    for bundle in [owner, Bundle.main] + Bundle.allBundles + Bundle.allFrameworks {
        for resource in [name, "\(name)_\(name)"] {
            if let url = bundle.url(forResource: resource, withExtension: "bundle"), let result = Bundle(url: url) { return result }
        }
    }
    return nil
}

struct AirportInfo: Codable, Sendable {
    let iata: String
    let icao: String
    let name: String
    let latitude: Double
    let longitude: Double
}

private let defaultAirportsWithCoordinates: [AirportInfo] = [
    AirportInfo(iata: "SYD", icao: "YSSY", name: "Sydney", latitude: -33.9461, longitude: 151.177),
    AirportInfo(iata: "MEL", icao: "YMML", name: "Melbourne", latitude: -37.6733, longitude: 144.843),
    AirportInfo(iata: "BNE", icao: "YBBN", name: "Brisbane", latitude: -27.3842, longitude: 153.117),
    AirportInfo(iata: "PER", icao: "YPPH", name: "Perth", latitude: -31.9403, longitude: 115.967),
    AirportInfo(iata: "ADL", icao: "YPAD", name: "Adelaide", latitude: -34.945, longitude: 138.531),
    AirportInfo(iata: "CBR", icao: "YSCB", name: "Canberra", latitude: -35.3069, longitude: 149.195),
    AirportInfo(iata: "CNS", icao: "YBCS", name: "Cairns", latitude: -16.8858, longitude: 145.755),
    AirportInfo(iata: "OOL", icao: "YBCG", name: "Gold Coast", latitude: -28.1644, longitude: 153.505),
    AirportInfo(iata: "TSV", icao: "YBTL", name: "Townsville", latitude: -19.2525, longitude: 146.765),
    AirportInfo(iata: "DRW", icao: "YPDN", name: "Darwin", latitude: -12.4147, longitude: 130.877),
    AirportInfo(iata: "HBA", icao: "YMHB", name: "Hobart", latitude: -42.8361, longitude: 147.51),
    AirportInfo(iata: "LST", icao: "YMLT", name: "Launceston", latitude: -41.5456, longitude: 147.214),
]

public final class AirportDatabase: @unchecked Sendable {
    public static let shared = AirportDatabase()

    private var lookupTable: [String: String] = [:]
    private var airportsList: [AirportInfo] = []
    private let lock = NSLock()

    private init() {
        loadCachedData()
    }

    public func airportName(for code: String) -> String? {
        let cleaned = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleaned.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return lookupTable[cleaned]
    }

    public func weatherStations(latitude: Double, longitude: Double) -> [String] {
        lock.withLock {
            airportsList.compactMap { airport -> (String, Double)? in
                guard airport.icao.count == 4 else { return nil }
                let distance = Flight.distanceKm(fromLatitude: latitude, longitude: longitude,
                    toLatitude: airport.latitude, longitude: airport.longitude)
                return distance <= 150 ? (airport.icao, distance) : nil
            }.sorted { $0.1 < $1.1 }.prefix(16).map { $0.0 }
        }
    }

    public func airportCoordinates(for code: String) -> CLLocationCoordinate2D? {
        let cleaned = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleaned.isEmpty else { return nil }
        return lock.withLock {
            if let airport = airportsList.first(where: { $0.iata == cleaned || $0.icao == cleaned }) {
                return CLLocationCoordinate2D(latitude: airport.latitude, longitude: airport.longitude)
            }
            return nil
        }
    }

    public struct ProjectedAirport {
        public let name: String
        public let code: String
        public let point: NSPoint
    }

    // Projects coordinates using MapKit snapshot instance to check bounding box
    public func projectedAirports(in snapshot: AnyObject, bounds: NSRect) -> [ProjectedAirport] {
        lock.lock()
        let list = airportsList
        lock.unlock()

        guard let mapSnapshot = snapshot as? MKMapSnapshotter.Snapshot else { return [] }

        var result: [ProjectedAirport] = []
        for airport in list {
            let coord = CLLocationCoordinate2D(latitude: airport.latitude, longitude: airport.longitude)
            let point = mapSnapshot.point(for: coord)
            if bounds.contains(point) {
                let code = !airport.icao.isEmpty ? airport.icao : airport.iata
                result.append(ProjectedAirport(name: airport.name, code: code, point: point))
            }
        }
        return result
    }

    private var cacheFileURL: URL? {
        let fileManager = FileManager.default
        guard let cachesDir = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let appCacheDir = cachesDir.appendingPathComponent("com.airabove.screensaver", isDirectory: true)
        try? fileManager.createDirectory(at: appCacheDir, withIntermediateDirectories: true, attributes: nil)
        return appCacheDir.appendingPathComponent("airports_cache_v2.json")
    }

    private func loadCachedData() {
        lock.lock()
        defer {
            // Supplement every source, including older package and disk caches.
            // Keep upstream coordinates when the package eventually adds YSWS.
            // Source: datasets/airport-codes (OurAirports), checked 2026-09-17.
            let westernSydney = AirportInfo(
                iata: "WSI", icao: "YSWS", name: "Western Sydney",
                latitude: -33.883461, longitude: 150.712981
            )
            if !airportsList.contains(where: { $0.icao == westernSydney.icao || $0.iata == westernSydney.iata }) {
                airportsList.append(westernSydney)
            }
            lookupTable["WSI"] = lookupTable["WSI"] ?? westernSydney.name
            lookupTable["YSWS"] = lookupTable["YSWS"] ?? westernSydney.name
            lock.unlock()
        }

        // 1. Try loading from SPM package first (highest priority)
        if let bundle = findSPMBundle(named: "Ip2LocationIataIcao"),
           let csvURL = bundle.url(forResource: "iata-icao", withExtension: "csv"),
           let csvString = try? String(contentsOf: csvURL, encoding: .utf8) {

            let lines = csvString.components(separatedBy: .newlines)
            var list: [AirportInfo] = []
            var dict: [String: String] = [:]

            for line in lines {
                let cols = Self.parseCSVRow(line)
                guard cols.count >= 7 else { continue }

                let iata = cols[2].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                let icao = cols[3].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                let airportRaw = cols[4]
                let latRaw = cols[5]
                let lonRaw = cols[6]

                guard let latitude = Double(latRaw),
                      let longitude = Double(lonRaw) else {
                    continue
                }

                let cleanName = cleanAirportName(airportRaw)
                guard !cleanName.isEmpty else { continue }

                let info = AirportInfo(iata: iata, icao: icao, name: cleanName, latitude: latitude, longitude: longitude)
                list.append(info)

                if !iata.isEmpty && iata != "IATA" {
                    dict[iata] = cleanName
                }
                if !icao.isEmpty && icao != "ICAO" {
                    dict[icao] = cleanName
                }
            }

            if !list.isEmpty {
                self.airportsList = list
                self.lookupTable = dict
                return
            }
        }

        // 2. Fall back to cached JSON file
        if let url = cacheFileURL,
           let data = try? Data(contentsOf: url),
           let list = try? JSONDecoder().decode([AirportInfo].self, from: data) {
            self.airportsList = list
            var dict: [String: String] = [:]
            for airport in list {
                if !airport.iata.isEmpty { dict[airport.iata] = airport.name }
                if !airport.icao.isEmpty { dict[airport.icao] = airport.name }
            }
            self.lookupTable = dict
            return
        }

        // 3. Fall back to static defaults
        self.lookupTable = defaultAirports
        self.airportsList = defaultAirportsWithCoordinates
    }

    private func cleanAirportName(_ rawName: String) -> String {
        var name = rawName
        if let range = name.range(of: "\\s*\\([^)]*\\)", options: .regularExpression) {
            name.removeSubrange(range)
        }
        let suffixes = [" International Airport", " Regional Airport", " Airport", " Intl Airport"]
        for suffix in suffixes {
            if name.lowercased().hasSuffix(suffix.lowercased()) {
                name = String(name.dropLast(suffix.count))
                break
            }
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parseCSVRow(_ row: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false

        let chars = Array(row)
        var i = 0
        while i < chars.count {
            let char = chars[i]
            if char == "\"" {
                if inQuotes, i + 1 < chars.count, chars[i + 1] == "\"" {
                    current.append("\"")
                    i += 1
                } else { inQuotes.toggle() }
            } else if char == "," && !inQuotes {
                result.append(current)
                current = ""
            } else {
                current.append(char)
            }
            i += 1
        }
        result.append(current)
        return result
    }
}

public final class AirlineDatabase: @unchecked Sendable {
    public static let shared = AirlineDatabase()

    private let lock = NSLock()
    private var icaoToName: [String: String] = [:]
    private var icaoToIata: [String: String] = [:]
    private var isLoaded = false

    private init() {
        loadCachedData()
    }

    public func airlineName(foricao icao: String) -> String? {
        let cleaned = icao.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleaned.isEmpty else { return nil }
        return lock.withLock { icaoToName[cleaned] }
    }

    public func iataCode(foricao icao: String) -> String? {
        let cleaned = icao.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleaned.isEmpty else { return nil }
        return lock.withLock { icaoToIata[cleaned] }
    }

    public func icaoCode(forIata iata: String) -> String? {
        let cleaned = iata.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleaned.isEmpty else { return nil }
        return lock.withLock {
            for (icao, iataCode) in icaoToIata {
                if iataCode == cleaned {
                    return icao
                }
            }
            return nil
        }
    }

    private var cacheFileURL: URL? {
        let fileManager = FileManager.default
        guard let cachesDir = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let appCacheDir = cachesDir.appendingPathComponent("com.airabove.screensaver", isDirectory: true)
        try? fileManager.createDirectory(at: appCacheDir, withIntermediateDirectories: true, attributes: nil)
        return appCacheDir.appendingPathComponent("airlines_cache_v1.json")
    }

    private func loadCachedData() {
        // Apply current identity after every source, including older disk caches.
        // Scoot has used TR / TGW since the July 2017 brand merger.
        defer {
            lock.withLock {
                icaoToName["TGW"] = "Scoot"
                icaoToIata["TGW"] = "TR"
                if icaoToIata["SCO"] == "TR" { icaoToIata["SCO"] = nil }
            }
        }
        // The pinned IataUtils manifest points at a nonexistent resource path.
        // Ship the database in both hosts so clean installs work without a cache.
        let hostBundle = Bundle(for: AirlineDatabase.self)
        if let csvURL = hostBundle.url(forResource: "iata_airlines", withExtension: "csv"),
           let csvString = try? String(contentsOf: csvURL, encoding: .utf8) {
            parseCSV(csvString)
            return
        }

        // Support package resources if upstream fixes its manifest.
        if let bundle = findSPMBundle(named: "IataUtils"),
           let csvURL = bundle.url(forResource: "iata_airlines", withExtension: "csv"),
           let csvString = try? String(contentsOf: csvURL, encoding: .utf8) {
            parseCSV(csvString)
            return
        }

        // 2. Fall back to cached JSON file
        guard let cacheURL = cacheFileURL,
              let data = try? Data(contentsOf: cacheURL),
              let dict = try? JSONDecoder().decode(CacheStructure.self, from: data) else {
            return
        }

        lock.withLock {
            self.icaoToName = dict.icaoToName
            self.icaoToIata = dict.icaoToIata
            self.isLoaded = true
        }
    }

    private func parseCSV(_ csv: String) {
        var tempName: [String: String] = [:]
        var tempIata: [String: String] = [:]

        let lines = csv.components(separatedBy: .newlines)
        for line in lines.dropFirst() {
            let fields = line.components(separatedBy: "^")
            guard fields.count >= 3 else { continue }

            let iata = fields[0].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let icao = fields[1].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let name = fields[2].trimmingCharacters(in: .whitespacesAndNewlines)

            guard !icao.isEmpty else { continue }

            if !name.isEmpty {
                tempName[icao] = name
            }
            if !iata.isEmpty {
                tempIata[icao] = iata
            }
        }

        lock.withLock {
            self.icaoToName = tempName
            self.icaoToIata = tempIata
            self.isLoaded = true
        }


    }

    private struct CacheStructure: Codable {
        let icaoToName: [String: String]
        let icaoToIata: [String: String]
    }
}

let defaultAirports: [String: String] = [
    // Australia — major
    "YSSY": "Sydney", "YSAY": "Sydney", "YMLB": "Melbourne", "YMML": "Melbourne", "YBBN": "Brisbane",
    "YPPH": "Perth", "YPAD": "Adelaide", "YSCB": "Canberra", "YBCS": "Cairns", "YBHM": "Hamilton Is",
    "YBTL": "Townsville", "YBAS": "Alice Springs", "YBDG": "Bendigo", "YDBY": "Derby",
    "YSNF": "Norfolk Is", "YAGD": "Aganda", "YMHB": "Hobart", "YMLT": "Launceston",
    "SYD": "Sydney", "MEL": "Melbourne", "BNE": "Brisbane", "PER": "Perth", "ADL": "Adelaide",
    "CBR": "Canberra", "CNS": "Cairns", "OOL": "Gold Coast", "TSV": "Townsville", "DRW": "Darwin",
    "HBA": "Hobart", "LST": "Launceston", "MKY": "Mackay", "ROK": "Rockhampton",
    // Australia — NSW regional
    "YWLM": "Newcastle", "NTL": "Newcastle",
    "YBNA": "Ballina", "BNK": "Ballina",
    "YCFS": "Coffs Harbour", "CFS": "Coffs Harbour",
    "YPMQ": "Port Macquarie", "PQQ": "Port Macquarie",
    "YSDU": "Dubbo", "DBO": "Dubbo",
    "YSWG": "Wagga Wagga", "WGA": "Wagga Wagga",
    "YSTW": "Tamworth", "TMW": "Tamworth",
    "YARM": "Armidale", "ARM": "Armidale",
    "YORG": "Orange", "OAG": "Orange",
    "YMRY": "Moruya", "MYA": "Moruya",
    "YMER": "Merimbula", "MIM": "Merimbula",
    "YBHI": "Broken Hill", "BHQ": "Broken Hill",
    "YLHI": "Lord Howe Is", "LDH": "Lord Howe Is",
    "YGTH": "Griffith", "GFF": "Griffith",
    "YLIS": "Lismore", "LSY": "Lismore",
    "YDPO": "Devonport", "DPO": "Devonport",
    // International
    "NZAA": "Auckland", "NZCH": "Christchurch", "NZWN": "Wellington", "NZQN": "Queenstown",
    "AKL": "Auckland", "CHC": "Christchurch", "WLG": "Wellington", "ZQN": "Queenstown",
    "WSSS": "Singapore", "WSAP": "Singapore", "SIN": "Singapore",
    "VHHH": "Hong Kong", "HKG": "Hong Kong",
    "RJAA": "Tokyo", "RJTT": "Tokyo", "NRT": "Tokyo", "HND": "Tokyo",
    "RJBB": "Osaka", "RJOO": "Osaka", "KIX": "Osaka", "ITM": "Osaka",
    "RKSI": "Seoul", "RKSS": "Seoul", "ICN": "Seoul", "GMP": "Seoul",
    "RCTP": "Taipei", "RCSS": "Taipei", "TPE": "Taipei", "TSA": "Taipei",
    "VTBS": "Bangkok", "VTBD": "Bangkok", "BKK": "Bangkok", "DMK": "Bangkok",
    "WMKK": "Kuala Lumpur", "KUL": "Kuala Lumpur",
    "WADD": "Bali", "WIII": "Jakarta", "DPS": "Bali", "CGK": "Jakarta",
    "VMMC": "Macau", "MFM": "Macau",
    "VVTS": "Ho Chi Minh City", "SGN": "Ho Chi Minh City",
    "VVNB": "Hanoi", "HAN": "Hanoi",
    "VTCC": "Chiang Mai", "CNX": "Chiang Mai",
    "VTSP": "Phuket", "HKT": "Phuket",
    "RPLL": "Manila", "MNL": "Manila",
    "VDPP": "Phnom Penh", "PNH": "Phnom Penh",
    "VDSR": "Siem Reap", "REP": "Siem Reap",
    "KLAX": "Los Angeles", "LAX": "Los Angeles",
    "KSFO": "San Francisco", "SFO": "San Francisco",
    "KJFK": "New York", "JFK": "New York",
    "KEWR": "Newark", "EWR": "Newark",
    "KORD": "Chicago", "ORD": "Chicago",
    "KDFW": "Dallas", "DFW": "Dallas",
    "KIAH": "Houston", "IAH": "Houston",
    "KMIA": "Miami", "MIA": "Miami",
    "EGLL": "London", "EGKK": "London", "EGSS": "London", "EGLC": "London",
    "LHR": "London", "LGW": "London", "STN": "London", "LCY": "London", "LTN": "London",
    "LFPG": "Paris", "LFPO": "Paris", "CDG": "Paris", "ORY": "Paris",
    "EHAM": "Amsterdam", "AMS": "Amsterdam",
    "EDDF": "Frankfurt", "FRA": "Frankfurt",
    "EDDM": "Munich", "MUC": "Munich",
    "LEMD": "Madrid", "MAD": "Madrid",
    "LEBL": "Barcelona", "BCN": "Barcelona",
    "LIRF": "Rome", "LIMC": "Milan", "FCO": "Rome", "MXP": "Milan", "LIN": "Milan",
    "EGPH": "Edinburgh", "EGPF": "Glasgow", "EDI": "Edinburgh", "GLA": "Glasgow",
    "EIDW": "Dublin", "DUB": "Dublin",
    "EBBR": "Brussels", "BRU": "Brussels",
    "EKCH": "Copenhagen", "CPH": "Copenhagen",
    "ESSA": "Stockholm", "ARN": "Stockholm",
    "ENGM": "Oslo", "OSL": "Oslo",
    "EFHK": "Helsinki", "HEL": "Helsinki",
    "LSZH": "Zurich", "ZRH": "Zurich",
    "LSGG": "Geneva", "GVA": "Geneva",
    "LOWW": "Vienna", "VIE": "Vienna",
    "EPWA": "Warsaw", "WAW": "Warsaw",
    "LKPR": "Prague", "PRG": "Prague",
    "LHBP": "Budapest", "BUD": "Budapest",
    "LGAV": "Athens", "ATH": "Athens",
    "LTFM": "Istanbul", "LTBA": "Istanbul", "IST": "Istanbul", "SAW": "Istanbul",
]


public enum ReferenceData {
    /// Parse bundled databases once on a worker before the first map/card render.
    public static func prepare() async {
        await Task.detached(priority: .utility) {
            _ = AirportDatabase.shared
            _ = AirlineDatabase.shared
        }.value
    }
}
