import Foundation

/// Nyckeltalen som varje bostadsrättsförening redovisar i förvaltningsberättelsen (BFNAR 2023:1),
/// i den ordning appen visar dem.
enum BrfKey: String, CaseIterable, Codable, Identifiable {
    case skuldbr, avg, spar, ranta, skuld, energi, andel
    var id: String { rawValue }

    /// De fyra som visas först.
    static let first: [BrfKey] = [.skuldbr, .avg, .spar, .ranta]
    static let more: [BrfKey] = [.skuld, .energi, .andel]

    var title: String {
        switch self {
        case .skuldbr: return "Skuld per kvm bostadsrätt"
        case .avg: return "Årsavgift per kvm"
        case .spar: return "Sparande per kvm"
        case .ranta: return "Räntekänslighet"
        case .skuld: return "Skuld per kvm, all yta"
        case .energi: return "Energikostnad per kvm"
        case .andel: return "Årsavgifternas andel av intäkterna"
        }
    }

    var isPercent: Bool { self == .ranta || self == .andel }
    var unit: String { isPercent ? "%" : "kr" }

    /// Vad talet betyder för den som köper. Neutralt, utan att värdera nivån.
    var explanation: String {
        switch self {
        case .skuldbr: return "Föreningens lån fördelade på bostadsrätternas yta. Som medlem är du med och betalar räntor och amortering på lånen genom avgiften."
        case .avg: return "Vad medlemmarna i snitt betalar till föreningen per kvm och år."
        case .spar: return "Vad föreningen får över per kvm och år när driften och räntorna är betalda. Det ska räcka till framtida underhåll och amortering."
        case .ranta: return "Så många procent kan årsavgifterna behöva höjas om räntan på föreningens lån stiger med 1 procentenhet."
        case .skuld: return "Samma lån fördelade på all yta, även hyresrätter och lokaler."
        case .energi: return "Föreningens kostnad för värme, el och vatten per kvm och år."
        case .andel: return "Hur stor del av föreningens intäkter som kommer från medlemmarnas avgifter. Resten är till exempel hyror från lokaler och hyresrätter."
        }
    }

    /// Värden utanför spannet är troligen felavlästa och lämnas tomma.
    var range: ClosedRange<Double> {
        switch self {
        case .avg: return 50...5000
        case .skuld, .skuldbr: return 0...100_000
        case .spar: return -3000...5000
        case .ranta: return 0...100
        case .energi: return 5...2000
        case .andel: return 1...110
        }
    }

    func format(_ v: Double) -> String { BrfReport.number(v) + (isPercent ? " %" : " kr") }
}

/// Uppgifter ur en årsredovisning, avlästa eller ifyllda av användaren. Sparas bara i telefonen.
struct BrfReport: Codable, Equatable {
    enum Mark: String, Codable, CaseIterable, Identifiable {
        case ager, tomtratt
        var id: String { rawValue }
        var title: String { self == .ager ? "Föreningen äger marken" : "Tomträtt" }
    }

    /// En mening ur rapporten, ordagrant, med sidnummer.
    struct Quote: Codable, Equatable, Identifiable {
        enum Topic: String, Codable, CaseIterable {
            case mark, avgift, stammar, lan, underhall
            var title: String {
                switch self {
                case .mark: return "Marken"
                case .avgift: return "Avgiften"
                case .stammar: return "Stammar och rör"
                case .lan: return "Lånen"
                case .underhall: return "Underhåll"
                }
            }
        }
        var topic: Topic
        var text: String
        var page: Int
        var id: String { "\(topic.rawValue)-\(page)-\(text)" }
    }

    var namn = ""
    /// Räkenskapsår, senaste först. nil om året inte gick att läsa.
    var years: [Int?] = []
    /// Värden per nyckeltal, i samma ordning som `years`. nil där värdet saknas.
    var values: [String: [Double?]] = [:]
    /// Sidan där nyckeltalet stod.
    var pages: [String: Int] = [:]
    var mark: Mark?
    var quotes: [Quote] = []
    /// Lägenhetens boarea och månadsavgift, som användaren fyller i.
    var kvm: Double?
    var man: Double?
    /// Sant om uppgifterna lästes av ur en fil eller bild.
    var scanned = false

    subscript(_ k: BrfKey) -> [Double?] { values[k.rawValue] ?? [] }

    var foundKeys: [BrfKey] { BrfKey.allCases.filter { self[$0].contains { $0 != nil } } }
    var isEmpty: Bool { foundKeys.isEmpty }

    /// Senaste ifyllda värdet och året det gäller.
    func latest(_ k: BrfKey) -> (value: Double, year: Int?)? {
        for (i, v) in self[k].enumerated() { if let v { return (v, years.indices.contains(i) ? years[i] : nil) } }
        return nil
    }

    /// Äldsta ifyllda värdet, om det finns fler än ett.
    func oldest(_ k: BrfKey) -> (value: Double, year: Int?)? {
        let filled = self[k].enumerated().filter { $0.element != nil }
        guard filled.count > 1, let l = filled.last, let v = l.element else { return nil }
        return (v, years.indices.contains(l.offset) ? years[l.offset] : nil)
    }

    // MARK: Lägenheten

    struct Calc: Equatable, Identifiable {
        let id: String
        let value: String
        let text: String
    }

    /// Vad nyckeltalen betyder för lägenheten, utifrån boarea och månadsavgift.
    var calculations: [Calc] {
        var out: [Calc] = []
        let kr = BrfReport.number
        if let kvm, kvm > 0, let s = latest(.skuldbr) ?? latest(.skuld) {
            out.append(Calc(id: "lan", value: "\(kr((kvm * s.value / 1000).rounded() * 1000)) kr", text: "Lägenhetens ungefärliga del av föreningens lån, \(kr(s.value)) kr per kvm gånger \(kr(kvm)) kvm"))
        }
        if let kvm, kvm > 0, let man, man > 0 {
            out.append(Calc(id: "kvm", value: "\(kr((man * 12 / kvm).rounded())) kr",
                            text: "Lägenhetens avgift per kvm och år" + (latest(.avg).map { ". Snittet i föreningen är \(kr($0.value)) kr" } ?? "")))
        }
        if let man, man > 0, let r = latest(.ranta) {
            for p in [1.0, 2.0] {
                out.append(Calc(id: "ranta\(Int(p))", value: "+\(kr((man * r.value * p / 100).rounded())) kr",
                                text: "Mer i månaden om räntan på föreningens lån stiger \(p == 1 ? "1 procentenhet" : "2 procentenheter") och hela ökningen läggs på avgiften"))
            }
        }
        return out
    }

    // MARK: Text

    /// "3 566", "5,85" eller "−12".
    static func number(_ v: Double) -> String {
        let a = (abs(v) * 100).rounded() / 100
        let whole = Int(a)
        let cents = Int(((a - Double(whole)) * 100).rounded())
        // Hårt mellanslag, så att talet inte bryts mellan två rader.
        var s = Txt.num(whole).replacingOccurrences(of: " ", with: "\u{a0}")
        if cents > 0 { s += "," + (cents % 10 == 0 ? String(cents / 10) : cents < 10 ? "0\(cents)" : String(cents)) }
        return (v < 0 && a > 0 ? "−" : "") + s
    }

    /// Läser tal som "3 566", "5,85 %", "5.85", "3.566" och "−12".
    static func parse(_ raw: String) -> Double? {
        var s = raw.replacingOccurrences(of: #"[\s%]"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "[−–]", with: "-", options: .regularExpression)
        // punkt följd av exakt tre siffror är en tusentalsavgränsare
        s = s.replacingOccurrences(of: #"\.(?=\d{3}(\D|$))"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: ",", with: ".")
        guard s.range(of: #"^-?\d+(\.\d+)?$"#, options: .regularExpression) != nil else { return nil }
        return Double(s)
    }
}
