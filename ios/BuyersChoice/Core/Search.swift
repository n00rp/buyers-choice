import Foundation

enum SearchHit: Hashable, Identifiable {
    case address(Int)
    case street(Int)
    var id: String {
        switch self {
        case .address(let i): return "a\(i)"
        case .street(let i): return "s\(i)"
        }
    }
}

/// Samma sökning som portalen: gatunamn från ordets början och valfritt nummer.
enum AddressSearch {
    private static let pattern = try! NSRegularExpression(pattern: #"^(.*?[a-z])\s*(\d+\s?[a-z]?)?$"#)

    /// Delar frågan i gatudel och nummer, t.ex. "drottninggatan 2b" -> ("drottninggatan", "2b").
    static func split(_ q: String) -> (String, String)? {
        let f = Txt.fold(q)
        guard f.count >= 2 else { return nil }
        let ns = f as NSString
        guard let m = pattern.firstMatch(in: f, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let sq = ns.substring(with: m.range(at: 1))
        let nq = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2)).replacingOccurrences(of: " ", with: "")
        return (sq, nq)
    }

    static func search(_ q: String, streets: [Street], address: (Int) -> Address?, limit: Int = 8) -> [SearchHit] {
        guard let parts = split(q) else { return [] }
        let (sq, nq) = parts

        var hits: [(Int, Int)] = []   // (rang, gata)
        for (i, st) in streets.enumerated() {
            guard let r = st.folded.range(of: sq) else { continue }
            if r.lowerBound == st.folded.startIndex {
                hits.append((0, i))
            } else if st.folded[st.folded.index(before: r.lowerBound)] == " " || st.folded.contains(" " + sq) {
                hits.append((1, i))
            }
        }
        hits.sort { x, y in
            let a = streets[x.1], b = streets[y.1]
            if x.0 != y.0 { return x.0 < y.0 }
            if a.folded.count != b.folded.count { return a.folded.count < b.folded.count }
            return a.folded < b.folded
        }

        var out: [SearchHit] = []
        if nq.isEmpty, hits.count > 1, streets[hits[0].1].folded != sq {
            for (_, si) in hits.prefix(limit) {
                let st = streets[si]
                out.append(st.count == 1 ? .address(st.first) : .street(si))
            }
            return out
        }
        // Exakt nummer först, sedan nummer som börjar likadant ("2" ger 2, 2A, 20 ...).
        for exact in nq.isEmpty ? [false] : [true, false] {
            for (_, si) in hits {
                let st = streets[si]
                for k in st.first..<(st.first + st.count) where out.count < limit {
                    guard let a = address(k) else { continue }
                    if !nq.isEmpty {
                        let nr = a.nr.lowercased()
                        if exact ? nr != nq : (nr == nq || !nr.hasPrefix(nq)) { continue }
                    }
                    out.append(.address(k))
                }
                if out.count >= limit { break }
            }
        }
        return out
    }
}

/// Annonslänkar till Hemnet och Booli. Inget hämtas från annonsen, länken öppnas hos annonsören.
struct AdLink: Equatable {
    let url: URL
    let site: String

    static func parse(_ raw: String) -> AdLink? {
        var v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.hasPrefix("www.") { v = "https://" + v }
        guard let u = URL(string: v), u.scheme == "https", let host = u.host?.lowercased() else { return nil }
        let h = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        switch h {
        case "hemnet.se": return AdLink(url: u, site: "Hemnet")
        case "booli.se": return AdLink(url: u, site: "Booli")
        default: return nil
        }
    }

    static func looksLikeURL(_ v: String) -> Bool {
        v.range(of: #"^\s*(https?://|www\.)|\b(hemnet|booli)\.se\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static let knownBooli = ["3188597": "Vildkaprifolen 5"]

    /// Kommunen i en Hemnet-länk, t.ex. "goteborg" i "...-goteborgs-kommun-...", som plats i `namn`.
    /// `named` är sant om länken har ordet kommun, även när kommunen inte finns i appen.
    static func kommun(in t: [String], namn: [String]) -> (index: Int?, named: Bool) {
        guard let k = t.lastIndex(of: "kommun"), k > 0 else { return (nil, false) }
        for (i, n) in namn.enumerated() {
            let ord = Txt.fold(n).split(separator: " ").map(String.init)
            guard let sist = ord.last, ord.count <= k else { continue }
            let del = Array(t[(k - ord.count)..<k])
            // "goteborg-kommun" eller med genitiv-s: "goteborgs-kommun"
            if del.dropLast() == ord.dropLast(), del.last == sist || del.last == sist + "s" { return (i, true) }
        }
        return (nil, true)
    }

    private var tokens: [String] {
        (url.path.split(separator: "/").last.map(String.init) ?? "").lowercased().split(separator: "-").map(String.init)
    }

    /// Som `address(in:)`, men laddar först kommunen som länken nämner. `loading` får kommunens namn innan den laddas.
    @MainActor func addressLoading(in store: DataStore, loading: @MainActor (String) -> Void) async throws -> Address? {
        if site == "Hemnet", let km = AdLink.kommun(in: tokens, namn: Kommun.all.map(\.namn)).index, !store.isLoaded(km) {
            loading(Kommun.all[km].namn)
            try await store.loadKommun(km)
        }
        return address(in: store)
    }

    /// Försöker läsa adressen ur länkens sista del, t.ex. "villa-5rum-torslanda-goteborg-kommun-vildkaprifolen-5-12345".
    @MainActor func address(in store: DataStore) -> Address? {
        if site == "Booli" {
            guard let r = url.path.range(of: #"\d{5,}"#, options: .regularExpression), let label = AdLink.knownBooli[String(url.path[r])] else { return nil }
            return store.address(key: label)
        }
        let t = tokens
        guard t.count >= 3 else { return nil }
        // Nämner länken en kommun som inte finns i appen ska en gata med samma namn någon annanstans inte väljas.
        let kom = AdLink.kommun(in: t, namn: Kommun.all.map(\.namn))
        if kom.named, kom.index == nil { return nil }
        var i = t.count - 2
        while i >= 1 {
            defer { i -= 1 }
            guard t[i].range(of: #"^\d+[a-z]?$"#, options: .regularExpression) != nil else { continue }
            var L = min(4, i)
            while L >= 1 {
                defer { L -= 1 }
                let key = Txt.fold(t[(i - L)..<i].joined(separator: " ")).replacingOccurrences(of: " ", with: "")
                guard let alla = store.streetMap[key] else { continue }
                let sis = kom.index.map { km in alla.filter { store.streets[$0].kommun == km } } ?? alla
                if sis.isEmpty { continue }
                let rest = t[(i + 1)...].joined(separator: " ") + " " + t[0..<(i - L)].joined(separator: " ")
                let hit = sis.filter { si in
                    let st = store.streets[si]
                    return rest.contains(Txt.fold(Kommun.all[st.kommun].namn)) || rest.contains(Txt.fold(st.postort))
                }
                for si in (hit.isEmpty ? sis : hit) {
                    let st = store.streets[si]
                    for k in st.first..<(st.first + st.count) {
                        if let a = store.address(id: k), a.nr == t[i] { return a }
                    }
                }
            }
        }
        return nil
    }
}
