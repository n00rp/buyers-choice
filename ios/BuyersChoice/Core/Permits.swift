import Foundation

/// Ett ärende om bygglov ur bevakning/bygglov.json, som byggs av scripts/bevakning/bygglov.py
/// från Göteborgs Stads digitala anslagstavla.
struct Permit: Identifiable {
    var id: String { dnr }
    let dnr: String
    /// Ansökan där grannar får lämna synpunkter. Annars är det ett beslut.
    let isApplication: Bool
    let atgard: String
    let fastighet: String
    let adress: String
    let e: Double
    let n: Double
    /// Läget är mitten av en stor fastighet.
    let ungefar: Bool
    /// Beslutet som staden skriver det, t.ex. "Bygglov med startbesked, bifall".
    let beslut: String?
    let datum: String?
    let svar: String?
    let upp: String
    let ner: String?
}

struct PermitData {
    let updated: String?
    let applicationsURL: URL?
    let decisionsURL: URL?
    let items: [Permit]

    /// Äldsta anslaget, så att det går att säga hur långt tillbaka uppgifterna räcker.
    var since: String? { items.map(\.upp).min() }
}

/// Bygglov nära en adress.
struct PermitItem: Identifiable {
    static let radius = 500

    let permit: Permit
    let m: Int
    /// Ärendet gäller samma fastighet som adressen.
    let sameProperty: Bool
    var id: String { permit.id }

    /// Närmast först, med ärenden på den egna fastigheten överst.
    static func near(_ a: Address, fastighet: String?, data: PermitData?) -> [PermitItem] {
        guard let data else { return [] }
        let own = fastighet?.uppercased()
        return data.items.compactMap { p -> PermitItem? in
            let m = Int(hypot(p.e - a.e, p.n - a.n).rounded())
            let same = own != nil && p.fastighet.uppercased() == own
            return same || m <= radius ? PermitItem(permit: p, m: m, sameProperty: same) : nil
        }
        .sorted { ($0.sameProperty ? 0 : 1, $0.m) < ($1.sameProperty ? 0 : 1, $1.m) }
    }

    var place: String { permit.adress.isEmpty ? permit.fastighet : permit.adress }

    var distanceText: String { sameProperty ? "På fastigheten" : (permit.ungefar ? "ca " : "") + Txt.dist(m) }

    var status: String {
        if permit.isApplication { return "Ansökan" }
        let b = (permit.beslut ?? "").lowercased()
        return ["bifall", "bevilja", "tillåt"].contains { b.contains($0) } ? "Beviljat" : "Beslut"
    }

    /// Datum som "17 december 2026" av "2026-12-17".
    static func date(_ iso: String?) -> String? {
        Txt.ymd(iso?.replacingOccurrences(of: "-", with: "")).map { Txt.date($0, year: true) }
    }

    /// "Beviljat 17 december 2026" eller "Ansökan, anslagen 28 december 2026".
    var statusText: String {
        if !permit.isApplication, let d = PermitItem.date(permit.datum) { return "\(status) \(d)" }
        return PermitItem.date(permit.upp).map { "\(status), anslagen \($0)" } ?? status
    }

    /// Sista dag för synpunkter, om den inte har passerat.
    func openUntil(today: Date = Date()) -> String? {
        guard permit.isApplication, let d = Txt.ymd(permit.svar?.replacingOccurrences(of: "-", with: "")),
              Calendar(identifier: .gregorian).startOfDay(for: today) <= d else { return nil }
        return Txt.date(d, year: true)
    }

    /// Sista dag för grannar att överklaga ett beviljat lov, om den inte har passerat. Staden anger fyra veckor från
    /// att beslutet har anslagits.
    func appealUntil(today: Date = Date()) -> String? {
        let cal = Calendar(identifier: .gregorian)
        guard status == "Beviljat", let posted = Txt.ymd(permit.upp.replacingOccurrences(of: "-", with: "")),
              let last = cal.date(byAdding: .day, value: 28, to: posted), cal.startOfDay(for: today) <= last else { return nil }
        return Txt.date(last, year: true)
    }

    /// Stadens sida om hur man överklagar.
    static let appealURL = URL(string: "https://goteborg.se/wps/portal/start/bygga-bo-och-leva-hallbart/bygga-riva-och-forandra/att-ta-del-av-beslut-och-overklaga-beslut")!

    /// Anslaget sitter fortfarande uppe hos staden, så länken dit leder rätt.
    func isPosted(today: Date = Date()) -> Bool {
        guard let d = Txt.ymd(permit.ner?.replacingOccurrences(of: "-", with: "")) else { return false }
        return Calendar(identifier: .gregorian).startOfDay(for: today) < d
    }

    /// Fråga till visningen om det närmaste ärendet, på fastigheten eller högst 100 meter bort.
    static func question(_ items: [PermitItem]) -> Question? {
        guard let x = items.first, x.sameProperty || x.m <= 100 else { return nil }
        return Question(id: "lov-" + x.id,
                        text: x.sameProperty ? "Vad innebär bygglovsärendet på fastigheten, och när ska det byggas?" : "Vet säljaren något om bygglovsärendet vid \(x.place)?",
                        detail: "\(x.permit.atgard). \(x.statusText)\(x.sameProperty ? "" : ", \(x.distanceText) bort").")
    }
}
