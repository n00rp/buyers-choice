import Foundation

/// Solens läge på himlen. Formler ur Astronomical Almanac, noggrannhet omkring 0,01 grader för solens
/// riktning. Ljusets brytning i luften räknas bara med vid upp- och nedgång.
enum Sun {
    struct Position: Equatable {
        /// Grader medurs från norr.
        let azimuth: Double
        /// Grader över horisonten.
        let altitude: Double
    }

    static let zone = TimeZone(identifier: "Europe/Stockholm")!
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }

    static func position(_ date: Date, lat: Double, lon: Double) -> Position {
        let rad = Double.pi / 180
        // Dagar sedan 2000-01-01 kl. 12 UTC.
        let n = date.timeIntervalSince1970 / 86400 + 2_440_587.5 - 2_451_545
        let g = (357.528 + 0.9856003 * n) * rad
        let l = (280.460 + 0.9856474 * n + 1.915 * sin(g) + 0.020 * sin(2 * g)) * rad
        let eps = (23.439 - 0.0000004 * n) * rad
        let ra = atan2(cos(eps) * sin(l), cos(l))
        let dec = asin(sin(eps) * sin(l))
        let gmst = (18.697374558 + 24.06570982441908 * n) * 15
        let h = (gmst + lon) * rad - ra
        let phi = lat * rad
        let alt = asin(sin(phi) * sin(dec) + cos(phi) * cos(dec) * cos(h))
        let az = atan2(-sin(h), tan(dec) * cos(phi) - sin(phi) * cos(h)) / rad
        return Position(azimuth: (az + 360).truncatingRemainder(dividingBy: 360), altitude: alt / rad)
    }

    struct Span: Equatable { var from: Date; var to: Date }

    /// Tider då villkoret gäller under dygnet, på minuten när.
    static func spans(_ day: Date, lat: Double, lon: Double, where test: (Position) -> Bool) -> [Span] {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start)!
        var out: [Span] = []
        var open = false
        var t = start
        while t < end {
            let on = test(position(t, lat: lat, lon: lon))
            if on, !open { out.append(Span(from: t, to: t)) }
            if on { out[out.count - 1].to = t }
            open = on
            t += 60
        }
        return out
    }

    /// Soluppgång och solnedgång: solens överkant vid en fri horisont.
    static func day(_ day: Date, lat: Double, lon: Double) -> Span? {
        spans(day, lat: lat, lon: lon) { $0.altitude > -0.833 }.first
    }

    /// När solen står framför en fasad som vetter mot `facing` grader.
    static func facade(_ day: Date, facing: Double, lat: Double, lon: Double) -> [Span] {
        spans(day, lat: lat, lon: lon) { p in
            let d = abs((p.azimuth - facing + 540).truncatingRemainder(dividingBy: 360) - 180)
            return p.altitude > 0 && d < 90
        }
    }

    static func time(_ d: Date) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d.%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

/// Väderstreck som en fasad, balkong eller uteplats kan vetta mot.
enum Facing: Int, CaseIterable, Identifiable, Codable {
    case n = 0, no = 45, o = 90, so = 135, s = 180, sv = 225, v = 270, nv = 315
    var id: Int { rawValue }
    var name: String {
        switch self {
        case .n: return "norr"
        case .no: return "nordost"
        case .o: return "öster"
        case .so: return "sydost"
        case .s: return "söder"
        case .sv: return "sydväst"
        case .v: return "väster"
        case .nv: return "nordväst"
        }
    }

    /// Närmaste väderstreck till en riktning.
    static func nearest(_ azimuth: Double) -> Facing {
        Facing(rawValue: Int((azimuth / 45).rounded()) % 8 * 45) ?? .n
    }
}
