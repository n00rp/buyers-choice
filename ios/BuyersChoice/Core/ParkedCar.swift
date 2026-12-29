import Foundation
import Observation
import UserNotifications

/// Gatan där bilen står just nu, som användaren har valt. Sparas bara i telefonen.
struct ParkedCar: Codable, Equatable {
    let street: String
    let text: String
    let rule: CleaningRule
    let since: Date
    /// Adressen som öppnas när användaren trycker på notisen, eller tom.
    var address = ""

    struct Alert: Equatable { let id: String; let fire: Date; let title: String; let body: String }

    /// Nästa städning på gatan. Bilen måste vara borta när den börjar.
    var cleaning: DateInterval? { rule.next(1, after: since).first }

    /// Kvällen före kl. 18, och en sista gång en timme innan. Börjar städningen på natten eller tidigt
    /// på morgonen kommer den sista kl. 21 kvällen före, så att ingen väcks.
    func alerts(now: Date = Date()) -> [Alert] {
        guard let c = cleaning else { return [] }
        let cal = CleaningRule.calendar
        guard let before = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: c.start)),
              let evening = cal.date(bySettingHour: 18, minute: 0, second: 0, of: before),
              let late = cal.date(bySettingHour: 21, minute: 0, second: 0, of: before) else { return [] }
        let body = "Städdag på \(street) \(rule.text(c)). Skylten på gatan gäller."
        let tomorrow = "Flytta bilen före kl. \(rule.startText) i morgon"
        let last = rule.start >= 7 * 60
            ? Alert(id: "bil-sist", fire: c.start.addingTimeInterval(-3600), title: "Flytta bilen före kl. \(rule.startText)", body: body)
            : Alert(id: "bil-sist", fire: late, title: tomorrow, body: body)
        return [Alert(id: "bil-kvall", fire: evening, title: tomorrow, body: body), last].filter { $0.fire > now }
    }
}

/// Håller reda på var bilen står och påminner när den måste flyttas.
@MainActor
@Observable
final class CarWatch {
    static let shared = CarWatch()
    nonisolated private static let key = "bc-bil"
    nonisolated static let category = "BIL"
    nonisolated static let movedAction = "flyttad"

    private(set) var car: ParkedCar?

    private init() { car = CarWatch.stored }

    /// Läses också av städpåminnelserna, så att samma städdag inte ger två notiser.
    nonisolated static var stored: ParkedCar? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(ParkedCar.self, from: $0) }
    }

    /// Knappen på notisen som talar om att bilen är flyttad.
    nonisolated static func register() {
        let moved = UNNotificationAction(identifier: movedAction, title: "Bilen är flyttad", options: [])
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: category, actions: [moved], intentIdentifiers: [], options: []),
        ])
    }

    /// Sparar var bilen står. Ger false om användaren inte tillåter notiser.
    func park(_ c: ParkedCar) async -> Bool {
        car = c
        UserDefaults.standard.set(try? JSONEncoder().encode(c), forKey: CarWatch.key)
        let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        await reschedule()
        PlanWatch.schedule()
        return ok
    }

    #if DEBUG
    /// Skärmbildsskriptet: visar kortet utan att spara eller fråga om notiser.
    func preview(_ c: ParkedCar) { car = c }
    #endif

    func moved() async {
        car = nil
        UserDefaults.standard.removeObject(forKey: CarWatch.key)
        await reschedule()
        PlanWatch.cancelIfUnused()
    }

    /// Glömmer bilen när städningen är över. Har staden ändrat tiden får användaren veta det.
    func check() async {
        guard let c = car else { return }
        guard let next = c.cleaning, next.end > Date() else { await moved(); return }
        if let d = try? await Remote.shared.data("bevakning/parkering.json"), let data = try? Parse.parking(d),
           car == c, !data.has(street: c.street, rule: c.rule) {
            await moved()
            let n = UNMutableNotificationContent()
            n.title = "Städtiden på \(c.street) har ändrats"
            n.body = "Kontrollera skylten där bilen står, och välj gatan igen i appen."
            n.sound = .default
            n.userInfo = ["adress": c.address]
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "bil-andrad", content: n, trigger: nil))
            return
        }
        await reschedule()
    }

    private func reschedule() async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["bil-kvall", "bil-sist"])
        for a in car?.alerts() ?? [] {
            let n = UNMutableNotificationContent()
            n.title = a.title
            n.body = a.body
            n.sound = .default
            n.categoryIdentifier = CarWatch.category
            n.userInfo = ["adress": car?.address ?? ""]
            try? await center.add(UNNotificationRequest(identifier: a.id, content: n, trigger: CleaningWatch.trigger(a.fire)))
        }
        await CleaningWatch.reschedule()
    }
}

extension ParkingData {
    /// Gator med städtid inom `radius` meter, den närmaste först.
    func streets(e: Double, n: Double, radius: Double) -> [ParkingNear.Cleaning] {
        var c: [String: ParkingNear.Cleaning] = [:]
        func add(_ street: String, _ i: Int, _ lines: [[Double]]) {
            let d = ParkingData.distance(lines, e: e, n: n)
            guard d <= radius, cleaning.indices.contains(i) else { return }
            var x = ParkingNear.Cleaning(street: street, text: cleaning[i].text, rule: cleaning[i].rule, m: Int(d.rounded()), lines: lines)
            if let old = c[x.id] {
                if old.m <= x.m {
                    c[x.id]!.lines += lines
                    return
                }
                x.lines += old.lines
            }
            c[x.id] = x
        }
        for s in spots { if let i = s.cleaning { add(s.name, i, s.lines) } }
        for z in zones { add(z.street, z.cleaning, z.lines) }
        return c.values.sorted { ($0.m, $0.id) < ($1.m, $1.id) }
    }

    /// Gator i hela staden vars namn börjar med texten, eller har ett ord som gör det.
    func streets(matching q: String, limit: Int = 30) -> [ParkingNear.Cleaning] {
        let f = Txt.fold(q.trimmingCharacters(in: .whitespaces))
        guard f.count >= 2 else { return [] }
        var c: [String: ParkingNear.Cleaning] = [:]
        func add(_ street: String, _ i: Int) {
            let name = Txt.fold(street)
            guard cleaning.indices.contains(i), name.hasPrefix(f) || name.contains(" " + f) else { return }
            let x = ParkingNear.Cleaning(street: street, text: cleaning[i].text, rule: cleaning[i].rule, m: 0)
            c[x.id] = x
        }
        for s in spots { if let i = s.cleaning { add(s.name, i) } }
        for z in zones { add(z.street, z.cleaning) }
        return Array(c.values.sorted { $0.id < $1.id }.prefix(limit))
    }
}
