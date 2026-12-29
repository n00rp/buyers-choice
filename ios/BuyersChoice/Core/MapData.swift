import Foundation

/// En sorts uppgift på kartan. Användaren väljer vilka som visas, och valet sparas i telefonen.
enum MapLayer: String, CaseIterable, Identifiable {
    case planerat, planarbete, bygglov
    case skola, forskola, butik, hallplats
    case parkering, boende, stad
    case oversvamning, skyfall, buller, ebh, strandskydd, ri_kultur
    case polis

    var id: String { rawValue }

    /// Lager som hämtas som rutor ur portal/karta/ först när de slås på.
    static let tiled: Set<MapLayer> = [.oversvamning, .skyfall, .buller, .ebh, .strandskydd, .ri_kultur]
    var isTiled: Bool { MapLayer.tiled.contains(self) }

    /// Det som visas tills användaren har valt själv. Bara en grupp, så att kartan är lätt att läsa på en mobil.
    static let standard: Set<MapLayer> = [.planerat, .planarbete, .bygglov]

    /// Vilka lager som finns för en kommun. Rutornas lager står i karta/lager.json.
    static func available(_ K: Kommun, info: MapInfo?) -> [MapLayer] {
        let tiles = Set(info?.kommuner[K.id] ?? [])
        return allCases.filter { l in
            switch l {
            case .planerat, .skola, .forskola: return true
            case .planarbete: return K.visarPlanarbete
            case .bygglov: return K.visarBygglov
            case .butik: return K.has(.shops)
            case .hallplats: return K.has(.stops)
            case .parkering, .boende, .stad: return K.visarParkering
            case .polis: return K.visarPolis
            default: return tiles.contains(l.rawValue)
            }
        }
    }
}

enum MapGroup: String, CaseIterable, Identifiable {
    case bygge, vardag, parkering, risk, polis
    var id: String { rawValue }

    var layers: [MapLayer] {
        switch self {
        case .bygge: return [.planerat, .planarbete, .bygglov]
        case .vardag: return [.skola, .forskola, .butik, .hallplats]
        case .parkering: return [.parkering, .boende, .stad]
        case .risk: return [.oversvamning, .skyfall, .buller, .ebh, .strandskydd, .ri_kultur]
        case .polis: return [.polis]
        }
    }

    /// Det som slås på när gruppen väljs första gången. Resten finns i filtret.
    var first: [MapLayer] {
        switch self {
        case .parkering: return [.parkering, .boende]
        case .risk: return [.oversvamning, .skyfall]
        default: return layers
        }
    }

    /// Kort namn under knappen på kartan.
    var short: String {
        switch self {
        case .bygge: return "Planer"
        case .vardag: return "Service"
        case .parkering: return "Parkering"
        case .risk: return "Risker"
        case .polis: return "Polis"
        }
    }

    var title: String {
        switch self {
        case .bygge: return "Planer och byggen"
        case .vardag: return "Skolor och service"
        case .parkering: return "Parkering"
        case .risk: return "Miljö och risk"
        case .polis: return "Polisens händelser"
        }
    }
}

/// Vad som är påslaget på kartan.
struct MapChoice: Equatable {
    var on: Set<MapLayer> = MapLayer.standard
    /// Det som var påslaget i en grupp när den stängdes av, så att samma val kommer tillbaka.
    var last: [MapGroup: Set<MapLayer>] = [:]

    func isOn(_ g: MapGroup) -> Bool { !on.isDisjoint(with: g.layers) }

    mutating func toggle(_ l: MapLayer) { if on.contains(l) { on.remove(l) } else { on.insert(l) } }

    /// Stänger av hela gruppen, eller slår på det som var valt senast. Lager som kommunen saknar räknas inte.
    mutating func toggle(_ g: MapGroup, available: [MapLayer]) {
        let here = Set(g.layers).intersection(available)
        if !on.isDisjoint(with: here) {
            last[g] = on.intersection(here)
            on.subtract(here)
            return
        }
        let want = (last[g] ?? Set(g.first)).intersection(here)
        on.formUnion(want.isEmpty ? here : want)
    }
}

// MARK: - Rutor

/// Titel, förklaring och källa per lager ur karta/lager.json, och vilka lager varje kommun har.
struct MapInfo {
    struct Item { let title: String; let text: String; let source: String }
    let layers: [String: Item]
    let kommuner: [String: [String]]
}

/// En yta, linje eller punkt ur en kartruta, med koordinater i kommunens system.
struct TileShape: Identifiable {
    let id: String
    let layer: MapLayer
    let name: String
    let detail: String
    let link: URL?
    /// Ytor som ringar [x1, y1, x2, y2, …]: ytterkanten först, sedan hålen.
    let areas: [[[Double]]]
    let lines: [[Double]]
    let points: [[Double]]

    /// Om punkten ligger i någon av ytorna och inte i ett hål.
    func contains(e: Double, n: Double) -> Bool {
        areas.contains { rings in rings.reduce(false) { $0 != TileShape.inside($1, e, n) } }
    }

    private static func inside(_ r: [Double], _ x: Double, _ y: Double) -> Bool {
        var hit = false
        let c = r.count / 2
        guard c > 2 else { return false }
        var j = c - 1
        for i in 0..<c {
            let xi = r[2 * i], yi = r[2 * i + 1], xj = r[2 * j], yj = r[2 * j + 1]
            if (yi > y) != (yj > y), x < (xj - xi) * (y - yi) / (yj - yi) + xi { hit.toggle() }
            j = i
        }
        return hit
    }
}

struct MapTile {
    static let size = 2500.0
    /// Så långt från adressen ritas ytor och linjer.
    static let radius = 1200.0

    let shapes: [TileShape]

    static func path(_ K: Kommun, e: Double, n: Double) -> String {
        "karta/\(K.id)/\(Int((e / size).rounded(.down)))_\(Int((n / size).rounded(.down))).json"
    }
}

// MARK: - Markeringar

/// En tryckbar markering på kartan.
struct MapMarker: Identifiable, Equatable {
    let id: String
    let layer: MapLayer
    let title: String
    let sub: String
    let m: Int
    let e: Double
    let n: Double
    /// Text i stället för symbol, t.ex. "M4".
    var label: String? = nil
    /// Pågående bygge, som har en egen symbol.
    var building = false
}

/// Markeringar som ligger så tätt att de visas som en siffra.
struct MapCluster: Identifiable, Equatable {
    let markers: [MapMarker]
    let e: Double
    let n: Double

    var id: String { markers.count == 1 ? markers[0].id : "c:\(markers[0].id):\(markers.count)" }

    /// Gruppen, om alla markeringar hör till samma.
    var group: MapGroup? {
        let g = Set(markers.compactMap { m in MapGroup.allCases.first { $0.layers.contains(m.layer) } })
        return g.count == 1 ? g.first : nil
    }

    /// Halva avståndet mellan de yttersta markeringarna, i meter.
    var spread: Double {
        let es = markers.map(\.e), ns = markers.map(\.n)
        return hypot((es.max() ?? 0) - (es.min() ?? 0), (ns.max() ?? 0) - (ns.min() ?? 0)) / 2
    }

    /// Slår ihop markeringar som ligger närmare varandra än `radius` meter. De närmast adressen
    /// blir mitt i sin grupp, så resultatet hoppar inte när kartan flyttas. Den valda står alltid för sig.
    static func build(_ markers: [MapMarker], radius: Double, selected: String? = nil) -> [MapCluster] {
        var groups: [[MapMarker]] = []
        for x in markers.sorted(by: { ($0.m, $0.id) < ($1.m, $1.id) }) {
            if x.id != selected,
               let i = groups.firstIndex(where: { $0[0].id != selected && hypot($0[0].e - x.e, $0[0].n - x.n) < radius }) {
                groups[i].append(x)
            } else {
                groups.append([x])
            }
        }
        return groups.map { g -> MapCluster in
            var e = 0.0, n = 0.0
            for x in g { e += x.e; n += x.n }
            return MapCluster(markers: g, e: e / Double(g.count), n: n / Double(g.count))
        }
    }
}
