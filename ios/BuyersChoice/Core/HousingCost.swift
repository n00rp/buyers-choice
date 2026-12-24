import Foundation

/// Det användaren fyller i för att räkna på boendekostnaden. Sparas bara i telefonen.
struct HousingCost: Codable, Equatable {
    var pris: Double?
    var insats: Double?
    /// Årsränta i procent.
    var ranta: Double?
    /// Drift per månad: el, försäkring, vatten, sopor och liknande.
    var drift: Double?
    /// Månadsavgift till föreningen.
    var man: Double?
    /// Villans taxeringsvärde.
    var taxering: Double?
    /// Pantbrev som redan finns i fastigheten.
    var pantbrev: Double?
    /// Värdeår 2012 eller senare ger ingen fastighetsavgift de första 15 åren.
    var nybyggd = false
    /// Ränteavdraget har en gräns per person.
    var personer = 1

    /// Skatteregler för inkomståret 2027 (skatteverket.se, hämtat 2026-12-24).
    enum Rules {
        static let year = 2027
        static let feeCap = 10_824.0
        static let feeRate = 0.0075
        static let deduction = 0.30
        static let deductionOver = 0.21
        static let deductionLimit = 100_000.0
        /// Bolånetak vid köp från 2026-04-01.
        static let maxLoan = 0.90
    }

    struct Row: Identifiable, Equatable {
        let id: String
        let title: String
        let value: Double
        let detail: String
    }

    struct Result: Equatable {
        var loan: Double
        /// Lånet som andel av priset.
        var ltv: Double
        var rows: [Row]
        /// Kostnad per månad efter ränteavdrag, med amortering.
        var total: Double { rows.map(\.value).reduce(0, +) }
        var once: [Row]
    }

    static func amortization(ltv: Double) -> Double { ltv > 0.7 ? 0.02 : ltv > 0.5 ? 0.01 : 0 }

    /// Skattereduktion per år för räntan, om låntagarna delar lika.
    static func deduction(interest: Double, people: Int) -> Double {
        let n = Double(max(people, 1)), each = interest / n
        return n * (Rules.deduction * min(each, Rules.deductionLimit) + Rules.deductionOver * max(each - Rules.deductionLimit, 0))
    }

    /// Räknar ut kostnaden. `extra` är hur många procentenheter räntan stiger, både på det egna lånet
    /// och på föreningens. `sensitivity` är föreningens räntekänslighet i procent.
    func result(villa: Bool, extra: Double = 0, sensitivity: Double? = nil) -> Result? {
        guard let pris, pris > 0, let ranta else { return nil }
        let k = { (v: Double) in BrfReport.number(v.rounded()) + "\u{a0}kr" }
        let loan = max(0, pris - (insats ?? 0))
        let ltv = loan / pris
        let rate = ranta + extra
        let interest = loan * rate / 100
        let back = HousingCost.deduction(interest: interest, people: personer)
        let am = HousingCost.amortization(ltv: ltv)
        var rows = [
            Row(id: "ranta", title: "Ränta", value: interest / 12, detail: "\(BrfReport.number(rate)) % på \(k(loan))"),
            Row(id: "avdrag", title: "Ränteavdrag", value: -back / 12, detail: "30 % av räntan upp till 100\u{a0}000\u{a0}kr per person och år, 21 % därutöver"),
            Row(id: "amortering", title: "Amortering", value: loan * am / 12,
                detail: am == 0 ? "Inget krav när lånet är högst halva priset" : "\(BrfReport.number(am * 100)) % per år, eftersom lånet är \(BrfReport.number((ltv * 1000).rounded() / 10)) % av priset"),
        ]
        if villa {
            if let taxering, taxering > 0 {
                let fee = nybyggd ? 0 : min(taxering * Rules.feeRate, Rules.feeCap)
                rows.append(Row(id: "avgift", title: "Fastighetsavgift", value: fee / 12,
                                detail: nybyggd ? "Ingen avgift de första 15 åren" : "0,75 % av taxeringsvärdet, högst \(k(Rules.feeCap)) per år \(Rules.year)"))
            }
        } else if let man, man > 0 {
            let more = extra > 0 ? man * (sensitivity ?? 0) * extra / 100 : 0
            rows.append(Row(id: "avgift", title: "Månadsavgift", value: man + more,
                            detail: more > 0 ? "Med föreningens högre ränta inräknad, enligt räntekänsligheten" : "Till föreningen"))
        }
        if let drift, drift > 0 { rows.append(Row(id: "drift", title: "Drift", value: drift, detail: "El, försäkring och annat du har fyllt i")) }

        var once: [Row] = []
        if villa {
            // Underlaget avrundas nedåt till hela tusental.
            let base = (max(pris, taxering ?? 0) / 1000).rounded(.down) * 1000
            once.append(Row(id: "lagfart", title: "Lagfart", value: base * 0.015 + 825, detail: "1,5 % av priset, eller av taxeringsvärdet om det är högre, och 825 kr i avgift"))
            let need = (max(0, loan - (pantbrev ?? 0)) / 1000).rounded(.up) * 1000
            once.append(Row(id: "pantbrev", title: "Nya pantbrev", value: need > 0 ? need * 0.02 + 375 : 0,
                            detail: need > 0 ? "2 % av \(k(need)) och 375 kr i avgift" : "De pantbrev som finns räcker till lånet"))
        }
        return Result(loan: loan, ltv: ltv, rows: rows, once: once)
    }
}
