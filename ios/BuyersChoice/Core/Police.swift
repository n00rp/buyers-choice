import Foundation
import UserNotifications

/// En av polisens händelser ur bevakning/polis.json, som byggs av scripts/bevakning/polis.py.
/// Platsen är utläst ur polisens text och är en gata, en hållplats eller en stadsdel.
struct PoliceEvent: Identifiable, Equatable {
    let id: Int
    /// Polisens egen rubrik, t.ex. "Brand" eller "Rån, försök".
    let typ: String
    /// När det hände, som "2026-12-28T11:11".
    let tid: String
    let plats: String
    let e: Double
    let n: Double
    /// Ungefär hur långt platsen sträcker sig från mitten, i meter.
    let r: Double
    let url: URL?

    /// "28 december 2026 kl. 11.11"
    var timeText: String {
        let p = tid.split(separator: "T")
        guard p.count == 2, let d = PermitItem.date(String(p[0])) else { return tid }
        return "\(d) kl. \(p[1].replacingOccurrences(of: ":", with: "."))"
    }

    /// Olyckor och trafikärenden visas i rapporten men ger ingen notis.
    var notifies: Bool { !["Trafik", "Arbetsplats", "Rattfylleri"].contains { typ.hasPrefix($0) } }
}

struct PoliceData {
    let updated: String?
    let items: [PoliceEvent]
    /// Händelser i Göteborg där polisens text inte nämner någon plats som går att hitta.
    let unplaced: Int

    var since: String? { items.map { String($0.tid.prefix(10)) }.min() }
}

/// En händelse nära en adress.
struct PoliceItem: Identifiable {
    static let radius = 1000.0

    let event: PoliceEvent
    let m: Int
    var id: Int { event.id }

    /// Avståndet till platsens mitt, om händelsen räknas som nära. En stadsdel kan vara större än en kilometer.
    static func distance(_ ev: PoliceEvent, e: Double, n: Double) -> Int? {
        let d = hypot(ev.e - e, ev.n - n)
        return d <= max(radius, ev.r) ? Int(d.rounded()) : nil
    }

    /// Senaste händelsen först.
    static func near(_ a: Address, data: PoliceData?) -> [PoliceItem] {
        (data?.items ?? [])
            .compactMap { ev in distance(ev, e: a.e, n: a.n).map { PoliceItem(event: ev, m: $0) } }
            .sorted { $0.event.tid > $1.event.tid }
    }

    /// Exakt adress är aldrig känd, så avståndet är ungefärligt.
    var distanceText: String { Double(m) <= max(event.r, 100) ? "I området" : "ca " + Txt.dist(Int((Double(m) / 100).rounded()) * 100) }
}

/// Notiser om polisens händelser nära sparade adresser. Telefonen jämför själv, som i PlanWatch.
enum PoliceWatch {
    private static var d: UserDefaults { .standard }
    /// Äldre händelser än så här ger ingen notis, till exempel om appen inte har öppnats på länge.
    static let maxDays = 7

    static var isOn: Bool { d.bool(forKey: "bc-police-on") }

    struct Hit: Equatable { let event: PoliceEvent; let address: WatchedAddress }

    /// Nya händelser nära en sparad adress. En händelse nära flera adresser hör till den närmaste.
    static func hits(_ events: [PoliceEvent], near list: [WatchedAddress], seen: Set<Int>, today: Date = Date()) -> [Hit] {
        let limit = Calendar(identifier: .gregorian).date(byAdding: .day, value: -maxDays, to: today) ?? today
        return events.filter { $0.notifies && !seen.contains($0.id) }.compactMap { ev in
            guard let day = Txt.ymd(ev.tid.prefix(10).replacingOccurrences(of: "-", with: "")), day >= limit else { return nil }
            let all = list.compactMap { a in PoliceItem.distance(ev, e: a.e, n: a.n).map { (a, $0) } }
            return all.min { $0.1 < $1.1 }.map { Hit(event: ev, address: $0.0) }
        }
    }

    /// Titel och text i notiserna, en per adress.
    static func messages(_ hits: [Hit]) -> [(key: String, title: String, body: String)] {
        var order: [String] = []
        var groups: [String: [Hit]] = [:]
        for h in hits {
            if groups[h.address.key] == nil { order.append(h.address.key) }
            groups[h.address.key, default: []].append(h)
        }
        return order.map { key in
            let g = groups[key]!, first = g[0]
            if g.count == 1 {
                return (key, "Polisen: \(first.event.typ), \(first.event.plats)", "Nära \(first.address.label), \(first.event.timeText).")
            }
            return (key, "\(g.count) polishändelser nära \(first.address.label)", g.prefix(3).map { "\($0.event.typ), \($0.event.plats)" }.joined(separator: ". ") + ".")
        }
    }

    /// Slår på notiserna. Ger false om användaren inte tillåter dem.
    static func turnOn() async -> Bool {
        let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        guard ok else { return false }
        // Det som redan har hänt ska inte ge notiser.
        d.removeObject(forKey: "bc-police-seen")
        d.set(true, forKey: "bc-police-on")
        await check()
        PlanWatch.schedule()
        return true
    }

    static func turnOff() {
        d.set(false, forKey: "bc-police-on")
        PlanWatch.cancelIfUnused()
    }

    /// Hämtar händelserna och visar notiser för de nya.
    static func check() async {
        guard isOn, let data = try? await Remote.shared.data("bevakning/polis.json"),
              let p = try? Parse.police(data) else { return }
        if let seen = d.array(forKey: "bc-police-seen") as? [Int] {
            for m in messages(hits(p.items, near: PlanWatch.watched, seen: Set(seen))) {
                let c = UNMutableNotificationContent()
                c.title = m.title
                c.body = m.body
                c.sound = .default
                c.userInfo = ["adress": m.key]
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
            }
        }
        d.set(p.items.map(\.id), forKey: "bc-police-seen")
        Log.write("Notiser: \(p.items.count) polishändelser kontrollerade")
    }
}
