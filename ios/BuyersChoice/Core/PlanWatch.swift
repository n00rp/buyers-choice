import BackgroundTasks
import Foundation
import Observation
import UserNotifications

/// En händelse ur bevakning/handelser.json, t.ex. att ett planarbete har gått till samråd.
struct WatchEvent: Decodable, Equatable, Identifiable {
    let id: String
    let typ: String
    let rubrik: String
    let text: String
    let datum: String
    let x: Double?
    let y: Double?
    var fas: String? = nil

    /// Vad den som berörs behöver veta för att kunna påverka planen, enligt stadens beskrivning av planprocessen.
    var advice: String? {
        if typ == "synpunkter" { return "\(text) Lämna dem i tid om du vill kunna överklaga planen senare." }
        guard typ == "nytt_skede", fas == "antagande" else { return nil }
        return "Har du lämnat synpunkter i tid kan du överklaga inom tre veckor från att beslutet om antagande har publicerats."
    }

    var title: String {
        switch typ {
        case "nytt_planarbete": return "Nytt planarbete"
        case "nytt_skede": return "Nytt skede"
        case "synpunkter": return "Öppet för synpunkter"
        case "ny_plan": return "Ny gällande plan"
        default: return "Uppdatering från staden"
        }
    }

    struct File: Decodable { let h: [WatchEvent] }
}

/// En sparad adress som bevakas. Läget sparas så att kontrollen i bakgrunden inte behöver ladda alla adresser.
struct WatchedAddress: Codable, Equatable {
    let key: String
    let label: String
    let e: Double
    let n: Double
}

/// Öppnar en adress när användaren trycker på en notis.
@MainActor
@Observable
final class AppRouter {
    static let shared = AppRouter()
    var openKey: String?
}

/// Notiser om planer nära sparade adresser. Telefonen hämtar händelserna själv och jämför med de sparade
/// adresserna, så ingen server får veta vilka adresser det gäller.
enum PlanWatch {
    static let taskID = "se.buyerschoice.app.bevakning"
    static let radius = 1000.0
    private static var d: UserDefaults { .standard }

    static var isOn: Bool { d.bool(forKey: "bc-watch-on") }

    static var watched: [WatchedAddress] {
        get { d.data(forKey: "bc-watch-list").flatMap { try? JSONDecoder().decode([WatchedAddress].self, from: $0) } ?? [] }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "bc-watch-list") }
    }

    struct Hit: Equatable { let event: WatchEvent; let address: WatchedAddress; let m: Int }

    /// Nya händelser inom radien. En händelse nära flera adresser hör till den närmaste.
    static func hits(_ events: [WatchEvent], near list: [WatchedAddress], seen: Set<String>) -> [Hit] {
        events.filter { !seen.contains($0.id) }.compactMap { ev in
            guard let x = ev.x, let y = ev.y else { return nil }
            let all = list.map { ($0, hypot($0.e - x, $0.n - y)) }
            guard let near = all.min(by: { $0.1 < $1.1 }), near.1 <= radius else { return nil }
            return Hit(event: ev, address: near.0, m: Int(near.1.rounded()))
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
                return (key, "\(first.event.title) nära \(first.address.label)", "\(first.event.rubrik), \(Txt.dist(first.m)) bort." + (first.event.advice.map { " " + $0 } ?? ""))
            }
            return (key, "\(g.count) nyheter nära \(first.address.label)", g.prefix(3).map(\.event.rubrik).joined(separator: ". ") + ".")
        }
    }

    /// Slår på notiserna. Ger false om användaren inte tillåter dem.
    static func turnOn() async -> Bool {
        let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        guard ok else { return false }
        // Det som redan har hänt ska inte ge notiser.
        d.removeObject(forKey: "bc-watch-seen")
        d.set(true, forKey: "bc-watch-on")
        await check()
        schedule()
        return true
    }

    static func turnOff() {
        d.set(false, forKey: "bc-watch-on")
        cancelIfUnused()
    }

    /// Bakgrundskontrollen delas med bygglov, polishändelser, städdagar och bilen och stoppas när alla är avstängda.
    static func cancelIfUnused() {
        guard !isOn, !PoliceWatch.isOn, !PermitWatch.isOn, CleaningWatch.reminders.isEmpty, CarWatch.stored == nil else { return }
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskID)
    }

    /// Ber iOS att väcka appen. När det sker avgör iOS, oftast någon gång per dygn.
    static func schedule() {
        guard isOn || PoliceWatch.isOn || PermitWatch.isOn || !CleaningWatch.reminders.isEmpty || CarWatch.stored != nil else { return }
        let r = BGAppRefreshTaskRequest(identifier: taskID)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 6 * 3600)
        do { try BGTaskScheduler.shared.submit(r) } catch { Log.write("Notiser: kunde inte schemaläggas (\(error))") }
    }

    /// Hämtar händelserna och visar notiser för de nya.
    static func check() async {
        guard isOn, let data = try? await Remote.shared.data("bevakning/handelser.json"),
              let file = try? JSONDecoder().decode(WatchEvent.File.self, from: data) else { return }
        let ids = file.h.map(\.id)
        if let seen = d.stringArray(forKey: "bc-watch-seen") {
            for m in messages(hits(file.h, near: watched, seen: Set(seen))) {
                let c = UNMutableNotificationContent()
                c.title = m.title
                c.body = m.body
                c.sound = .default
                c.userInfo = ["adress": m.key]
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
            }
        }
        d.set(ids, forKey: "bc-watch-seen")
        Log.write("Notiser: \(ids.count) händelser kontrollerade")
    }
}

/// Tar emot tryck på notiser, och visar dem även när appen är öppen.
final class NotificationHandler: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationHandler()

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        if response.actionIdentifier == CarWatch.movedAction {
            Task { @MainActor in
                await CarWatch.shared.moved()
                done()
            }
            return
        }
        let key = response.notification.request.content.userInfo["adress"] as? String
        DispatchQueue.main.async {
            MainActor.assumeIsolated { AppRouter.shared.openKey = key }
            done()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }
}
