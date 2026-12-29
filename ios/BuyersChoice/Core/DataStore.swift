import Foundation
import Observation
import CoreLocation

enum AppConfig {
    /// Var appen hämtar de förberäknade JSON-filerna. Sätts med BCDataURL i project.yml,
    /// så att datan kan flyttas till en annan värd utan kodändring.
    static let dataBase: URL = (debugData ?? Bundle.main.object(forInfoDictionaryKey: "BCDataURL") as? String)
        .flatMap { URL(string: $0) }
        .flatMap { $0.scheme == "https" ? $0 : nil }
        ?? URL(string: "https://n00rp.github.io/buyers-choice/")!
    static let portal = URL(string: "https://n00rp.github.io/buyers-choice/")!

    /// Skärmbildsskriptet i molnbygget kan läsa datan från grenen som byggs: -uiData <url>.
    /// Bara i testbyggen, aldrig i TestFlight eller App Store.
    private static var debugData: String? {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "uiData")
        #else
        return nil
        #endif
    }
}

/// Hämtar filer från portalen. Svaren sparas i URLCache, så appen fungerar utan nät när filerna har hämtats en gång.
actor Remote {
    static let shared = Remote()

    private let session: URLSession
    private var inflight: [String: Task<Data, Error>] = [:]

    init() {
        let cache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 300 << 20, directory: nil)
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = cache
        cfg.requestCachePolicy = .useProtocolCachePolicy
        cfg.timeoutIntervalForRequest = 20
        session = URLSession(configuration: cfg)
    }

    func data(_ path: String) async throws -> Data {
        if let t = inflight[path] { return try await t.value }
        let session = self.session
        let t = Task<Data, Error> {
            let url = AppConfig.dataBase.appendingPathComponent(path)
            do {
                let (d, resp) = try await session.data(from: url)
                if let h = resp as? HTTPURLResponse, h.statusCode != 200 { throw DataError.http(path, h.statusCode) }
                return d
            } catch {
                // Utan nät: använd senast hämtade version om den finns.
                var req = URLRequest(url: url)
                req.cachePolicy = .returnCacheDataDontLoad
                if let cached = session.configuration.urlCache?.cachedResponse(for: req) { return cached.data }
                throw error
            }
        }
        inflight[path] = t
        defer { inflight[path] = nil }
        return try await t.value
    }
}

@MainActor
@Observable
final class DataStore {
    enum State: Equatable { case idle, loading, ready, failed(String) }

    var state: State = .idle
    private(set) var streets: [Street] = []
    private(set) var streetMap: [String: [Int]] = [:]
    /// Laddade kommuner, på samma plats som i `Kommun.all`. nil för en kommun som inte är laddad än.
    private(set) var kommuner: [Parse.KommunData?] = []
    /// Ändras när en kommun har laddats, så att sökningen räknas om.
    private(set) var generation = 0

    @ObservationIgnored private var envMetaCache: [Int: EnvMeta] = [:]
    @ObservationIgnored private var shardCache: [String: [Any]] = [:]
    @ObservationIgnored private var futureCache: [Int: FutureData] = [:]
    @ObservationIgnored private var layerCache: [Int: [Layer]] = [:]
    @ObservationIgnored private var planWorkCache: PlanWorkData?
    @ObservationIgnored private var permitCache: PermitData?
    @ObservationIgnored private var policeCache: PoliceData?
    @ObservationIgnored private var parkingCache: ParkingData?
    @ObservationIgnored private var mapInfoCache: MapInfo?
    @ObservationIgnored private var komTasks: [Int: Task<Void, Error>] = [:]
    @ObservationIgnored private var sokCache: [String: [LazyStreet]] = [:]

    var isReady: Bool { state == .ready }
    var totalCount: Int { kommuner.compactMap { $0?.count }.reduce(0, +) }

    /// Namnen på kommunerna i portalen, t.ex. "Göteborg, Partille, Gävle och Helsingborg".
    var kommunList: String {
        let n = Kommun.all.map(\.namn)
        return n.count <= 1 ? (n.first ?? "") : n.dropLast().joined(separator: ", ") + " och " + n.last!
    }

    func load() async {
        if state == .ready || state == .loading { return }
        state = .loading
        do {
            // Kommuner som laddas vid sökning. Saknas listan fungerar Göteborg och Partille ändå.
            if let d = try? await Remote.shared.data("k/kommuner.json"), let list = try? Parse.json(d) as? [Any] {
                for case let e as [String: Any] in list {
                    if let k = Kommun.fromJSON(e), !Kommun.all.contains(where: { $0.id == k.id }) { Kommun.all.append(k) }
                }
            }
            kommuner = Array(repeating: nil, count: Kommun.all.count)
            let eager = Kommun.all.indices.filter { !Kommun.all[$0].lazy }
            var files: [(Data, Data, Data)] = []
            for km in eager {
                // Hämtas i tur och ordning, se kommentaren i ReportModel.load.
                let K = Kommun.all[km]
                let a = try await Remote.shared.data(K.dir + "adresser.json")
                let p = try await Remote.shared.data(K.dir + "planer.json")
                let sv = try await Remote.shared.data(K.dir + "service.json")
                files.append((a, p, sv))
            }
            var base = 0
            for (j, km) in eager.enumerated() {
                let f = files[j]
                let sb = streets.count
                let parsed = try await Task.detached(priority: .userInitiated) {
                    try Parse.kommun(km: km, base: base, streetBase: sb, adresser: f.0, planer: f.1, service: f.2)
                }.value
                add(km, parsed)
                base += parsed.data.count
            }
            state = .ready
            Log.write("Data klar: \(totalCount) adresser, \(Kommun.all.count) kommuner")
        } catch {
            Log.write("Data misslyckades: \(error)")
            state = .failed("Adresserna kunde inte hämtas. Kontrollera att du är ansluten till internet och försök igen.")
        }
    }

    private func add(_ km: Int, _ parsed: Parse.KommunParsed) {
        streets.append(contentsOf: parsed.streets)
        for (i, st) in parsed.streets.enumerated() {
            streetMap[st.folded.replacingOccurrences(of: " ", with: ""), default: []].append(parsed.streets.isEmpty ? 0 : streets.count - parsed.streets.count + i)
        }
        kommuner[km] = parsed.data
        generation += 1
    }

    func isLoaded(_ km: Int) -> Bool { kommuner.indices.contains(km) && kommuner[km] != nil }

    /// Laddar en kommun som listas i k/kommuner.json.
    func loadKommun(_ km: Int) async throws {
        guard Kommun.all.indices.contains(km), kommuner.indices.contains(km), kommuner[km] == nil else { return }
        if let t = komTasks[km] { return try await t.value }
        let K = Kommun.all[km]
        let t = Task<Void, Error> { @MainActor in
            let a = try await Remote.shared.data(K.dir + "adresser.json")
            let p = try await Remote.shared.data(K.dir + "planer.json")
            let sv = try await Remote.shared.data(K.dir + "service.json")
            guard self.kommuner[km] == nil else { return }
            let sb = self.streets.count
            let base = K.fixedBase ?? 0
            let parsed = try await Task.detached(priority: .userInitiated) {
                try Parse.kommun(km: km, base: base, streetBase: sb, adresser: a, planer: p, service: sv)
            }.value
            // Gatunumren räknades från sb. Om en annan kommun hann före läses filerna om.
            if self.streets.count != sb {
                let again = try Parse.kommun(km: km, base: base, streetBase: self.streets.count, adresser: a, planer: p, service: sv)
                self.add(km, again)
            } else {
                self.add(km, parsed)
            }
            Log.write("Kommun laddad: \(K.namn), \(parsed.data.count) adresser")
        }
        komTasks[km] = t
        do { try await t.value } catch { komTasks[km] = nil; throw error }
    }

    /// Laddar kommunen som adressnumret hör till, om den inte är laddad.
    func ensure(id: Int) async {
        guard address(id: id) == nil,
              let km = Kommun.all.indices.first(where: { Kommun.all[$0].lazy && id >= (Kommun.all[$0].fixedBase ?? .max) && id < (Kommun.all[$0].fixedBase ?? 0) + 200_000 })
        else { return }
        try? await loadKommun(km)
    }

    /// Laddar kommunerna för sparade adresser ("Gävle:Drottninggatan 2").
    func ensure(keys: [String]) async {
        for key in keys {
            guard let colon = key.firstIndex(of: ":"), let km = Kommun.all.firstIndex(where: { $0.namn == String(key[..<colon]) }),
                  Kommun.all[km].lazy, kommuner.indices.contains(km), kommuner[km] == nil else { continue }
            try? await loadKommun(km)
        }
    }

    func retry() async {
        state = .idle
        await load()
    }

    // MARK: Uppslag

    func kommun(_ a: Address) -> Kommun { Kommun.all[a.kommun] }
    func street(_ a: Address) -> Street { streets[a.street] }
    func data(_ a: Address) -> Parse.KommunData { kommuner[a.kommun]! }
    func service(_ a: Address) -> Service { data(a).service }

    func address(id: Int) -> Address? {
        for case let K? in kommuner where id >= K.base && id < K.base + K.count { return K.addresses[id - K.base] }
        return nil
    }

    /// Som address(key:), men laddar kommunen först om den inte är laddad (t.ex. "Borås:Brodalsgatan 17E").
    func addressLoading(key: String) async -> Address? {
        if let a = address(key: key) { return a }
        guard let colon = key.firstIndex(of: ":"), let i = Kommun.all.firstIndex(where: { $0.namn == String(key[..<colon]) }) else { return nil }
        try? await loadKommun(i)
        return address(key: key)
    }

    func address(key: String) -> Address? {
        var km = 0
        var label = key
        if let colon = key.firstIndex(of: ":"), let i = Kommun.all.firstIndex(where: { $0.namn == String(key[..<colon]) }) {
            km = i
            label = String(key[key.index(after: colon)...])
        }
        guard kommuner.indices.contains(km), let K = kommuner[km] else { return nil }
        return K.addresses.first { $0.label == label }
    }

    func search(_ q: String) -> [SearchHit] {
        AddressSearch.search(q, streets: streets, address: { self.address(id: $0) })
    }

    /// Gator i kommuner som inte är laddade än, ur sökindexet k/sok/<två bokstäver>.json.
    func lazyStreets(_ q: String) async -> (streets: [LazyStreet], number: Bool) {
        guard Kommun.all.indices.contains(where: { Kommun.all[$0].lazy && (kommuner.indices.contains($0) ? kommuner[$0] == nil : true) }),
              let parts = AddressSearch.split(q), parts.0.count >= 2 else { return ([], false) }
        let (sq, nq) = parts
        let key = String(sq.prefix(2))
        guard key.range(of: "^[a-z0-9]{2}$", options: .regularExpression) != nil else { return ([], false) }
        let rows: [LazyStreet]
        if let c = sokCache[key] { rows = c } else {
            let d = try? await Remote.shared.data("k/sok/\(key).json")
            let list = d.flatMap { try? Parse.json($0) as? [Any] } ?? []
            rows = list.compactMap { any -> LazyStreet? in
                guard let r = any as? [Any], let name = Parse.str(Parse.at(r, 0)), let id = Parse.str(Parse.at(r, 1)),
                      let km = Kommun.all.firstIndex(where: { $0.id == id }) else { return nil }
                return LazyStreet(name: name, folded: Txt.fold(name), kommun: km, postort: Parse.str(Parse.at(r, 2)) ?? Kommun.all[km].namn,
                                  count: Parse.int(Parse.at(r, 3)) ?? 0)
            }
            sokCache[key] = rows
        }
        let hits = rows.filter { st in
            guard kommuner.indices.contains(st.kommun), kommuner[st.kommun] == nil, let r = st.folded.range(of: sq) else { return false }
            return r.lowerBound == st.folded.startIndex || st.folded[st.folded.index(before: r.lowerBound)] == " "
        }
        return (hits.sorted { ($0.folded == sq ? 0 : 1, $0.folded.count, $0.folded) < ($1.folded == sq ? 0 : 1, $1.folded.count, $1.folded) }
                    .map { var x = $0; x.exact = $0.folded == sq; return x }, !nq.isEmpty)
    }

    func plans(for a: Address) -> [PlanInfo] {
        let K = data(a)
        return a.plans.compactMap { i -> PlanInfo? in
            guard K.plans.indices.contains(i) else { return nil }
            let r = K.plans[i]
            let t = PlanInfo.types[r.typ] ?? (.plan, "")
            let url = r.url.isEmpty ? nil : URL(string: r.url.hasPrefix("http") ? r.url : K.pfx + r.url)
            return PlanInfo(bet: r.bet, typ: r.typ, name: Txt.prettyName(r.name),
                            url: url.flatMap { $0.scheme == "https" ? $0 : nil },
                            besk: URL(string: r.besk).flatMap { $0.scheme == "https" ? $0 : nil },
                            lagaKraft: r.lk, group: t.0, about: t.1)
        }
        .sorted { $0.group.rawValue < $1.group.rawValue }
    }

    func nearby(_ places: [Place], to a: Address, limit: Int, within: Int? = nil, where f: ((Place) -> Bool)? = nil) -> [Nearby] {
        var out = places.lazy.filter { f?($0) ?? true }.map { Nearby(place: $0, m: Int(hypot($0.e - a.e, $0.n - a.n).rounded())) }
            .filter { within == nil || $0.m <= within! }
            .sorted { $0.m < $1.m }
        if out.count > limit { out = Array(out.prefix(limit)) }
        return out
    }

    /// Närmaste adress till en punkt, för "Adressen här". Bara i laddade kommuner.
    func nearestAddress(_ c: CLLocationCoordinate2D, maxMeters: Double = 300) -> Address? {
        var best: Address?
        var bestD = maxMeters * maxMeters
        for case let K? in kommuner {
            guard let first = K.addresses.first else { continue }
            let p = Sweref.fromWGS84(c, crs: Kommun.all[first.kommun].crs)
            for a in K.addresses {
                let dx = a.e - p.e, dy = a.n - p.n
                let d = dx * dx + dy * dy
                if d < bestD { bestD = d; best = a }
            }
        }
        return best
    }

    /// Planbestämmelser som täcker adresspunkten (NGP-kommuner).
    func bestammelser(_ a: Address, row: EnvRow?) -> [Bestammelse] {
        guard let row else { return [] }
        let b = data(a).best
        return row.best.compactMap { b.indices.contains($0) ? b[$0] : nil }
    }

    // MARK: Data per adress

    func env(for a: Address) async throws -> (EnvMeta, EnvRow) {
        let K = Kommun.all[a.kommun]
        let meta: EnvMeta
        if let m = envMetaCache[a.kommun] { meta = m } else {
            meta = try Parse.envMeta(try await Remote.shared.data(K.dir + "miljo-meta.json"))
            envMetaCache[a.kommun] = meta
        }
        let path = K.dir + "m/\(a.local / meta.block).json"
        let rows: [Any]
        if let r = shardCache[path] { rows = r } else {
            let d = try await Remote.shared.data(path)
            rows = try await Task.detached { try Parse.json(d) as? [Any] ?? [] }.value
            if shardCache.count > 6 { shardCache.removeAll() }
            shardCache[path] = rows
        }
        let i = a.local % meta.block
        return (meta, Parse.envRow(i < rows.count ? rows[i] : nil))
    }

    func future(for a: Address) async throws -> FutureData {
        if let f = futureCache[a.kommun] { return f }
        let d = try await Remote.shared.data(Kommun.all[a.kommun].dir + "framtid.json")
        let f = try await Task.detached { try Parse.future(d) }.value
        futureCache[a.kommun] = f
        return f
    }

    /// Laddar de kommuner vars område täcker positionen, så att närmaste adress går att hitta även där
    /// användaren inte har sökt. `loading` får kommunens namn innan den laddas.
    func loadKommuner(at c: CLLocationCoordinate2D, marginal: Double = 300, loading: @MainActor (String) -> Void = { _ in }) async throws {
        for km in Kommun.all.indices where kommuner.indices.contains(km) && kommuner[km] == nil {
            let K = Kommun.all[km]
            let p = Sweref.fromWGS84(c, crs: K.crs)
            guard K.rymmer(e: p.e, n: p.n, marginal: marginal) else { continue }
            loading(K.namn)
            try await loadKommun(km)
        }
    }

    /// Kommunens lager.json, om kommunen har en. Saknas filen blir listan tom.
    func layers(for a: Address) async -> [Layer] {
        if let l = layerCache[a.kommun] { return l }
        let K = Kommun.all[a.kommun]
        guard let d = try? await Remote.shared.data(K.dir + "lager.json"),
              let l = try? await Task.detached(operation: { try Parse.layers(d) }).value else { return [] }
        layerCache[a.kommun] = l
        return l
    }

    /// Vilka kartlager som finns, med texter och källor.
    func mapInfo() async -> MapInfo? {
        if let i = mapInfoCache { return i }
        guard let d = try? await Remote.shared.data("karta/lager.json"), let i = try? Parse.mapInfo(d) else { return nil }
        mapInfoCache = i
        return i
    }

    /// Buller, översvämning med mera runt adressen. Ger nil om rutan inte kunde hämtas.
    func mapTile(for a: Address) async -> MapTile? {
        let path = MapTile.path(kommun(a), e: a.e, n: a.n), e = a.e, n = a.n
        guard let d = try? await Remote.shared.data(path) else { return nil }
        return try? await Task.detached(operation: { try Parse.mapTile(d, e: e, n: n) }).value
    }

    func planWork() async -> PlanWorkData? {
        if let p = planWorkCache { return p }
        guard let d = try? await Remote.shared.data("bevakning/planarbete.json"), let p = try? Parse.planWork(d) else { return nil }
        planWorkCache = p
        return p
    }

    /// Bygglov ur Göteborgs Stads anslagstavla.
    func permits() async -> PermitData? {
        if let p = permitCache { return p }
        guard let d = try? await Remote.shared.data("bevakning/bygglov.json"), let p = try? Parse.permits(d) else { return nil }
        permitCache = p
        return p
    }

    /// Polisens händelser i Göteborg.
    func police() async -> PoliceData? {
        if let p = policeCache { return p }
        guard let d = try? await Remote.shared.data("bevakning/polis.json"), let p = try? Parse.police(d) else { return nil }
        policeCache = p
        return p
    }

    /// Parkeringar och städtider i Göteborg.
    func parking() async -> ParkingData? {
        if let p = parkingCache { return p }
        guard let d = try? await Remote.shared.data("bevakning/parkering.json"),
              let p = try? await Task.detached(operation: { try Parse.parking(d) }).value else { return nil }
        parkingCache = p
        return p
    }
}

/// En gata i en kommun som inte är laddad än.
struct LazyStreet: Hashable, Identifiable {
    let name: String
    let folded: String
    let kommun: Int
    let postort: String
    let count: Int
    var exact = false
    var id: String { "\(kommun)-\(name)" }
}

/// Loggrader till stderr. Molnbyggets skärmbildsskript sparar dem bredvid skärmbilderna.
enum Log {
    static func write(_ s: String) {
        FileHandle.standardError.write(Data(("[BC] " + s + "\n").utf8))
    }
}
