import Foundation
import Observation

/// Det användaren sparar: adresser, senaste sökningar, annonslänkar och bockade frågor.
/// Allt ligger bara på telefonen (UserDefaults) och skickas ingenstans.
@MainActor
@Observable
final class UserStore {
    private let d = UserDefaults.standard

    private(set) var saved: [String] = []
    private(set) var recent: [String] = []
    private var ads: [String: String] = [:]
    private var checked: Set<String> = []
    private var forms: [String: String] = [:]
    private var brfs: [String: BrfReport] = [:]
    private var costs: [String: HousingCost] = [:]
    private var viewings: [String: Viewing] = [:]
    private var facings: [String: Int] = [:]
    private(set) var places: [TravelPlace] = []
    /// Lagren som visas på kartan.
    var map: MapChoice {
        get { mapChoice }
        set {
            if newValue.on != mapChoice.on { d.set(newValue.on.map(\.rawValue).sorted(), forKey: "bc-karta") }
            mapChoice = newValue
        }
    }
    private var mapChoice = MapChoice()

    init() {
        saved = d.stringArray(forKey: "bc-saved") ?? []
        recent = d.stringArray(forKey: "bc-recent") ?? []
        ads = d.dictionary(forKey: "bc-ads") as? [String: String] ?? [:]
        checked = Set(d.stringArray(forKey: "bc-q") ?? [])
        forms = d.dictionary(forKey: "bc-form") as? [String: String] ?? [:]
        brfs = d.data(forKey: "bc-brf").flatMap { try? JSONDecoder().decode([String: BrfReport].self, from: $0) } ?? [:]
        costs = read("bc-kostnad") ?? [:]
        viewings = read("bc-visning") ?? [:]
        places = read("bc-platser") ?? []
        if let on = d.stringArray(forKey: "bc-karta") { mapChoice = MapChoice(on: Set(on.compactMap(MapLayer.init(rawValue:)))) }
        facings = d.dictionary(forKey: "bc-sol") as? [String: Int] ?? [:]
    }

    private func read<T: Decodable>(_ key: String) -> T? {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private func write<T: Encodable>(_ v: T, _ key: String) { d.set(try? JSONEncoder().encode(v), forKey: key) }

    // MARK: Boendekostnad

    /// Månadsavgiften hämtas från föreningens ekonomi om den är ifylld där.
    func cost(_ key: String) -> HousingCost {
        #if DEBUG
        if d.string(forKey: "uiKostnad") != nil, costs[key] == nil {
            return HousingCost(pris: 3_500_000, insats: 700_000, ranta: 3, drift: 600, man: 4300, taxering: 2_400_000)
        }
        #endif
        var c = costs[key] ?? HousingCost()
        if c.man == nil { c.man = brf(key)?.man }
        return c
    }

    func setCost(_ c: HousingCost, for key: String) {
        costs[key] = c
        write(costs, "bc-kostnad")
    }

    func costResult(_ key: String) -> HousingCost.Result? { cost(key).result(villa: form(key) == .villa) }

    // MARK: Visningen

    func viewing(_ key: String) -> Viewing { viewings[key] ?? Viewing() }

    func setViewing(_ v: Viewing, for key: String) {
        viewings[key] = v.isEmpty ? nil : v
        write(viewings, "bc-visning")
    }

    // MARK: Restider

    func setPlaces(_ p: [TravelPlace]) {
        places = p
        write(places, "bc-platser")
    }

    // MARK: Solläge

    func facing(_ key: String) -> Facing? { facings[key].flatMap(Facing.init(rawValue:)) }

    func setFacing(_ f: Facing?, for key: String) {
        facings[key] = f?.rawValue
        d.set(facings, forKey: "bc-sol")
    }

    // MARK: Sparade

    func isSaved(_ key: String) -> Bool { saved.contains(key) }

    func toggleSaved(_ key: String) {
        if let i = saved.firstIndex(of: key) { saved.remove(at: i) } else { saved.insert(key, at: 0) }
        d.set(saved, forKey: "bc-saved")
    }

    func removeSaved(at offsets: IndexSet) {
        saved.remove(atOffsets: offsets)
        d.set(saved, forKey: "bc-saved")
    }

    // MARK: Senaste

    func visited(_ key: String) {
        recent.removeAll { $0 == key }
        recent.insert(key, at: 0)
        if recent.count > 8 { recent = Array(recent.prefix(8)) }
        d.set(recent, forKey: "bc-recent")
    }

    func clearRecent() {
        recent = []
        d.removeObject(forKey: "bc-recent")
    }

    // MARK: Annonser

    func ad(for key: String) -> AdLink? { ads[key].flatMap(AdLink.parse) }

    func setAd(_ link: AdLink?, for key: String) {
        ads[key] = link?.url.absoluteString
        d.set(ads, forKey: "bc-ads")
    }

    // MARK: Frågor till visningen

    func isChecked(_ key: String, _ q: String) -> Bool { checked.contains(key + "|" + q) }

    func toggleChecked(_ key: String, _ q: String) {
        let k = key + "|" + q
        if checked.contains(k) { checked.remove(k) } else { checked.insert(k) }
        d.set(Array(checked), forKey: "bc-q")
    }

    // MARK: Boendeform

    func form(_ key: String) -> Boendeform? {
        // Skärmbildsskriptet kan välja boendeform: -uiForm bostadsratt
        (forms[key] ?? d.string(forKey: "uiForm")).flatMap(Boendeform.init(rawValue:))
    }

    func setForm(_ f: Boendeform?, for key: String) {
        forms[key] = f?.rawValue
        d.set(forms, forKey: "bc-form")
    }

    // MARK: Föreningens ekonomi

    func brf(_ key: String) -> BrfReport? {
        #if DEBUG
        // Skärmbildsskriptet visar påhittade siffror: -uiBrf visa
        if d.string(forKey: "uiBrf") == "visa" { return brfs[key] ?? BrfExample.report }
        #endif
        return brfs[key]
    }

    func setBrf(_ r: BrfReport?, for key: String) {
        brfs[key] = r
        d.set(try? JSONEncoder().encode(brfs), forKey: "bc-brf")
    }
}

/// Vilken sorts bostad det gäller. Adressdatan säger inte det, så användaren väljer.
enum Boendeform: String, CaseIterable, Identifiable {
    case villa, bostadsratt, hyresratt
    var id: String { rawValue }
    var title: String {
        switch self {
        case .villa: return "Villa eller radhus"
        case .bostadsratt: return "Bostadsrätt"
        case .hyresratt: return "Hyresrätt"
        }
    }
    var short: String {
        switch self {
        case .villa: return "Villa/radhus"
        case .bostadsratt: return "Bostadsrätt"
        case .hyresratt: return "Hyresrätt"
        }
    }
}
