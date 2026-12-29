import Foundation
import CoreLocation

// MARK: - Kommuner

/// Motsvarar `KOM` i portal/index.html. Göteborg och Partille finns i appen. Övriga kommuner läses ur
/// k/kommuner.json och laddas först när någon söker där (`lazy`). Deras adressnummer börjar på `fixedBase`,
/// så numren blir desamma som i portalens länkar #a<nummer>.
struct Kommun: Identifiable, Hashable {
    enum Feature: String { case vagar, miljo, op, stops, shops, planarbete, geoteknik, projekt }

    let id: String
    let namn: String
    let dir: String
    let org: String
    let hamtad: String
    let har: Set<Feature>
    var karta: URL? = nil
    var plansida: URL? = nil
    /// Kommunens sida om gällande detaljplaner. Länkas bara när en plan saknar egen länk.
    var planarkiv: URL? = nil
    var saknas: String? = nil
    /// Kommunens fullständiga namn, t.ex. "Uppsala kommun".
    var kommunNamn: String = ""
    var fixedBase: Int? = nil
    /// EPSG-kod för koordinaterna: 3007 för Göteborg och Partille, 3006 för övriga.
    var crs: Int = 3007
    var lazy = false
    /// Kommunens adresser ligger inom rutan [minst e, minst n, störst e, störst n] i kommunens koordinatsystem.
    /// Visar vilken kommun en position ligger i innan adresserna har laddats.
    var ruta: [Double] = []
    /// Grannkommun till Göteborg: stadens planarbeten nära gränsen visas även här.
    var grannPlanarbete = false
    /// Planerna kommer ur Lantmäteriets NGP, som främst har planer påbörjade från 2022.
    var ngp = false
    /// Texter och källor från k/kommuner.json ("kt").
    var texts: [String: String] = [:]
    var sources: [[String]] = []

    func has(_ f: Feature) -> Bool { har.contains(f) }

    /// Göteborgs projektdatabas visas, antingen för stadens egna adresser eller för en grannkommun.
    var visarPlanarbete: Bool { has(.planarbete) || grannPlanarbete }

    /// Bygglov hämtas från stadens anslagstavla. Finns bara för Göteborg.
    var visarBygglov: Bool { id == "goteborg" }

    /// Polisens händelser placeras med Göteborgs gator och stadsdelar.
    var visarPolis: Bool { id == "goteborg" }

    /// Parkering och städdagar ur stadens parkeringstjänst.
    var visarParkering: Bool { id == "goteborg" }

    /// Om en punkt i kommunens koordinatsystem ligger inom rutan, med marginal i meter.
    func rymmer(e: Double, n: Double, marginal: Double) -> Bool {
        guard ruta.count == 4 else { return false }
        return e >= ruta[0] - marginal && n >= ruta[1] - marginal && e <= ruta[2] + marginal && n <= ruta[3] + marginal
    }

    /// "stadens" för Göteborg, "kommunens" för övriga.
    var genitiv: String { has(.miljo) ? "stadens" : "kommunens" }

    /// Den som svarar på frågor om planen.
    var planOrg: String { has(.miljo) ? "Stadsbyggnadskontoret" : (kommunNamn.isEmpty ? org : kommunNamn) }

    /// Text när en NGP-kommuns adress inte ligger i någon plan i underlaget.
    var ngpGap: String {
        "\(kommunNamn) har inte lämnat sina äldre detaljplaner till Lantmäteriet. Adressen ligger troligen i en äldre plan som gäller. Kommunen kan svara på vilken."
    }

    /// Text ur k/kommuner.json ("kt"), eller standardtexten för en NGP-kommun. HTML-taggar tas bort.
    /// Samma nycklar som i portalen: b-plan-src, b-miljo-lead, b-fut-lead, b-fut-note.
    func text(_ key: String) -> String? {
        let kn = kommunNamn.isEmpty ? namn : kommunNamn
        let ngpTexts = [
            "b-plan-src": "Källa: Lantmäteriet, detaljplaner i Nationella geodataplattformen (NGP), som \(kn) har lämnat in. Adresspunkten har jämförts med planernas och bestämmelsernas gränser. Plattformen har främst planer som påbörjats från 2022.",
            "b-miljo-lead": "Vatten och mark vid adresspunkten. Appen har ännu inte buller, luftkvalitet, skyfall, översvämning eller radon för \(namn).",
            "b-fut-lead": "Nya detaljplaner (laga kraft från 2022) och pågående detaljplaner inom 1,5 km från adressen, så långt \(kn) har lämnat in dem till Lantmäteriet.",
            "b-fut-note": "Pågående planarbete som kommunen inte har lämnat in syns inte här. \(kn) listar sina planarbeten på kommunens webbplats.",
        ]
        guard let raw = texts[key] ?? (ngp ? ngpTexts[key] : nil) else { return nil }
        return raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// Källförteckningen för en kommun ur k/kommuner.json: [uppgift, källa].
    var sourceRows: [(String, String, String)] {
        let list = !sources.isEmpty ? sources : ngp ? [
            ["Adresser", "Lantmäteriet, belägenhetsadresser (CC BY 4.0)"],
            ["Detaljplaner och planbestämmelser", "Lantmäteriet, Nationella geodataplattformen (NGP), inlämnade av \(kommunNamn) (CC0)"],
            ["Skolor", "Skolverkets skolenhetsregister, aktiva skolenheter"],
            ["Planerat i området", "Lantmäteriet, nya och pågående detaljplaner i NGP"],
            ["Fastighetsavgift", "Skatteverket, belopp och procent för inkomståret 2026"],
        ] : []
        return list.filter { $0.count >= 2 }.map { ($0[0], $0[1], $0[0] == "Fastighetsavgift" ? "2026-11-25" : hamtad) }
    }

    static func == (l: Kommun, r: Kommun) -> Bool { l.id == r.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    /// Läser en post ur k/kommuner.json.
    static func fromJSON(_ d: [String: Any]) -> Kommun? {
        guard let id = d["id"] as? String, let namn = d["namn"] as? String, let b = Parse.int(d["b"]) else { return nil }
        let har = Set(((d["har"] as? [String: Any]) ?? [:]).keys.compactMap(Feature.init(rawValue:)))
        let kt = d["kt"] as? [String: Any] ?? [:]
        var k = Kommun(id: id, namn: namn, dir: d["dir"] as? String ?? "k/\(id)/", org: d["org"] as? String ?? "Lantmäteriet",
                       hamtad: d["hamtad"] as? String ?? "", har: har,
                       karta: (d["karta"] as? String).flatMap(URL.init(string:)), saknas: d["saknas"] as? String)
        k.kommunNamn = d["kommun"] as? String ?? namn
        k.plansida = (d["plansida"] as? String).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
        k.planarkiv = (d["planarkiv"] as? String).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
        k.fixedBase = b
        k.ruta = (d["ruta"] as? [Any] ?? []).compactMap { Parse.double($0) }
        k.crs = Parse.int(d["crs"]) ?? 3006
        k.lazy = true
        k.ngp = (Parse.int(d["ngp"]) ?? 1) != 0
        k.texts = kt.compactMapValues { $0 as? String }
        k.sources = (kt["b-kallor"] as? [Any] ?? []).compactMap { ($0 as? [Any])?.compactMap { $0 as? String } }
        return k
    }

    /// Fylls på med kommunerna i k/kommuner.json när datan laddas.
    nonisolated(unsafe) static var all: [Kommun] = [
        Kommun(id: "goteborg", namn: "Göteborg", dir: "", org: "Göteborgs Stad", hamtad: "2026-11-25",
               har: [.vagar, .miljo, .op, .stops, .shops, .planarbete]),
        Kommun(id: "partille", namn: "Partille", dir: "k/partille/", org: "Partille kommun", hamtad: "2026-11-27",
               har: [.vagar, .geoteknik, .projekt],
               karta: URL(string: "https://geodata.partille.se/portal/apps/experiencebuilder/experience/?id=474d7df7acca4470aa21f7092a467c70"),
               plansida: URL(string: "https://www.partille.se/bygga-bo--miljo/samhallsplanering/pagaende-detaljplanering/"),
               saknas: "trafikbuller, luftkvalitet, skyfall, översvämning och markradon",
               kommunNamn: "Partille kommun", grannPlanarbete: true),
    ]
}

// MARK: - Adresser

struct Street {
    let name: String
    let folded: String
    let first: Int
    let count: Int
    let kommun: Int
    let postort: String
}

struct Address: Identifiable, Hashable {
    let id: Int          // plats i den sammanslagna listan, samma som #a<nummer> i portalen
    let label: String
    let street: Int
    let kommun: Int
    let local: Int       // plats inom kommunens lista, används för miljödatafilerna
    let nr: String
    let e: Double
    let n: Double
    let plans: [Int]

    var coordinate: CLLocationCoordinate2D { Sweref.toWGS84(e: e, n: n, crs: Kommun.all[kommun].crs) }

    /// Nyckel som inte ändras när datan byggs om, för sparade adresser och anteckningar.
    var key: String { kommun == 0 ? label : "\(Kommun.all[kommun].namn):\(label)" }

    static func == (l: Address, r: Address) -> Bool { l.id == r.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

// MARK: - Planer

struct PlanRecord {
    let bet: String
    let typ: String
    let name: String
    let url: String
    let besk: String
    let lk: String
}

struct PlanInfo: Identifiable {
    enum Group: Int, CaseIterable {
        case plan, fast, omr
        var title: String {
            switch self {
            case .plan: return "Detaljplaner"
            case .fast: return "Fastighetsindelning"
            case .omr: return "Områdesbestämmelser"
            }
        }
    }

    var id: String { bet }
    let bet: String
    let typ: String
    let name: String
    let url: URL?
    let besk: URL?
    let lagaKraft: String
    let group: Group
    let about: String

    var title: String { name.isEmpty ? typ : name }

    static let types: [String: (Group, String)] = [
        "Detaljplan": (.plan, "Bestämmer hur mark och byggnader får användas, till exempel vad som får byggas, hur högt och var."),
        "Stadsplan": (.plan, "Äldre plantyp från tiden före 1987. Gäller i dag som detaljplan."),
        "Byggnadsplan": (.plan, "Äldre plantyp för områden utanför stadskärnan. Gäller i dag som detaljplan."),
        "Detaljplan ändring": (.plan, "Ändrar eller kompletterar en tidigare plan på en eller flera punkter."),
        "Generalplan": (.plan, "Äldre översiktlig plan från tiden före plan- och bygglagen."),
        "Tomtindelning": (.fast, "Äldre beslut om hur kvarteret delas in i tomter. Gäller som fastighetsindelningsbestämmelse."),
        "Fastighetsplan": (.fast, "Beslut om hur marken delas in i fastigheter. Gäller som fastighetsindelningsbestämmelse."),
        "Avstyckningsplan": (.fast, "Äldre plan för hur marken delas in i tomter."),
        "Områdesbestämmelse": (.omr, "Enklare bestämmelser för ett område utan detaljplan, till exempel om kulturmiljö."),
        "Områdesbestämmelse ändring": (.omr, "Ändrar tidigare områdesbestämmelser."),
        "Enkelt planförfarande": (.plan, "Detaljplan som tagits fram med enkelt planförfarande. Gäller som andra detaljplaner."),
        "Bestämmelser": (.plan, "Särskilda bestämmelser som kompletterar en detaljplan. Plankartan visar vad de gäller."),
        "Gatuhöjder": (.plan, "Äldre beslut om gatornas höjdläge."),
    ]
}

// MARK: - Service

struct Line {
    let name: String
    let type: String
    let desc: String
}

/// En plats i närheten: hållplats, skola, förskola, butik eller apotek.
struct Place: Identifiable {
    enum Kind { case stop, school, preschool, shop, pharmacy }
    let id: String
    let kind: Kind
    let name: String
    let e: Double
    let n: Double
    var lines: [Int] = []
    var level: String = ""      // "gr" eller "gy" för skolor
    var grades: String = ""
    var address: String = ""
    var code: String = ""       // förskolans id hos Göteborgs Stad
    var subtype: String = ""
    var kommunName: String = "" // skolor och förskolor nära kommungränsen
    var crs: Int = 3007
    /// Sidan om förskolan, eller hållplatsens avgångstavla.
    var link: URL? = nil

    var coordinate: CLLocationCoordinate2D { Sweref.toWGS84(e: e, n: n, crs: crs) }
}

struct Service {
    var stops: [Place] = []
    var schools: [Place] = []
    var preschools: [Place] = []
    var shops: [Place] = []
    var pharmacies: [Place] = []
    var lines: [Line] = []
}

struct Nearby: Identifiable {
    let place: Place
    let m: Int
    var id: String { place.id }
}

// MARK: - Miljö per adress

struct EnvMeta {
    let leqBands: [[Int]]
    let maxBands: [[Int]]
    let radon: [String]
    let block: Int
}

enum GeoInfo {
    case covered(count: Int, latest: String?, earliest: String?)
    case nearest(Int?)
}

struct EnvRow {
    var leq: Int?
    var lmax: Int?
    var no2: Double?
    var pm10x10: Double?
    var radon: Int?
    var skyfall: Int?
    var flood: Int?
    var foro: Int?
    var flyg: Int?
    var fm: Int?
    var farligtGods: Int?
    var framtid: [(id: Int, m: Int)] = []
    var fastighet: String?
    var area: Int?
    var leqLow: Int?
    var lmaxLow: Int?
    var geo: GeoInfo?
    /// Planbestämmelser som täcker adresspunkten (index i planer.json "b"), bara för NGP-kommuner.
    var best: [Int] = []
    /// Träffar i lager.json: lager, objekt och avstånd i meter (0 = adresspunkten ligger i objektet).
    var lager: [(l: Int, o: Int, m: Int)] = []
}

// MARK: - Lager (lager.json)

/// Ett kartlager som räknats mot adresserna, t.ex. förorenade områden eller strandskydd.
/// Texterna kommer från datan, så att nya lager kan läggas till utan ny app.
struct Layer {
    /// "inom": bara om punkten ligger i en yta. "yta": inom eller närmaste avstånd.
    /// "lista": objekten vid punkten eller de närmaste. "hogst": högsta bandet (t.ex. buller).
    let id: String
    let grupp: String
    let titel: String
    let satt: String
    let inText: String
    let nara: String
    let naraIntro: String
    let tom: String
    let not: String
    let kalla: String
    /// [namn, detalj, länk]
    let objects: [[String]]
}

/// En planbestämmelse ur NGP: kategori, text och om den är en användningsbestämmelse.
struct Bestammelse {
    let kategori: String
    let text: String
    let anvandning: Bool
}

// MARK: - Framtid (översiktsplan eller samhällsbyggnadsprojekt)

enum Geometry {
    case point([Double])
    case line([[Double]])
    case multiLine([[[Double]]])
    case polygon([[[Double]]])
    case multiPolygon([[[[Double]]]])
}

struct FutureFeature {
    let n: String
    let k: String
    let t: String
    let r: String
    let b: String
    let u: String
    let gb: String
    let c: String
    let a: String
    let links: [(String, String)]
    let geometry: Geometry?

    var title: String { n.isEmpty ? k : n }
}

struct FutureData {
    let src: String
    let url: String?
    let beslut: String?
    let features: [FutureFeature]
}

// MARK: - Pågående planarbete

struct PlanWork: Identifiable {
    var id: String { namn + "|\(e)|\(n)" }
    let namn: String
    let slag: String
    let steg: String
    let fas: String
    let e: Double
    let n: Double
    let lank: URL?
    let syn: (String?, String?)
    let ungefar: Bool
}

struct PlanWorkData {
    let updated: String?
    let phases: [String: String]
    let items: [PlanWork]
}
