import CoreLocation
import MapKit

/// En plats användaren vill veta restiden till, t.ex. jobbet. Gäller för alla adresser.
struct TravelPlace: Codable, Equatable, Identifiable {
    var id = UUID()
    var namn: String
    var adress: String
    var lat: Double
    var lon: Double
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}

/// Restider i minuter. nil när Apple Maps inte har någon tid för färdsättet.
struct TravelTime: Equatable {
    var transit: Int?
    var car: Int?
    var walk: Int?
    var isEmpty: Bool { transit == nil && car == nil && walk == nil }
}

enum Travel {
    /// Nästa tisdag eller onsdag klockan 8 som inte är helgdag. De rörliga helgerna infaller aldrig de dagarna.
    static func departure(after now: Date = Date()) -> Date {
        let cal = Sun.calendar
        var d = cal.date(bySettingHour: 8, minute: 0, second: 0, of: now)!
        func usual(_ d: Date) -> Bool {
            let c = cal.dateComponents([.month, .day, .weekday], from: d)
            let holidays = [[1, 1], [1, 6], [5, 1], [6, 6], [12, 24], [12, 25], [12, 26], [12, 31]]
            return (c.weekday == 3 || c.weekday == 4) && !holidays.contains([c.month ?? 0, c.day ?? 0])
        }
        while d <= now || !usual(d) {
            d = cal.date(bySettingHour: 8, minute: 0, second: 0, of: cal.date(byAdding: .day, value: 1, to: d)!)!
        }
        return d
    }

    static func minutes(_ s: TimeInterval) -> Int { max(1, Int((s / 60).rounded())) }

    static func text(_ m: Int) -> String {
        m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    @MainActor private static var cache: [String: TravelTime] = [:]

    /// Frågar Apple Maps. Tider som hämtats sparas så länge appen är öppen.
    @MainActor static func times(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D, at date: Date) async -> TravelTime {
        let key = "\(a.latitude),\(a.longitude),\(b.latitude),\(b.longitude),\(date.timeIntervalSince1970)"
        if let c = cache[key] { return c }
        var t = TravelTime()
        t.transit = await eta(a, b, .transit, date)
        t.car = await eta(a, b, .automobile, date)
        t.walk = await eta(a, b, .walking, date)
        if !t.isEmpty { cache[key] = t }
        return t
    }

    @MainActor private static func eta(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D, _ type: MKDirectionsTransportType, _ date: Date) async -> Int? {
        let r = MKDirections.Request()
        r.source = MKMapItem(placemark: MKPlacemark(coordinate: a))
        r.destination = MKMapItem(placemark: MKPlacemark(coordinate: b))
        r.transportType = type
        r.departureDate = date
        do {
            return minutes(try await MKDirections(request: r).calculateETA().expectedTravelTime)
        } catch {
            Log.write("Restid: \(type.rawValue) saknas (\((error as NSError).code))")
            return nil
        }
    }

    /// Sträckan i Apple Maps med kollektivtrafik.
    static func mapsURL(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> URL {
        URL(string: "https://maps.apple.com/?saddr=\(a.latitude),\(a.longitude)&daddr=\(b.latitude),\(b.longitude)&dirflg=r")!
    }
}
