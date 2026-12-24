import Foundation

/// En adress i jämförelsen, med samma uppgifter som rapporten.
struct CompareColumn {
    let address: Address
    let kommun: Kommun
    let plans: [PlanInfo]
    let row: EnvRow?
    let meta: EnvMeta?
    let future: [FutureItem]
    let work: [PlanWorkItem]
    let brf: BrfReport?
    let cost: HousingCost.Result?
}

struct CompareValue: Equatable {
    var main: String
    var sub = ""
}

/// En rad i jämförelsen. Bästa värde markeras inte, raden visar bara vad som gäller.
struct CompareRow: Identifiable {
    let id: String
    let title: String
    var hint = ""
    let values: [CompareValue]
    /// Alla adresser har samma uppgift.
    var same: Bool { values.count > 1 && values.allSatisfy { $0 == values[0] } }
}

struct CompareGroup: Identifiable {
    let title: String
    let rows: [CompareRow]
    var id: String { title }
}

enum Compare {
    static let max = 3
    private static let missing = CompareValue(main: "Saknas", sub: "Inte öppna data här")

    @MainActor
    static func groups(_ cols: [CompareColumn], store: DataStore) -> [CompareGroup] {
        func row(_ id: String, _ title: String, _ hint: String = "", _ f: (CompareColumn) -> CompareValue) -> CompareRow {
            CompareRow(id: id, title: title, hint: hint, values: cols.map(f))
        }
        func env(_ f: @escaping (EnvTexts) -> CompareValue) -> (CompareColumn) -> CompareValue {
            { c in
                guard c.kommun.has(.miljo) else { return missing }
                guard let m = c.meta, let r = c.row else { return CompareValue(main: "–") }
                return f(EnvTexts(meta: m, row: r))
            }
        }
        func dist(_ none: String, _ f: @escaping (EnvRow) -> Int?) -> (CompareColumn) -> CompareValue {
            { c in
                guard c.kommun.has(.miljo) else { return missing }
                guard let r = c.row else { return CompareValue(main: "–") }
                return CompareValue(main: f(r).map { $0 == 0 ? "Vid adressen" : Txt.dist($0) } ?? none)
            }
        }
        func near(_ places: @escaping (Service) -> [Place], need: Kommun.Feature? = nil, _ f: ((Place) -> Bool)? = nil) -> (CompareColumn) -> CompareValue {
            { c in
                if let need, !c.kommun.has(need) { return missing }
                guard let x = store.nearby(places(store.service(c.address)), to: c.address, limit: 1, where: f).first else { return CompareValue(main: "–") }
                return CompareValue(main: Txt.dist(x.m), sub: x.place.name)
            }
        }
        func brf(_ k: BrfKey) -> CompareRow {
            row("brf-" + k.rawValue, k.title) { c in
                c.brf?.latest(k).map { CompareValue(main: k.format($0.value), sub: $0.year.map { String($0) } ?? "") } ?? CompareValue(main: "–", sub: "Inte ifyllt")
            }
        }

        var out = [
            CompareGroup(title: "Bostaden", rows: [
                row("plan", "Gällande plan") { c in
                    if let p = c.plans.first(where: { $0.group == .plan }) { return CompareValue(main: p.title, sub: p.typ) }
                    return c.kommun.ngp ? CompareValue(main: "Uppgift saknas", sub: "Kommunen har inte lämnat äldre planer") : CompareValue(main: "Ingen detaljplan")
                },
                row("area", "Fastighetens area", "Hela fastigheten, även för en bostadsrätt") { c in
                    CompareValue(main: c.row?.area.map { Txt.num($0) + " m²" } ?? "–")
                },
            ]),
        ]
        if cols.contains(where: { $0.brf != nil || $0.cost != nil }) {
            var rows: [CompareRow] = []
            if cols.contains(where: { $0.cost != nil }) {
                rows.append(row("kostnad", "Boendekostnad per månad", "Med det du har fyllt i") { c in
                    c.cost.map { CompareValue(main: BrfReport.number($0.total.rounded()) + " kr", sub: "Lån \(BrfReport.number($0.loan)) kr") } ?? CompareValue(main: "–", sub: "Inte ifyllt")
                })
            }
            if cols.contains(where: { $0.brf != nil }) { rows += BrfKey.first.map(brf) }
            out.append(CompareGroup(title: "Ekonomi", rows: rows))
        }
        let environment: [CompareRow] = [
            row("leq", "Trafikbuller, dygnsmedel", "Högsta nivån nära huset", env { CompareValue(main: $0.leq ?? "Ingen beräkning") }),
            row("no2", "Kvävedioxid", "Årsmedel, normen är 40 µg/m³", env { CompareValue(main: $0.no2.map { Txt.decimal($0) + " µg/m³" } ?? "Ingen beräkning") }),
            row("skyfall", "Skyfallsled", "", dist("Över 1 km") { $0.skyfall }),
            row("flood", "Riskområde för översvämning", "", dist("Över 2 km") { $0.flood }),
            row("fg", "Farligt gods", "", dist("Över 500 m") { $0.farligtGods }),
            row("radon", "Markradon", "Enligt översiktsplanen", env { CompareValue(main: $0.radon ?? "Ingen uppgift") }),
        ]
        let planned: [CompareRow] = [
            row("arbete", "Pågående planarbete", "Inom 1,5 km") { c in
                guard c.kommun.visarPlanarbete else { return missing }
                return CompareValue(main: "\(c.work.count) st", sub: c.work.first.map { "Närmast \(Txt.dist($0.m))" } ?? "")
            },
            row("framtid", "Planerat enligt kommunen", "Inom 1,5 km") { c in
                let l = c.future.filter { $0.m <= 1500 }
                return CompareValue(main: "\(l.count) st", sub: l.map(\.m).min().map { $0 == 0 ? "Vid adressen" : "Närmast \(Txt.dist($0))" } ?? "")
            },
        ]
        let nearby: [CompareRow] = [
            row("stop", "Hållplats", "", near({ $0.stops }, need: .stops)),
            row("skola", "Grundskola", "", near({ $0.schools }) { $0.level == "gr" }),
            row("forskola", "Förskola", "", near({ $0.preschools })),
            row("butik", "Livsmedelsbutik", "", near({ $0.shops }, need: .shops)),
        ]
        out.append(CompareGroup(title: "Miljö och risk", rows: environment))
        out.append(CompareGroup(title: "Planer i området", rows: planned))
        out.append(CompareGroup(title: "Närservice", rows: nearby))
        return out
    }
}
