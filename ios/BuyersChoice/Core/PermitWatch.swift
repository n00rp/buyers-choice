import Foundation
import UserNotifications

/// Notiser om bygglov nära sparade adresser, så att den som berörs hinner lämna synpunkter eller överklaga.
/// Telefonen jämför själv, som i PlanWatch.
enum PermitWatch {
    static let radius = 300.0
    /// Äldre anslag än så här ger ingen notis. Då har tiden för att överklaga gått ut.
    static let maxDays = 28
    private static var d: UserDefaults { .standard }

    static var isOn: Bool { d.bool(forKey: "bc-permit-on") }

    struct Hit { let item: PermitItem; let address: WatchedAddress }

    /// Ett beslut är en ny händelse även om ansökan redan har gett en notis.
    static func eventID(_ p: Permit) -> String { p.dnr + (p.isApplication ? "|ansokan" : "|beslut") }

    /// Nya ärenden inom radien. Ett ärende nära flera adresser hör till den närmaste.
    static func hits(_ permits: [Permit], near list: [WatchedAddress], seen: Set<String>, today: Date = Date()) -> [Hit] {
        let limit = Calendar(identifier: .gregorian).date(byAdding: .day, value: -maxDays, to: today) ?? today
        var out: [Hit] = []
        for p in permits where !seen.contains(eventID(p)) {
            guard let posted = Txt.ymd(p.upp.replacingOccurrences(of: "-", with: "")), posted >= limit else { continue }
            let all: [(WatchedAddress, Double)] = list.map { ($0, hypot($0.e - p.e, $0.n - p.n)) }
            guard let near = all.min(by: { $0.1 < $1.1 }), near.1 <= radius else { continue }
            out.append(Hit(item: PermitItem(permit: p, m: Int(near.1.rounded()), sameProperty: false), address: near.0))
        }
        return out
    }

    /// Titel och text. Ett eller två ärenden får var sin notis med sista dagen, fler samlas i en.
    static func messages(_ hits: [Hit], today: Date = Date()) -> [(key: String, title: String, body: String)] {
        var order: [String] = []
        var groups: [String: [Hit]] = [:]
        for h in hits {
            if groups[h.address.key] == nil { order.append(h.address.key) }
            groups[h.address.key, default: []].append(h)
        }
        var out: [(key: String, title: String, body: String)] = []
        for key in order {
            let g = groups[key] ?? []
            guard let label = g.first?.address.label else { continue }
            if g.count > 2 {
                let list = g.prefix(3).map { "\($0.item.permit.atgard), \($0.item.place)" }.joined(separator: ". ")
                out.append((key, "\(g.count) bygglovsärenden nära \(label)", list + ". Öppna adressen för att se sista dagarna."))
                continue
            }
            for h in g { out.append((key, title(h), body(h, today: today))) }
        }
        return out
    }

    private static func title(_ h: Hit) -> String {
        let what = h.item.permit.isApplication ? "Ny ansökan" : h.item.status == "Beviljat" ? "Beviljat lov" : "Beslut om lov"
        return "\(what) nära \(h.address.label)"
    }

    private static func body(_ h: Hit, today: Date) -> String {
        var s = "\(h.item.permit.atgard), \(h.item.place), \(h.item.distanceText) bort."
        if let u = h.item.openUntil(today: today) { s += " Berörda grannar kan lämna synpunkter till och med \(u)." }
        if let u = h.item.appealUntil(today: today) { s += " Den som berörs kan överklaga till och med \(u)." }
        return s
    }

    /// Slår på notiserna. Ger false om användaren inte tillåter dem.
    static func turnOn() async -> Bool {
        let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        guard ok else { return false }
        // Det som redan är anslaget ska inte ge notiser. Det syns i rapporten.
        d.removeObject(forKey: "bc-permit-seen")
        d.set(true, forKey: "bc-permit-on")
        await check()
        PlanWatch.schedule()
        return true
    }

    static func turnOff() {
        d.set(false, forKey: "bc-permit-on")
        PlanWatch.cancelIfUnused()
    }

    /// Hämtar ärendena och visar notiser för de nya.
    static func check() async {
        guard isOn, let data = try? await Remote.shared.data("bevakning/bygglov.json"),
              let p = try? Parse.permits(data) else { return }
        if let seen = d.stringArray(forKey: "bc-permit-seen") {
            for m in messages(hits(p.items, near: PlanWatch.watched, seen: Set(seen))) {
                let c = UNMutableNotificationContent()
                c.title = m.title
                c.body = m.body
                c.sound = .default
                c.userInfo = ["adress": m.key]
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
            }
        }
        d.set(p.items.map(eventID), forKey: "bc-permit-seen")
        Log.write("Notiser: \(p.items.count) bygglovsärenden kontrollerade")
    }
}
