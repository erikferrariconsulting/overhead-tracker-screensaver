import AppKit
import SwiftUI
import MapKit
import Combine
import AirAboveScreensaverCore

@MainActor
struct FlightCardView: View {
    let flight: Flight
    let positionText: String?
    let layout: FlightCardLayout

    @State private var logoImage: NSImage?
    @State private var onlineAirline: AirlineIdentity?

    init(flight: Flight, positionText: String?, layout: FlightCardLayout) {
        self.flight = flight
        self.positionText = positionText
        self.layout = layout

        let prefix = airlinePrefix(from: flight.callsign)
        let icao = icaoPrefix(from: prefix)
        let key = "logo:\(icao)"
        if let cached = FlightImageCache.shared.image(for: key) {
            _logoImage = State(initialValue: cached)
        } else {
            _logoImage = State(initialValue: nil)
        }
    }

    private var prefix: String {
        airlinePrefix(from: flight.callsign)
    }

    private var icao: String {
        icaoPrefix(from: prefix)
    }

    private var isAustralianAmbulance: Bool { flight.isAustralianAmbulance }

    private func isAustralianAirport(_ code: String) -> Bool {
        guard let coords = AirportDatabase.shared.airportCoordinates(for: code) else {
            return false
        }
        let lat = coords.latitude
        let lon = coords.longitude
        return (lat < 0 && lat > -45) && (lon > 110 && lon < 155)
    }

    private var displayCallsign: String {
        guard let identity = currentOnlineAirline, identity.iata != nil else {
            return formatCallsign(flight.callsign)
        }
        return identity.displayCallsign(flight.callsign)
    }

    private var currentOnlineAirline: AirlineIdentity? {
        onlineAirline?.icao == icao ? onlineAirline : nil
    }

    private var logoKey: String {
        "logo:\(icao)"
    }

    private var accentColor: Color { flight.phaseColor }

    private var phaseLabel: String {
        flight.isEmergency ? "EMERGENCY" : flight.phase.rawValue.uppercased()
    }

    var body: some View {
        ZStack {
            VStack(alignment: .leading, spacing: layout.compact ? 12 : 18) {
                HStack(alignment: .top, spacing: layout.compact ? 16 : 24) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(displayCallsign)
                            .foregroundStyle(.white)
                            .font(.system(size: layout.titleSize, weight: .bold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)

                        HStack(alignment: .center, spacing: 12) {
                            if isAustralianAmbulance {
                                Image(systemName: "staroflife.fill")
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 22)
                                    .foregroundStyle(.red)
                                    .padding(.horizontal, 8)
                                    .frame(height: 32)
                                    .background(Color.white.opacity(0.08))
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.15), lineWidth: 1)
                                    )
                            } else if let logoImage {
                                Image(nsImage: logoImage)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: layout.compact ? 80 : 100, height: layout.compact ? 26 : 30)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .accessibilityLabel("\(currentOnlineAirline?.name ?? lookupAirlineName(for: prefix) ?? icao) logo")
                            }

                            let airlineText: String = {
                                if isAustralianAmbulance {
                                    return "NSW Ambulance"
                                }
                                if let online = currentOnlineAirline { return online.name }
                                if let resolved = lookupAirlineName(for: prefix) {
                                    return resolved
                                }
                                let raw = flight.airline.trimmingCharacters(in: .whitespacesAndNewlines)
                                if raw.caseInsensitiveCompare("Unknown") == .orderedSame || raw.isEmpty {
                                    return "Unknown operator"
                                }
                                return raw
                            }()
                            Text(airlineText)
                                .font(.system(size: layout.compact ? 18 : 24, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.88))
                                .lineLimit(2)
                                .minimumScaleFactor(0.85)
                        }

                        let routeText: String = {
                            if flight.routeState == .unverified { return flight.routeState.message }
                            let origin = flight.originCity
                            let destination = flight.destinationCity
                            let originCode = flight.originAirportCode
                            let destinationCode = flight.destinationAirportCode
                            let hasOrigin = origin != "Unknown" && !origin.isEmpty
                            let hasDestination = destination != "Unknown" && !destination.isEmpty

                            func formatAirport(city: String, code: String?) -> String {
                                Flight.routeEndpointLabel(city: city, code: code,
                                    airportNameForCode: { AirportDatabase.shared.airportName(for: $0) })
                            }

                            if isAustralianAmbulance {
                                if hasOrigin && hasDestination && isAustralianAirport(origin) && isAustralianAirport(destination) {
                                    return "\(formatAirport(city: origin, code: originCode)) to \(formatAirport(city: destination, code: destinationCode))"
                                } else if hasOrigin && isAustralianAirport(origin) {
                                    return "Departing \(formatAirport(city: origin, code: originCode))"
                                } else if hasDestination && isAustralianAirport(destination) {
                                    return "Arriving at \(formatAirport(city: destination, code: destinationCode))"
                                } else {
                                    return "Air Ambulance Mission"
                                }
                            }

                            if !hasOrigin && !hasDestination {
                                return flight.routeState.message
                            } else if hasOrigin && !hasDestination {
                                return "Departing \(formatAirport(city: origin, code: originCode))"
                            } else if !hasOrigin && hasDestination {
                                return "Arriving at \(formatAirport(city: destination, code: destinationCode))"
                            } else {
                                return "\(formatAirport(city: origin, code: originCode)) to \(formatAirport(city: destination, code: destinationCode))"
                            }
                        }()

                        Text(routeText)
                            .font(.system(size: layout.compact ? 17 : 22, weight: .medium, design: .rounded))
                            .foregroundStyle(isAustralianAmbulance ? .red : accentColor)
                            .lineLimit(3)
                            .minimumScaleFactor(0.85)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 0)

                    FlightArtworkTileView(flight: flight, accentColor: accentColor, width: layout.photoWidth)
                }

                Text("\(flight.aircraftType)  \(flight.registration)")
                    .font(.system(size: layout.compact ? 13 : 16, weight: .regular, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.8))

                HStack(alignment: .top, spacing: layout.compact ? 8 : 16) {
                    statView(title: "ALT", value: "\(flight.altitudeFt) FT")
                    statView(title: "SPD", value: "\(flight.speedKt) KT")
                    statView(title: "DST", value: String(format: "%.1f KM", flight.distanceKm))
                    statView(title: "PHASE", value: phaseLabel)
                }

                if flight.isEmergency {
                    Text("EMERGENCY SQUAWK")
                        .font(.system(size: 16, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.red.opacity(0.2))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.red, lineWidth: 1)
                        )
                }
            }
            .padding(layout.padding)
            .frame(width: layout.width, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: layout.compact ? 22 : 28, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .background(
                RoundedRectangle(cornerRadius: layout.compact ? 22 : 28, style: .continuous)
                    .fill(Color(red: 0.06, green: 0.07, blue: 0.09).opacity(0.72))
                    .overlay(
                        RoundedRectangle(cornerRadius: layout.compact ? 22 : 28, style: .continuous)
                            .strokeBorder(accentColor.opacity(0.72), lineWidth: 2)
                    )
                    .shadow(color: Color.black.opacity(0.45), radius: 24, x: 0, y: 10)
                    .shadow(color: accentColor.opacity(0.18), radius: 12, x: 0, y: 4)
            )
            .foregroundStyle(.white)
            .overlay(alignment: .topTrailing) {
                if let positionText {
                    Text(positionText)
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.48))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(accentColor.opacity(0.75), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .offset(y: -34)
                        .padding(.trailing, 8)
                }
            }
        }
        .task(id: icao) {
            onlineAirline = nil
            guard !isAustralianAmbulance else { return }
            let identity = await AirlineLookupClient.shared.lookup(icao: icao)
            guard !Task.isCancelled else { return }
            onlineAirline = identity
        }
        .task(id: logoKey) {
            if isAustralianAmbulance {
                logoImage = nil
                return
            }
            guard !icao.isEmpty else {
                logoImage = nil
                return
            }

            if let cachedLogo = FlightImageCache.shared.image(for: logoKey) {
                logoImage = cachedLogo
            } else {
                logoImage = nil
                if let loadedLogo = await FlightArtworkFetcher.loadAirlineLogo(prefix: icao) {
                    logoImage = loadedLogo
                    FlightImageCache.shared.store(loadedLogo, for: logoKey)
                }
            }
        }
    }

    private func statView(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: layout.compact ? 10 : 12, weight: .bold, design: .monospaced))
                .foregroundStyle(accentColor)

            Text(value)
                .font(.system(size: layout.compact ? 12 : 16, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentTransition(.numericText())
                .animation(.spring(response: 0.4, dampingFraction: 0.8), value: value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

func aircraftFamilyLabel(for aircraftType: String) -> String? {
    let type = aircraftType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    switch type {
    case "A318", "A319", "A320", "A20N", "A321", "A21N":
        return "Airbus A320 family"
    case "A220", "BCS1", "BCS3":
        return "Airbus A220 family"
    case "A330", "A332", "A333", "A339", "A33X":
        return "Airbus A330 family"
    case "A350", "A359", "A35K":
        return "Airbus A350 family"
    case "B737", "B38M", "B739", "B738", "B737-700", "B737-800", "B737-900":
        return "Boeing 737 family"
    case "B747", "B748":
        return "Boeing 747 family"
    case "B757":
        return "Boeing 757 family"
    case "B767":
        return "Boeing 767 family"
    case "B777", "B77L", "B77W", "B772", "B773":
        return "Boeing 777 family"
    case "B787", "B788", "B789", "B78X":
        return "Boeing 787 Dreamliner"
    case "E190", "E195", "E170", "E175", "E2", "E190-E2", "E195-E2":
        return "Embraer E-Jet family"
    case "CRJ7", "CRJ9", "CRJX", "CRJ2":
        return "Bombardier CRJ family"
    case "DH8A", "DH8B", "DH8C", "DH8D":
        return "De Havilland Canada Dash 8 family"
    default:
        return nil
    }
}

func airlinePrefix(from callsign: String) -> String {
    let prefix = callsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    return prefix.split(whereSeparator: { !$0.isLetter }).first.map(String.init) ?? ""
}

func icaoPrefix(from prefix: String) -> String {
    let clean = prefix.uppercased()
    if clean.count == 3 {
        return clean
    }
    for (icao, iata) in icaoToIataCallsignMap {
        if iata == clean {
            return icao
        }
    }
    return AirlineDatabase.shared.icaoCode(forIata: clean) ?? clean
}

private let icaoToIataCallsignMap: [String: String] = [
    "ASA": "AS",
    "QFA": "QF",
    "QLK": "QF",
    "UAL": "UA",
    "AAL": "AA",
    "DLH": "LH",
    "DAL": "DL",
    "BAW": "BA",
    "AFR": "AF",
    "ANZ": "NZ",
    "SIA": "SQ",
    "UAE": "EK",
    "ETD": "EY",
    "VOZ": "VA",
    "JST": "JQ",
    "CPA": "CX",
    "CSN": "CZ",
    "CES": "MU",
    "CCA": "CA",
    "HAL": "HA",
    "WJA": "WS",
    "AIC": "AI",
    "JAL": "JL",
    "ANA": "NH",
    "THY": "TK",
    "QTR": "QR"
]

func formatCallsign(_ callsign: String) -> String {
    let trimmed = callsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    let letters = trimmed.prefix(while: { $0.isLetter })
    let suffix = trimmed.dropFirst(letters.count)
    let key = String(letters)
    if let iata = AirlineDatabase.shared.iataCode(foricao: key) {
        return "\(iata)\(suffix)"
    }
    if let iata = icaoToIataCallsignMap[key] {
        return "\(iata)\(suffix)"
    }
    return trimmed
}

func lookupAirlineName(for prefix: String) -> String? {
    let code = prefix.uppercased()
    if let name = AirlineDatabase.shared.airlineName(foricao: code) {
        return name
    }
    switch code {
    // Australia & Pacific
    case "QLK": return "QantasLink"
    case "QFA": return "Qantas"
    case "VOZ": return "Virgin Australia"
    case "JST": return "Jetstar"
    case "RXA": return "Regional Express"
    case "NZM": return "Air New Zealand Link"
    case "ANZ": return "Air New Zealand"
    case "FJI": return "Fiji Airways"
    case "ANG": return "Air Niugini"
    case "UTY": return "Alliance Airlines"
    case "PEL": return "Pel-Air"
    // North America
    case "ASA": return "Alaska Airlines"
    case "QXE": return "Horizon Air"
    case "UAL": return "United Airlines"
    case "AAL": return "American Airlines"
    case "DAL": return "Delta Air Lines"
    case "JBU": return "JetBlue"
    case "SWA": return "Southwest Airlines"
    case "WJA": return "WestJet"
    case "ACA": return "Air Canada"
    case "SKW": return "SkyWest Airlines"
    case "RPA": return "Republic Airways"
    case "EDV": return "Endeavor Air"
    case "GJS": return "GoJet Airlines"
    case "SCX": return "Sun Country Airlines"
    case "MES": return "Mesaba Airlines"
    case "PDT": return "Piedmont Airlines"
    case "PSA": return "PSA Airlines"
    case "HAL": return "Hawaiian Airlines"
    // Europe
    case "BAW": return "British Airways"
    case "AFR": return "Air France"
    case "DLH": return "Lufthansa"
    case "THY": return "Turkish Airlines"
    // Asia & Middle East
    case "SIA": return "Singapore Airlines"
    case "QTR": return "Qatar Airways"
    case "UAE": return "Emirates"
    case "ETD": return "Etihad Airways"
    case "TGW": return "Scoot"
    case "MAS": return "Malaysia Airlines"
    case "VJC": return "VietJet Air"
    case "PAL": return "Philippine Airlines"
    case "EVA": return "EVA Air"
    case "CPA": return "Cathay Pacific"
    case "CSN": return "China Southern"
    case "CES": return "China Eastern"
    case "CCA": return "Air China"
    case "FDM": return "Flyadeal"
    case "KAL": return "Korean Air"
    case "AAR": return "Asiana Airlines"
    case "CHH": return "Hainan Airlines"
    case "CXA": return "XiamenAir"
    case "CEB": return "Cebu Pacific"
    case "JAL": return "Japan Airlines"
    case "ANA": return "All Nippon Airways"
    case "AIC": return "Air India"
    case "CRK": return "Hong Kong Airlines"
    // Cargo & others
    case "FDX": return "FedEx Express"
    case "UPS": return "UPS Airlines"
    case "GTI": return "Atlas Air"
    case "CLX": return "Cargolux"
    case "DHK": return "DHL Air UK"
    case "TAY": return "ASL Airlines Belgium"
    case "NJT": return "NetJets"
    default: return nil
    }
}
