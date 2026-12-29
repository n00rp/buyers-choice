import Foundation
import UserNotifications

/// En återkommande städtid, t.ex. tisdagar 09.00–12.00 udda veckor mellan 15 mars och 30 april.
struct CleaningRule: Codable, Equatable {
    /// 1 är måndag och 7 är söndag.
    let weekday: Int
    /// Minuter efter midnatt.
    let start: Int
    let end: Int
    /// 0 varje vecka, 1 udda veckor, 2 jämna veckor.
    let weeks: Int
    /// Första och sista dag på året som månad gånger hundra plus dag, t.ex. 315 och 430.
    let from: Int
    let to: Int

    /// Svensk kalender med veckonummer enligt ISO 8601, oavsett var telefonen är.
    static let calendar: Calendar = {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    func applies(on day: Date) -> Bool {
        let c = CleaningRule.calendar.dateComponents([.month, .day, .weekday, .weekOfYear], from: day)
        guard let mo = c.month, let d = c.day, let wd = c.weekday, let w = c.weekOfYear else { return false }
        // I kalendern är söndag 1 och måndag 2.
        guard (wd + 5) % 7 + 1 == weekday else { return false }
        if weeks == 1, w % 2 == 0 { return false }
        if weeks == 2, w % 2 == 1 { return false }
        let md = mo * 100 + d
        return from <= to ? md >= from && md <= to : md >= from || md <= to
    }

    /// De närmaste städtiderna. En som pågår räknas med.
    func next(_ count: Int, after now: Date = Date()) -> [DateInterval] {
        let cal = CleaningRule.calendar
        var out: [DateInterval] = []
        var day = cal.startOfDay(for: now)
        for _ in 0..<400 where out.count < count {
            if applies(on: day),
               let s = cal.date(bySettingHour: start / 60, minute: start % 60, second: 0, of: day),
               let e = cal.date(bySettingHour: end / 60, minute: end % 60, second: 0, of: day), e > now {
                out.append(DateInterval(start: s, end: e))
            }
            guard let t = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = t
        }
        return out
    }

    private static let days = ["måndag", "tisdag", "onsdag", "torsdag", "fredag", "lördag", "söndag"]

    private static func clock(_ m: Int) -> String { String(format: "%02d.%02d", m / 60, m % 60) }

    var startText: String { CleaningRule.clock(start) }
    var endText: String { CleaningRule.clock(end) }

    var hours: String { "\(CleaningRule.clock(start))–\(CleaningRule.clock(end))" }

    /// "tisdag 29 december kl. 09.00–12.00"
    func text(_ i: DateInterval) -> String { "\(day(i)) kl. \(hours)" }

    /// "tisdag 29 december kl. 09.00"
    func moveText(_ i: DateInterval) -> String { "\(day(i)) kl. \(startText)" }

    private func day(_ i: DateInterval) -> String {
        let c = CleaningRule.calendar.dateComponents([.year, .month, .day], from: i.start)
        let date = Txt.ymd(String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 1, c.day ?? 1)).map { Txt.date($0, year: false) } ?? ""
        return "\(CleaningRule.days[(weekday - 1) % 7]) \(date)"
    }
}

/// En parkering på gatan eller hos Göteborgs Stads Parkering.
struct ParkingSpot: Identifiable {
    enum Kind: String { case avgift, tid, boende, bolag }

    let id: Int
    let kind: Kind
    let name: String
    let spaces: Int?
    /// Boendeparkeringens beteckning på skylten, t.ex. "M4" eller "M4n".
    let zone: String?
    let cost: String?
    let maxTime: String?
    let limit: String?
    let cleaning: Int?
    let other: String?
    let lines: [[Double]]
}

struct ParkingData {
    struct Cleaning { let text: String; let rule: CleaningRule? }
    struct Zone { let street: String; let cleaning: Int; let lines: [[Double]] }

    let updated: String?
    let cleaning: [Cleaning]
    let zones: [Zone]
    let spots: [ParkingSpot]

    /// Om gatan fortfarande har städtiden. Används för att upptäcka att staden har ändrat den.
    func has(street: String, rule: CleaningRule) -> Bool {
        zones.contains { $0.street == street && cleaning[$0.cleaning].rule == rule }
            || spots.contains { s in s.name == street && s.cleaning.map { cleaning[$0].rule == rule } ?? false }
    }

    /// Avståndet i meter till närmaste punkt på linjerna [x1, y1, x2, y2, …].
    static func distance(_ lines: [[Double]], e: Double, n: Double) -> Double {
        var best = Double.infinity
        for l in lines where l.count >= 2 {
            if l.count < 4 { best = min(best, hypot(l[0] - e, l[1] - n)); continue }
            for i in stride(from: 0, to: l.count - 3, by: 2) {
                let dx = l[i + 2] - l[i], dy = l[i + 3] - l[i + 1]
                let len = dx * dx + dy * dy
                let t = len > 0 ? max(0, min(1, ((e - l[i]) * dx + (n - l[i + 1]) * dy) / len)) : 0
                best = min(best, hypot(l[i] + t * dx - e, l[i + 1] + t * dy - n))
            }
        }
        return best
    }
}

extension ParkingSpot {
    /// Priset som staden skriver det. Parkeringar med bara tidsgräns har ingen avgift.
    var priceText: String {
        if let cost { return cost }
        return kind == .tid ? "Ingen avgift" : "Pris anges inte"
    }

    /// Längsta tid, villkor, antal platser och övrigt.
    var details: String {
        var out: [String] = []
        if let maxTime { out.append("Högst \(maxTime).") }
        if let limit { out.append(limit) }
        if let other, other != cost { out.append(other) }
        if let spaces { out.append(spaces == 1 ? "1 plats." : "\(spaces) platser.") }
        if kind == .bolag { out.append("Göteborgs Stads Parkering.") }
        return out.joined(separator: " ")
    }
}

/// Parkering runt en adress.
struct ParkingNear {
    static let radius = 400.0

    struct Zone: Identifiable { let zone: String; let street: String; let m: Int; var id: String { zone } }
    struct Cleaning: Identifiable {
        let street: String
        let text: String
        let rule: CleaningRule?
        let m: Int
        /// Alla sträckor på gatan med samma städtid, den närmaste först.
        var lines: [[Double]] = []
        var id: String { street + "|" + text }
    }
    struct Spot: Identifiable { let spot: ParkingSpot; let m: Int; var id: Int { spot.id } }

    /// Boendeparkeringens områden, det närmaste först.
    var zones: [Zone] = []
    /// Städtider per gata, den närmaste gatan först.
    var cleaning: [Cleaning] = []
    /// Parkeringar som inte bara är för boende.
    var spots: [Spot] = []

    init(_ a: Address, data: ParkingData) {
        func m(_ lines: [[Double]]) -> Int? {
            let d = ParkingData.distance(lines, e: a.e, n: a.n)
            return d <= ParkingNear.radius ? Int(d.rounded()) : nil
        }
        var z: [String: Zone] = [:]
        for s in data.spots {
            guard let d = m(s.lines) else { continue }
            if let zone = s.zone {
                let old = z[zone]?.m ?? Int.max
                if d < old { z[zone] = Zone(zone: zone, street: s.name, m: d) }
            }
            if s.kind != .boende { spots.append(Spot(spot: s, m: d)) }
        }
        zones = z.values.sorted { ($0.m, $0.zone) < ($1.m, $1.zone) }
        cleaning = data.streets(e: a.e, n: a.n, radius: ParkingNear.radius)
        spots.sort { ($0.m, $0.id) < ($1.m, $1.id) }
    }
}

/// En påminnelse om städdag som användaren har slagit på. Sparas bara i telefonen.
struct CleaningReminder: Codable, Equatable, Identifiable {
    let street: String
    let text: String
    let rule: CleaningRule
    /// Adressen som öppnas när användaren trycker på notisen.
    let address: String
    var id: String { street + "|" + text }

    struct Planned: Equatable { let id: String; let fire: Date; let title: String; let body: String; let address: String }

    /// Påminnelser klockan 18 dagen före. De som redan har passerat hoppas över.
    func planned(_ count: Int, now: Date = Date()) -> [Planned] {
        let cal = CleaningRule.calendar
        return rule.next(count + 1, after: now).compactMap { i -> Planned? in
            guard let before = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: i.start)),
                  let fire = cal.date(bySettingHour: 18, minute: 0, second: 0, of: before), fire > now else { return nil }
            return Planned(id: "stad-\(id)-\(Int(i.start.timeIntervalSince1970))", fire: fire, title: "Städdag i morgon: \(street)",
                           body: "Parkering är förbjuden \(rule.text(i)). Skylten på gatan gäller.", address: address)
        }
        .prefix(count).map { $0 }
    }
}

/// Påminnelser om städdagar. De schemaläggs i förväg i telefonen och kommer även om appen inte öppnas.
enum CleaningWatch {
    private static let key = "bc-clean"
    /// iOS sparar högst 64 väntande notiser per app.
    static let maxPending = 48

    static var reminders: [CleaningReminder] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([CleaningReminder].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    /// De närmaste påminnelserna för alla gator tillsammans.
    static func plan(_ list: [CleaningReminder], now: Date = Date()) -> [CleaningReminder.Planned] {
        Array(list.flatMap { $0.planned(maxPending, now: now) }.sorted { ($0.fire, $0.id) < ($1.fire, $1.id) }.prefix(maxPending))
    }

    /// Slår på en påminnelse. Ger false om användaren inte tillåter notiser.
    static func add(_ r: CleaningReminder) async -> Bool {
        let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        guard ok else { return false }
        if !reminders.contains(where: { $0.id == r.id }) { reminders.append(r) }
        await reschedule()
        PlanWatch.schedule()
        return true
    }

    static func remove(_ id: String) async {
        reminders.removeAll { $0.id == id }
        await reschedule()
        PlanWatch.cancelIfUnused()
    }

    /// Ett klockslag i svensk tid, oavsett var telefonen är.
    static func trigger(_ fire: Date) -> UNCalendarNotificationTrigger {
        var when = CleaningRule.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        when.timeZone = CleaningRule.calendar.timeZone
        when.calendar = Calendar(identifier: .gregorian)
        return UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
    }

    /// Bilen påminner själv om sin städdag, så samma dag ska inte ge två notiser.
    static func plan(_ list: [CleaningReminder], car: ParkedCar?, now: Date = Date()) -> [CleaningReminder.Planned] {
        guard let car, let c = car.cleaning else { return plan(list, now: now) }
        return plan(list, now: now).filter { $0.id != "stad-\(car.street)|\(car.text)-\(Int(c.start.timeIntervalSince1970))" }
    }

    static func reschedule() async {
        let center = UNUserNotificationCenter.current()
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("stad-") }
        center.removePendingNotificationRequests(withIdentifiers: old)
        for p in plan(reminders, car: CarWatch.stored) {
            let c = UNMutableNotificationContent()
            c.title = p.title
            c.body = p.body
            c.sound = .default
            c.userInfo = ["adress": p.address]
            try? await center.add(UNNotificationRequest(identifier: p.id, content: c, trigger: trigger(p.fire)))
        }
    }

    /// Fyller på påminnelserna. Har staden ändrat en städtid tas den bort och användaren får veta det.
    static func check() async {
        let list = reminders
        guard !list.isEmpty else { return }
        if let d = try? await Remote.shared.data("bevakning/parkering.json"), let data = try? Parse.parking(d) {
            for r in list where !data.has(street: r.street, rule: r.rule) {
                reminders.removeAll { $0.id == r.id }
                let c = UNMutableNotificationContent()
                c.title = "Städtiden på \(r.street) har ändrats"
                c.body = "Påminnelsen är borttagen. Öppna adressen för att se den nya tiden och slå på den igen."
                c.sound = .default
                c.userInfo = ["adress": r.address]
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "andrad-" + r.id, content: c, trigger: nil))
            }
        }
        await reschedule()
        Log.write("Notiser: \(reminders.count) städpåminnelser")
    }
}
