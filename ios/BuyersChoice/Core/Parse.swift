import Foundation

/// Läser portalens kompakta JSON-format. Filerna är listor av listor för att hållas små,
/// så de läses med JSONSerialization och plockas isär här.
enum Parse {
    static func json(_ data: Data) throws -> Any {
        try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    static func int(_ v: Any?) -> Int? {
        guard let v, !(v is NSNull) else { return nil }
        if let i = v as? Int { return i }
        if let d = v as? Double { return Int(d.rounded()) }
        return nil
    }

    static func double(_ v: Any?) -> Double? {
        guard let v, !(v is NSNull) else { return nil }
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        return nil
    }

    static func str(_ v: Any?) -> String? {
        guard let v, !(v is NSNull) else { return nil }
        if let s = v as? String { return s }
        if let i = v as? Int { return String(i) }
        return nil
    }

    static func at(_ a: [Any], _ i: Int) -> Any? { i < a.count ? a[i] : nil }

    /// Index -1 betyder att uppgift saknas i miljöfilerna.
    static func index(_ v: Any?) -> Int? {
        guard let i = int(v), i >= 0 else { return nil }
        return i
    }

    // MARK: Adresser

    struct KommunData {
        let base: Int
        let count: Int
        let pfx: String
        let plans: [PlanRecord]
        let best: [Bestammelse]
        let service: Service
        let addresses: [Address]
    }

    struct KommunParsed {
        let data: KommunData
        let streets: [Street]
    }

    /// Läser en kommuns adresser, planer och service. Adressnumren börjar på `base` och gatornas
    /// nummer på `streetBase`, så att de passar in i de sammanslagna listorna.
    static func kommun(km: Int, base: Int, streetBase: Int, adresser: Data, planer: Data, service: Data) throws -> KommunParsed {
        let K = Kommun.all[km]
        guard let a = try json(adresser) as? [String: Any],
              let o = a["o"] as? [Any], let e0 = double(at(o, 0)), let n0 = double(at(o, 1)),
              let s = a["s"] as? [Any] else { throw DataError.format("adresser.json") }
        var addresses: [Address] = []
        var streets: [Street] = []
        for item in s {
            guard let st = item as? [Any], let name = str(at(st, 0)), let rows = at(st, 1) as? [Any] else { continue }
            let po = str(at(st, 2)) ?? K.namn
            let first = base + addresses.count
            let si = streetBase + streets.count
            for rowAny in rows {
                guard let r = rowAny as? [Any], r.count >= 3 else { continue }
                let nrRaw = str(r[0]) ?? ""
                let plans = r.count > 3 ? r[3...].compactMap { int($0) } : []
                addresses.append(Address(
                    id: base + addresses.count,
                    label: nrRaw.isEmpty ? name : "\(name) \(nrRaw)",
                    street: si, kommun: km, local: addresses.count,
                    nr: Txt.fold(nrRaw).replacingOccurrences(of: " ", with: ""),
                    e: (double(r[1]) ?? 0) + e0, n: (double(r[2]) ?? 0) + n0,
                    plans: plans))
            }
            streets.append(Street(name: name, folded: Txt.fold(name), first: first, count: base + addresses.count - first, kommun: km, postort: po))
        }

        guard let p = try json(planer) as? [String: Any], let pl = p["p"] as? [Any] else { throw DataError.format("planer.json") }
        let plans: [PlanRecord] = pl.map { any in
            let r = any as? [Any] ?? []
            return PlanRecord(bet: str(at(r, 0)) ?? "", typ: str(at(r, 1)) ?? "", name: str(at(r, 2)) ?? "",
                              url: str(at(r, 3)) ?? "", besk: str(at(r, 4)) ?? "", lk: str(at(r, 5)) ?? "")
        }
        let best: [Bestammelse] = (p["b"] as? [Any] ?? []).map { any in
            let r = any as? [Any] ?? []
            return Bestammelse(kategori: str(at(r, 0)) ?? "", text: str(at(r, 1)) ?? "", anvandning: (int(at(r, 2)) ?? 0) != 0)
        }
        var svc = try parseService(service)
        for kp in [\Service.stops, \Service.schools, \Service.preschools, \Service.shops, \Service.pharmacies] {
            svc[keyPath: kp] = svc[keyPath: kp].map { var q = $0; q.crs = K.crs; return q }
        }
        return KommunParsed(data: KommunData(base: base, count: addresses.count, pfx: p["pfx"] as? String ?? "", plans: plans,
                                             best: best, service: svc, addresses: addresses),
                            streets: streets)
    }

    static func parseService(_ data: Data) throws -> Service {
        guard let s = try json(data) as? [String: Any] else { throw DataError.format("service.json") }
        func rows(_ k: String) -> [[Any]] { (s[k] as? [Any] ?? []).compactMap { $0 as? [Any] } }
        func base(_ r: [Any], _ kind: Place.Kind, _ i: Int) -> Place {
            Place(id: "\(kind)-\(i)", kind: kind, name: str(at(r, 0)) ?? "", e: double(at(r, 1)) ?? 0, n: double(at(r, 2)) ?? 0)
        }
        var out = Service()
        out.stops = rows("stops").enumerated().map { i, r in
            var p = base(r, .stop, i)
            p.lines = (at(r, 3) as? [Any] ?? []).compactMap { int($0) }
            p.link = httpsURL(at(r, 4))
            return p
        }
        out.schools = rows("schools").enumerated().map { i, r in
            var p = base(r, .school, i)
            p.level = str(at(r, 3)) ?? ""
            p.grades = str(at(r, 4)) ?? ""
            p.address = str(at(r, 5)) ?? ""
            p.code = str(at(r, 6)) ?? ""
            p.kommunName = str(at(r, 8)) ?? ""
            return p
        }
        out.preschools = rows("pre").enumerated().map { i, r in
            var p = base(r, .preschool, i)
            p.address = str(at(r, 3)) ?? ""
            p.code = str(at(r, 4)) ?? ""
            p.subtype = str(at(r, 5)) ?? ""
            p.kommunName = str(at(r, 6)) ?? ""
            p.link = httpsURL(at(r, 7))
            return p
        }
        out.shops = rows("shops").enumerated().map { i, r in
            var p = base(r, .shop, i)
            p.address = str(at(r, 3)) ?? ""
            return p
        }
        out.pharmacies = rows("pharm").enumerated().map { i, r in
            var p = base(r, .pharmacy, i)
            p.address = str(at(r, 3)) ?? ""
            return p
        }
        out.lines = rows("lines").map { Line(name: str(at($0, 0)) ?? "", type: str(at($0, 1)) ?? "", desc: str(at($0, 2)) ?? "") }
        return out
    }

    // MARK: Miljö

    static func envMeta(_ data: Data) throws -> EnvMeta {
        guard let m = try json(data) as? [String: Any] else { throw DataError.format("miljo-meta.json") }
        func bands(_ k: String) -> [[Int]] { (m[k] as? [Any] ?? []).map { ($0 as? [Any] ?? []).compactMap { int($0) } } }
        return EnvMeta(leqBands: bands("leqb"), maxBands: bands("maxb"),
                       radon: (m["radon"] as? [Any] ?? []).compactMap { str($0) }, block: int(m["block"]) ?? 5000)
    }

    static func envRow(_ any: Any?) -> EnvRow {
        let r = any as? [Any] ?? []
        var e = EnvRow()
        e.leq = index(at(r, 0))
        e.lmax = index(at(r, 1))
        e.no2 = double(at(r, 2))
        e.pm10x10 = double(at(r, 3))
        e.radon = index(at(r, 4))
        e.skyfall = int(at(r, 5))
        e.flood = int(at(r, 6))
        e.foro = int(at(r, 7))
        e.flyg = int(at(r, 8))
        e.fm = int(at(r, 9))
        e.farligtGods = int(at(r, 10))
        let ids = (at(r, 11) as? [Any] ?? []).compactMap { int($0) }
        var fr: [(Int, Int)] = []
        var i = 0
        while i + 1 < ids.count { fr.append((ids[i], ids[i + 1])); i += 2 }
        e.framtid = fr.map { (id: $0.0, m: $0.1) }
        e.fastighet = str(at(r, 12))
        e.area = int(at(r, 13))
        e.leqLow = index(at(r, 14))
        e.lmaxLow = index(at(r, 15))
        if let g = at(r, 16) as? [Any], let c = int(at(g, 0)) {
            e.geo = c > 0 ? .covered(count: c, latest: str(at(g, 1)), earliest: str(at(g, 2))) : .nearest(int(at(g, 1)))
        }
        e.best = (at(r, 17) as? [Any] ?? []).compactMap { int($0) }
        let lh = (at(r, 18) as? [Any] ?? []).compactMap { int($0) }
        var j = 0
        while j + 2 < lh.count { e.lager.append((l: lh[j], o: lh[j + 1], m: lh[j + 2])); j += 3 }
        return e
    }

    static func httpsURL(_ v: Any?) -> URL? {
        str(v).flatMap { $0.isEmpty ? nil : URL(string: $0) }.flatMap { $0.scheme == "https" ? $0 : nil }
    }

    // MARK: Lager

    static func layers(_ data: Data) throws -> [Layer] {
        guard let d = try json(data) as? [String: Any] else { throw DataError.format("lager.json") }
        return (d["l"] as? [Any] ?? []).compactMap { any in
            guard let l = any as? [String: Any] else { return nil }
            func s(_ k: String) -> String { str(l[k]) ?? "" }
            let objs = (l["o"] as? [Any] ?? []).map { ($0 as? [Any] ?? []).map { str($0) ?? "" } }
            return Layer(id: s("id"), grupp: s("grupp"), titel: s("titel"), satt: s("satt"), inText: s("in"), nara: s("nara"),
                         naraIntro: s("nara_intro"), tom: s("tom"), not: s("not"), kalla: s("kalla"), objects: objs)
        }
    }

    // MARK: Framtid

    static func future(_ data: Data) throws -> FutureData {
        guard let d = try json(data) as? [String: Any] else { throw DataError.format("framtid.json") }
        let feats: [FutureFeature] = (d["f"] as? [Any] ?? []).map { any in
            let f = any as? [String: Any] ?? [:]
            let links: [(String, String)] = (f["lk"] as? [Any] ?? []).compactMap {
                guard let l = $0 as? [Any] else { return nil }
                return (str(at(l, 0)) ?? "", str(at(l, 1)) ?? "")
            }
            return FutureFeature(n: str(f["n"]) ?? "", k: str(f["k"]) ?? "", t: str(f["t"]) ?? "", r: str(f["r"]) ?? "",
                                 b: str(f["b"]) ?? "", u: str(f["u"]) ?? "", gb: str(f["gb"]) ?? "", c: str(f["c"]) ?? "",
                                 a: str(f["a"]) ?? "", links: links, geometry: geometry(f["g"]))
        }
        return FutureData(src: str(d["src"]) ?? "", url: str(d["url"]), beslut: str(d["beslut"]), features: feats)
    }

    static func geometry(_ any: Any?) -> Geometry? {
        guard let g = any as? [String: Any], let type = g["type"] as? String, let c = g["coordinates"] else { return nil }
        func pt(_ v: Any) -> [Double] { (v as? [Any] ?? []).compactMap { double($0) } }
        func line(_ v: Any) -> [[Double]] { (v as? [Any] ?? []).map(pt) }
        func poly(_ v: Any) -> [[[Double]]] { (v as? [Any] ?? []).map(line) }
        switch type {
        case "Point": return .point(pt(c))
        case "LineString": return .line(line(c))
        case "MultiLineString": return .multiLine(poly(c))
        case "Polygon": return .polygon(poly(c))
        case "MultiPolygon": return .multiPolygon((c as? [Any] ?? []).map(poly))
        default: return nil
        }
    }

    // MARK: Planarbete

    static func planWork(_ data: Data) throws -> PlanWorkData {
        guard let d = try json(data) as? [String: Any], let kol = d["kol"] as? [String] else { throw DataError.format("planarbete.json") }
        let c = Dictionary(uniqueKeysWithValues: kol.enumerated().map { ($1, $0) })
        func v(_ r: [Any], _ k: String) -> Any? { c[k].flatMap { at(r, $0) } }
        let items: [PlanWork] = (d["p"] as? [Any] ?? []).compactMap { any in
            guard let r = any as? [Any] else { return nil }
            let syn = v(r, "synpunkter") as? [Any]
            return PlanWork(namn: str(v(r, "namn")) ?? "", slag: str(v(r, "slag")) ?? "", steg: str(v(r, "steg")) ?? "",
                            fas: str(v(r, "fas")) ?? "okand", e: double(v(r, "x")) ?? 0, n: double(v(r, "y")) ?? 0,
                            lank: str(v(r, "lank")).flatMap(URL.init(string:)),
                            syn: (syn.flatMap { str(at($0, 0)) }, syn.flatMap { str(at($0, 1)) }),
                            ungefar: (int(v(r, "ungefar")) ?? 0) != 0 || (v(r, "ungefar") as? Bool ?? false))
        }
        let phases = (d["faser"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
        return PlanWorkData(updated: str(d["uppdaterad"]), phases: phases, items: items)
    }

    // MARK: Bygglov

    /// Ärenden utan läge (x och y är null) hoppas över.
    static func permits(_ data: Data) throws -> PermitData {
        guard let d = try json(data) as? [String: Any], let kol = d["kol"] as? [String] else { throw DataError.format("bygglov.json") }
        let c = Dictionary(uniqueKeysWithValues: kol.enumerated().map { ($1, $0) })
        func v(_ r: [Any], _ k: String) -> Any? { c[k].flatMap { at(r, $0) } }
        let items: [Permit] = (d["b"] as? [Any] ?? []).compactMap { any in
            guard let r = any as? [Any], let dnr = str(v(r, "dnr")), let upp = str(v(r, "upp")),
                  let e = double(v(r, "x")), let n = double(v(r, "y")) else { return nil }
            return Permit(dnr: dnr, isApplication: str(v(r, "status")) == "ansokan", atgard: str(v(r, "atgard")) ?? "",
                          fastighet: str(v(r, "fastighet")) ?? "", adress: str(v(r, "adress")) ?? "", e: e, n: n,
                          ungefar: v(r, "ungefar") as? Bool ?? false, beslut: str(v(r, "beslut")), datum: str(v(r, "datum")),
                          svar: str(v(r, "svar")), upp: upp, ner: str(v(r, "ner")))
        }
        let links = d["lankar"] as? [String: Any] ?? [:]
        func link(_ k: String) -> URL? { str(links[k]).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil } }
        return PermitData(updated: str(d["uppdaterad"]), applicationsURL: link("ansokan"), decisionsURL: link("beslut"), items: items)
    }

    // MARK: Polisens händelser

    static func police(_ data: Data) throws -> PoliceData {
        guard let d = try json(data) as? [String: Any], let kol = d["kol"] as? [String], let rows = d["h"] as? [Any] else { throw DataError.format("polis.json") }
        let c = Dictionary(uniqueKeysWithValues: kol.enumerated().map { ($1, $0) })
        func v(_ r: [Any], _ k: String) -> Any? { c[k].flatMap { at(r, $0) } }
        let items: [PoliceEvent] = rows.compactMap { any in
            guard let r = any as? [Any], let id = int(v(r, "id")), let typ = str(v(r, "typ")), let tid = str(v(r, "tid")),
                  let plats = str(v(r, "plats")), let e = double(v(r, "x")), let n = double(v(r, "y")) else { return nil }
            let url = str(v(r, "lank")).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
            return PoliceEvent(id: id, typ: typ, tid: tid, plats: plats, e: e, n: n, r: double(v(r, "r")) ?? 0, url: url)
        }
        return PoliceData(updated: str(d["uppdaterad"]), items: items, unplaced: rows.count - items.count)
    }

    // MARK: Kartrutor

    static func mapInfo(_ data: Data) throws -> MapInfo {
        guard let d = try json(data) as? [String: Any], let l = d["lager"] as? [String: Any] else { throw DataError.format("karta/lager.json") }
        let layers = l.compactMapValues { any -> MapInfo.Item? in
            guard let o = any as? [String: Any], let t = str(o["titel"]) else { return nil }
            return MapInfo.Item(title: t, text: str(o["text"]) ?? "", source: str(o["kalla"]) ?? "")
        }
        let k = (d["kommuner"] as? [String: Any] ?? [:]).mapValues { ($0 as? [Any] ?? []).compactMap { str($0) } }
        return MapInfo(layers: layers, kommuner: k)
    }

    /// Formerna i en kartruta som når in i cirkelns ruta runt (e, n).
    static func mapTile(_ data: Data, e: Double, n: Double, radius: Double = MapTile.radius) throws -> MapTile {
        guard let d = try json(data) as? [String: Any], let o = (d["o"] as? [Any])?.compactMap({ double($0) }), o.count == 2,
              let l = d["l"] as? [String: Any] else { throw DataError.format("karta") }
        var out: [TileShape] = []
        for (key, any) in l.sorted(by: { $0.key < $1.key }) {
            guard let layer = MapLayer(rawValue: key), let rows = any as? [Any] else { continue }
            for (i, row) in rows.enumerated() {
                guard let r = row as? [Any], let forms = at(r, 3) as? [Any] else { continue }
                var areas: [[[Double]]] = [], lines: [[Double]] = [], points: [[Double]] = []
                for f in forms {
                    guard let f = f as? [Any], let kind = int(at(f, 0)) else { continue }
                    let rings: [[Double]] = f.dropFirst().map { ring -> [Double] in
                        var out: [Double] = []
                        for (k, v) in (ring as? [Any] ?? []).enumerated() { out.append((double(v) ?? 0) + o[k % 2]) }
                        return out
                    }
                    guard let first = rings.first, first.count >= 2 else { continue }
                    let xs = stride(from: 0, to: first.count - 1, by: 2).map { first[$0] }
                    let ys = stride(from: 1, to: first.count, by: 2).map { first[$0] }
                    guard xs.max()! >= e - radius, xs.min()! <= e + radius, ys.max()! >= n - radius, ys.min()! <= n + radius else { continue }
                    switch kind {
                    case 0: points.append(first)
                    case 1: lines.append(first)
                    default: areas.append(rings)
                    }
                }
                if areas.isEmpty && lines.isEmpty && points.isEmpty { continue }
                out.append(TileShape(id: "t:\(key):\(i)", layer: layer, name: str(at(r, 0)) ?? "", detail: str(at(r, 1)) ?? "",
                                     link: httpsURL(at(r, 2)), areas: areas, lines: lines, points: points))
            }
        }
        return MapTile(shapes: out)
    }

    // MARK: Parkering

    static func parking(_ data: Data) throws -> ParkingData {
        guard let d = try json(data) as? [String: Any], let kol = d["kol"] as? [String], let rows = d["p"] as? [Any],
              let rules = d["regler"] as? [Any], let zones = d["z"] as? [Any] else { throw DataError.format("parkering.json") }
        let c = Dictionary(uniqueKeysWithValues: kol.enumerated().map { ($1, $0) })
        func v(_ r: [Any], _ k: String) -> Any? { c[k].flatMap { at(r, $0) } }
        func lines(_ x: Any?) -> [[Double]] { (x as? [Any] ?? []).map { ($0 as? [Any] ?? []).compactMap { double($0) } } }
        let cleaning: [ParkingData.Cleaning] = rules.map { any in
            let r = any as? [Any] ?? []
            let n = (at(r, 1) as? [Any] ?? []).compactMap { int($0) }
            let rule = n.count == 6 && (1...7).contains(n[0]) ? CleaningRule(weekday: n[0], start: n[1], end: n[2], weeks: n[3], from: n[4], to: n[5]) : nil
            return ParkingData.Cleaning(text: str(at(r, 0)) ?? "", rule: rule)
        }
        func index(_ x: Any?) -> Int? { int(x).flatMap { cleaning.indices.contains($0) ? $0 : nil } }
        let spots: [ParkingSpot] = rows.enumerated().compactMap { i, any in
            guard let r = any as? [Any], let kind = str(v(r, "typ")).flatMap(ParkingSpot.Kind.init(rawValue:)), let name = str(v(r, "namn")) else { return nil }
            return ParkingSpot(id: i, kind: kind, name: name, spaces: int(v(r, "platser")), zone: str(v(r, "zon")), cost: str(v(r, "kostnad")),
                               maxTime: str(v(r, "maxtid")), limit: str(v(r, "villkor")), cleaning: index(v(r, "stad")),
                               other: str(v(r, "ovrigt")), lines: lines(v(r, "lage")))
        }
        let z: [ParkingData.Zone] = zones.compactMap { any in
            guard let r = any as? [Any], let street = str(at(r, 0)), let i = index(at(r, 1)) else { return nil }
            return ParkingData.Zone(street: street, cleaning: i, lines: lines(at(r, 2)))
        }
        return ParkingData(updated: str(d["uppdaterad"]), cleaning: cleaning, zones: z, spots: spots)
    }
}

enum DataError: LocalizedError {
    case format(String)
    case http(String, Int)

    var errorDescription: String? {
        switch self {
        case .format(let f): return "Filen \(f) har ett okänt format."
        case .http(let f, let code): return "Filen \(f) kunde inte hämtas (\(code))."
        }
    }
}
