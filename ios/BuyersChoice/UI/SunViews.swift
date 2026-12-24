import MapKit
import SwiftUI

/// Solens väg över adressen en vald dag, ritad ovanpå en flygbild med norr uppåt.
struct SunSection: View {
    let address: Address
    @Environment(UserStore.self) private var user
    @State private var day = Day.idag
    @State private var hour = 14.0

    private enum Day: String, CaseIterable, Identifiable {
        case idag, mars, juni, december
        var id: String { rawValue }
        var title: String {
            switch self {
            case .idag: return "I dag"
            case .mars: return "21 mars"
            case .juni: return "21 juni"
            case .december: return "21 dec"
            }
        }
        var date: Date {
            let cal = Sun.calendar, now = Date()
            let y = cal.component(.year, from: now)
            func d(_ m: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: 21, hour: 12))! }
            switch self {
            case .idag: return now
            case .mars: return d(3)
            case .juni: return d(6)
            case .december: return d(12)
            }
        }
    }

    var body: some View {
        let c = address.coordinate
        let facing = user.facing(address.key)
        let start = Sun.calendar.startOfDay(for: day.date)
        // Klockslaget sätts med kalendern, så att det stämmer även dagen då klockan ställs om.
        let time = Sun.calendar.date(bySettingHour: Int(hour), minute: Int((hour * 60).rounded()) % 60, second: 0, of: start) ?? start
        let sun = Sun.position(time, lat: c.latitude, lon: c.longitude)
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Solläge", lead: "Var solen står på himlen över adressen. Välj åt vilket håll balkongen, uteplatsen eller fönstren vetter.")
            Card {
                Picker("Dag", selection: $day) { ForEach(Day.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented)
                ZStack {
                    Map(initialPosition: .camera(MapCamera(centerCoordinate: c, distance: 380)), interactionModes: [])
                        .mapStyle(.imagery)
                        .allowsHitTesting(false)
                    Color.black.opacity(0.25)
                    SunDial(path: path(start, c), sun: sun, facing: facing)
                }
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(status(time, sun))

                Text(status(time, sun)).font(BCFont.medium(15)).foregroundStyle(Theme.text).monospacedDigit()
                Slider(value: $hour, in: 0...23.75, step: 0.25).tint(Theme.accent)
                    .accessibilityLabel("Klockslag").accessibilityValue(Sun.time(time))
                if let d = Sun.day(day.date, lat: c.latitude, lon: c.longitude) {
                    Text("Solen går upp \(Sun.time(d.from)) och ner \(Sun.time(d.to)).").font(BCFont.small).foregroundStyle(Theme.muted).monospacedDigit()
                }
                Hairline()
                HStack {
                    Text("Vetter mot").font(BCFont.semibold(15)).foregroundStyle(Theme.text)
                    Spacer()
                    Picker("Vetter mot", selection: Binding(get: { facing }, set: { user.setFacing($0, for: address.key) })) {
                        Text("Välj").tag(Facing?.none)
                        ForEach(Facing.allCases) { Text($0.name).tag(Facing?.some($0)) }
                    }
                    .tint(Theme.accent)
                }
                if let facing {
                    Text(facadeText(facing, c)).font(BCFont.body(15)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true).monospacedDigit()
                }
                SourceText("Beräknat ur solens läge, svensk tid. Hus, träd, berg och balkongtak som skuggar räknas inte med, så besök helst bostaden den tid på dagen du vill ha sol. Flygbild: Apple Maps.")
            }
        }
        .onAppear {
            #if DEBUG
            if let f = UserDefaults.standard.string(forKey: "uiSol"), let v = Int(f), facing == nil {
                day = .juni
                hour = 17
                user.setFacing(Facing(rawValue: v), for: address.key)
            }
            #endif
        }
    }

    private func path(_ start: Date, _ c: CLLocationCoordinate2D) -> [Sun.Position] {
        stride(from: 0.0, through: 24 * 3600, by: 600).map { Sun.position(start.addingTimeInterval($0), lat: c.latitude, lon: c.longitude) }
            .filter { $0.altitude > 0 }
    }

    private func status(_ t: Date, _ s: Sun.Position) -> String {
        s.altitude > 0
            ? "Klockan \(Sun.time(t)) står solen i \(Facing.nearest(s.azimuth).name), \(Int(s.altitude.rounded()))° över horisonten."
            : "Klockan \(Sun.time(t)) är solen nere."
    }

    private func facadeText(_ f: Facing, _ c: CLLocationCoordinate2D) -> String {
        let spans = Sun.facade(day.date, facing: Double(f.rawValue), lat: c.latitude, lon: c.longitude)
        guard !spans.isEmpty else { return "Solen når inte en sida mot \(f.name) den här dagen." }
        let t = spans.map { "\(Sun.time($0.from))–\(Sun.time($0.to))" }.joined(separator: " och ")
        return "Solen kan nå en sida mot \(f.name) \(t), om inget skuggar."
    }
}

/// Himlen sedd uppifrån: horisonten är cirkelns kant och rakt upp är mitten.
private struct SunDial: View {
    let path: [Sun.Position]
    let sun: Sun.Position
    let facing: Facing?

    var body: some View {
        Canvas { ctx, size in
            let mid = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = min(size.width, size.height) / 2 - 30
            func at(_ azimuth: Double, _ radius: CGFloat) -> CGPoint {
                let a = azimuth * .pi / 180
                return CGPoint(x: mid.x + radius * CGFloat(sin(a)), y: mid.y - radius * CGFloat(cos(a)))
            }
            func point(_ p: Sun.Position) -> CGPoint { at(p.azimuth, r * CGFloat((90 - p.altitude) / 90)) }

            if let facing {
                var half = Path()
                half.move(to: mid)
                for d in stride(from: -90.0, through: 90, by: 5) { half.addLine(to: at(Double(facing.rawValue) + d, r)) }
                half.closeSubpath()
                ctx.fill(half, with: .color(.white.opacity(0.22)))
            }
            ctx.stroke(Path(ellipseIn: CGRect(x: mid.x - r, y: mid.y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.8)), lineWidth: 1.5)
            for (name, a) in [("N", 0.0), ("Ö", 90), ("S", 180), ("V", 270)] {
                ctx.draw(Text(name).font(BCFont.semibold(15)).foregroundStyle(.white), at: at(a, r + 15))
            }
            var arc = Path()
            var last: Double?
            for p in path {
                // Runt midnattssol kan banan delas i två delar.
                if let l = last, abs(l - p.azimuth) < 30 { arc.addLine(to: point(p)) } else { arc.move(to: point(p)) }
                last = p.azimuth
            }
            ctx.stroke(arc, with: .color(Color(hex: 0xF4C95D)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            if sun.altitude > 0 {
                let s = point(sun)
                var ray = Path()
                ray.move(to: mid)
                ray.addLine(to: at(sun.azimuth, r))
                ctx.stroke(ray, with: .color(.white.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                ctx.fill(Path(ellipseIn: CGRect(x: s.x - 11, y: s.y - 11, width: 22, height: 22)), with: .color(Color(hex: 0xF4C95D)))
                ctx.stroke(Path(ellipseIn: CGRect(x: s.x - 11, y: s.y - 11, width: 22, height: 22)), with: .color(.white), lineWidth: 2)
            }
            ctx.fill(Path(ellipseIn: CGRect(x: mid.x - 5, y: mid.y - 5, width: 10, height: 10)), with: .color(.white))
        }
    }
}
