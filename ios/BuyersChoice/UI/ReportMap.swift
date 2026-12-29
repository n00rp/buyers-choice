import SwiftUI
import MapKit

// MARK: - Utseende per lager

extension MapLayer {
    var color: Color {
        switch self {
        case .planerat: return Theme.future
        case .planarbete: return Theme.ongoing
        case .bygglov: return Theme.accent
        case .skola: return Theme.school
        case .forskola: return Theme.preschool
        case .butik: return Theme.shop
        case .hallplats: return Theme.stop
        case .parkering: return Theme.plan
        case .boende: return Color(hex: 0x4A6FA5)
        case .stad: return Color(hex: 0x6B7F2A)
        case .oversvamning: return Color(hex: 0x2B6CB0)
        case .skyfall: return Color(hex: 0x3D94B8)
        case .buller: return Color(hex: 0x6D4C82)
        case .ebh: return Color(hex: 0x7A5C43)
        case .strandskydd: return Color(hex: 0x2F8A86)
        case .ri_kultur: return Color(hex: 0xA0627A)
        case .polis: return Color(hex: 0x3D4A66)
        }
    }

    var symbol: String {
        switch self {
        case .planerat: return "square.dashed"
        case .planarbete: return "doc.text.fill"
        case .bygglov: return "house.fill"
        case .skola: return "graduationcap.fill"
        case .forskola: return "teddybear.fill"
        case .butik: return "cart.fill"
        case .hallplats: return "bus.fill"
        case .parkering: return "parkingsign"
        case .boende: return "car.fill"
        case .stad: return "calendar"
        case .oversvamning: return "water.waves"
        case .skyfall: return "cloud.rain.fill"
        case .buller: return "speaker.wave.2.fill"
        case .ebh: return "testtube.2"
        case .strandskydd: return "beach.umbrella.fill"
        case .ri_kultur: return "building.columns.fill"
        case .polis: return "shield.fill"
        }
    }

    /// Vit markering med färgad kant, så att det planerade skiljer sig från det som finns.
    var outlined: Bool { self == .planerat || self == .bygglov }

    func title(_ K: Kommun, _ info: MapInfo?) -> String {
        switch self {
        case .planerat: return K.has(.op) ? "Planerat enligt översiktsplanen" : K.lazy ? "Planer och projekt" : "Samhällsbyggnadsprojekt"
        case .planarbete: return K.has(.planarbete) ? "Planarbete och pågående byggen" : "Planarbete i Göteborg"
        case .bygglov: return "Bygglov"
        case .skola: return "Grundskolor"
        case .forskola: return "Förskolor"
        case .butik: return "Livsmedelsbutiker"
        case .hallplats: return "Hållplatser"
        case .parkering: return "Parkeringar"
        case .boende: return "Boendeparkering"
        case .stad: return "Städdagar"
        case .polis: return "Polisens händelser"
        default: return info?.layers[rawValue]?.title ?? rawValue
        }
    }

    /// Hur långt från adressen lagret visas, eller vad det visar.
    func about(_ info: MapInfo?) -> String {
        switch self {
        case .planerat, .planarbete: return "Inom 1,5 km"
        case .bygglov: return "Inom 500 m"
        case .skola, .forskola, .butik, .hallplats: return "Inom 1,1 km"
        case .parkering: return "Med pris och längsta tid, inom 400 m"
        case .boende: return "Med område och taxa, inom 400 m"
        case .stad: return "Gator med städtider, inom 400 m"
        case .polis: return "Ungefärlig plats, inom 1 km eller i samma stadsdel"
        default: return info?.layers[rawValue]?.text ?? ""
        }
    }
}

extension MapGroup {
    var symbol: String {
        switch self {
        case .bygge: return "hammer.fill"
        case .vardag: return "graduationcap.fill"
        case .parkering: return "parkingsign"
        case .risk: return "water.waves"
        case .polis: return "shield.fill"
        }
    }

    var color: Color {
        switch self {
        case .bygge: return Theme.future
        case .vardag: return Theme.school
        case .parkering: return Theme.plan
        case .risk: return Color(hex: 0x2B6CB0)
        case .polis: return Color(hex: 0x3D4A66)
        }
    }
}

// MARK: - Det som ritas

/// Allt som kan visas på kartan runt en adress. Filtret väljer vad som ritas.
struct MapLayers {
    /// Något planerat: ytor och linjer ur översiktsplanen eller kommunens projekt.
    struct Shape: Identifiable {
        let id: String
        let item: FutureItem
        let polygons: [[CLLocationCoordinate2D]]
        let lines: [[CLLocationCoordinate2D]]
    }
    struct Stripe: Identifiable {
        let id: String
        let layer: MapLayer
        let coordinates: [CLLocationCoordinate2D]
    }
    struct Area: Identifiable {
        let id: String
        let layer: MapLayer
        let polygon: MKPolygon
        let opacity: Double
    }

    let crs: Int
    var markers: [MapMarker] = []
    var shapes: [Shape] = []
    var stripes: [Stripe] = []
    var areas: [Area] = []

    var works: [String: PlanWorkItem] = [:]
    var permits: [String: PermitItem] = [:]
    var police: [String: PoliceItem] = [:]
    var spots: [String: ParkingNear.Spot] = [:]
    var cleaning: [String: ParkingNear.Cleaning] = [:]
    var tile: [String: TileShape] = [:]

    func coordinate(_ e: Double, _ n: Double) -> CLLocationCoordinate2D { Sweref.toWGS84(e: e, n: n, crs: crs) }

    private func path(_ r: [Double]) -> [CLLocationCoordinate2D] {
        stride(from: 0, to: r.count - 1, by: 2).map { coordinate(r[$0], r[$0 + 1]) }
    }

    @MainActor
    init(model: ReportModel, store: DataStore) {
        let a = model.address, K = store.kommun(a), S = store.service(a)
        crs = K.crs

        func add(_ list: [Nearby], _ layer: MapLayer, _ sub: (Place) -> String) {
            for x in list {
                // Skolor nära kommungränsen kan ha ett annat koordinatsystem.
                let p = x.place.crs == crs ? (e: x.place.e, n: x.place.n) : Sweref.fromWGS84(x.place.coordinate, crs: crs)
                markers.append(MapMarker(id: x.place.id, layer: layer, title: x.place.name, sub: sub(x.place), m: x.m, e: p.e, n: p.n))
            }
        }
        add(store.nearby(S.shops, to: a, limit: 40, within: 1100), .butik) { _ in "Livsmedelsbutik" }
        add(store.nearby(S.preschools, to: a, limit: 60, within: 1100), .forskola) { _ in "Förskola" }
        add(store.nearby(S.schools, to: a, limit: 40, within: 1100) { $0.level == "gr" }, .skola) { "Grundskola" + ($0.grades.isEmpty ? "" : " " + $0.grades) }
        if K.has(.stops) { add(store.nearby(S.stops, to: a, limit: 40, within: 1100), .hallplats) { _ in "Hållplats" } }

        // Planarbeten, bygglov, polishändelser och parkeringar har alltid Göteborgs koordinatsystem, som är samma för Partille.
        for w in model.workItems() {
            let id = "w:" + w.id
            works[id] = w
            markers.append(MapMarker(id: id, layer: .planarbete, title: w.work.namn, sub: w.isBuilding ? "Pågående bygge" : "Planarbete",
                                     m: w.m, e: w.work.e, n: w.work.n, building: w.isBuilding))
        }
        for b in model.permitItems() {
            let id = "b:" + b.id
            permits[id] = b
            markers.append(MapMarker(id: id, layer: .bygglov, title: b.place, sub: b.permit.atgard, m: b.m, e: b.permit.e, n: b.permit.n))
        }
        for p in PoliceItem.near(a, data: model.police) {
            let id = "p:\(p.id)"
            police[id] = p
            markers.append(MapMarker(id: id, layer: .polis, title: p.event.typ, sub: "\(p.event.plats), \(p.event.timeText)", m: p.m, e: p.event.e, n: p.event.n))
        }
        addParking(model)
        addFuture(model, K)
        addTile(model)
    }

    @MainActor
    private mutating func addParking(_ model: ReportModel) {
        guard let data = model.parkingData, let near = model.parking else { return }
        let a = model.address
        func m(_ lines: [[Double]]) -> Int? {
            let d = ParkingData.distance(lines, e: a.e, n: a.n)
            return d <= ParkingNear.radius ? Int(d.rounded()) : nil
        }
        // En markering per zon och gata räcker, på den närmaste platsen.
        var nearest: [String: Int] = [:]
        for s in data.spots {
            guard let d = m(s.lines), let p = MapLayers.middle(s.lines) else { continue }
            if s.kind != .boende {
                let id = "s:\(s.id)"
                spots[id] = ParkingNear.Spot(spot: s, m: d)
                markers.append(MapMarker(id: id, layer: .parkering, title: s.name, sub: s.priceText, m: d, e: p.e, n: p.n))
            }
            if let zone = s.zone {
                stripe("z:\(s.id)", .boende, s.lines)
                let key = zone + "|" + s.name
                if let old = nearest[key], old <= d { continue }
                if nearest[key] != nil { markers.removeAll { $0.layer == .boende && $0.title == "\(zone), \(s.name)" } }
                nearest[key] = d
                markers.append(MapMarker(id: "z:\(s.id)", layer: .boende, title: "\(zone), \(s.name)", sub: "Boendeparkering", m: d, e: p.e, n: p.n, label: zone))
            }
        }
        for c in near.cleaning {
            guard let p = MapLayers.middle(c.lines) else { continue }
            let id = "c-" + c.id
            cleaning[id] = c
            markers.append(MapMarker(id: id, layer: .stad, title: c.street, sub: c.text, m: c.m, e: p.e, n: p.n))
            stripe(id, .stad, c.lines)
        }
    }

    private mutating func stripe(_ id: String, _ layer: MapLayer, _ lines: [[Double]]) {
        for (i, l) in lines.enumerated() where l.count >= 4 {
            stripes.append(Stripe(id: "\(id)-\(i)", layer: layer, coordinates: path(l)))
        }
    }

    /// Mitten av den första linjen, eller punkten.
    static func middle(_ lines: [[Double]]) -> (e: Double, n: Double)? {
        guard let l = lines.first, l.count >= 2 else { return nil }
        if l.count == 4 { return ((l[0] + l[2]) / 2, (l[1] + l[3]) / 2) }
        let i = l.count / 4 * 2
        return (l[i], l[i + 1])
    }

    @MainActor
    private mutating func addFuture(_ model: ReportModel, _ K: Kommun) {
        guard let row = model.row, let fut = model.future else { return }
        let conv: ([Double]) -> CLLocationCoordinate2D = { Sweref.toWGS84(e: $0.first ?? 0, n: $0.count > 1 ? $0[1] : 0, crs: K.crs) }
        for (i, (id, m)) in row.framtid.enumerated() where fut.features.indices.contains(id) {
            let f = fut.features[id]
            guard let g = f.geometry else { continue }
            var polys: [[[Double]]] = [], lines: [[[Double]]] = [], point: [Double]?
            switch g {
            case .point(let p): point = p
            case .line(let l): lines = [l]
            case .multiLine(let ls): lines = ls
            case .polygon(let rings): polys = Array(rings.prefix(1))
            case .multiPolygon(let ps): polys = ps.compactMap(\.first)
            }
            // Markeringen sitter mitt i den första ytan, på den längsta linjen eller i punkten.
            if let p = polys.first, !p.isEmpty {
                var e = 0.0, n = 0.0
                for q in p where q.count >= 2 { e += q[0]; n += q[1] }
                point = [e / Double(p.count), n / Double(p.count)]
            } else if let l = lines.max(by: { $0.count < $1.count }), !l.isEmpty {
                point = l[l.count / 2]
            }
            guard let point, point.count >= 2 else { continue }
            let item = FutureItem(id: "\(id)-\(i)", feature: f, m: m, isProject: !K.has(.op))
            let sid = "f:\(id)-\(i)"
            shapes.append(Shape(id: sid, item: item, polygons: polys.map { $0.map(conv) }, lines: lines.map { $0.map(conv) }))
            markers.append(MapMarker(id: sid, layer: .planerat, title: f.title, sub: f.k, m: m, e: point[0], n: point[1]))
        }
    }

    @MainActor
    private mutating func addTile(_ model: ReportModel) {
        let a = model.address
        for s in model.mapTile?.shapes ?? [] {
            tile[s.id] = s
            for (i, p) in s.points.enumerated() {
                let m = Int(hypot(p[0] - a.e, p[1] - a.n).rounded())
                markers.append(MapMarker(id: i == 0 ? s.id : "\(s.id):\(i)", layer: s.layer, title: s.name, sub: s.detail, m: m, e: p[0], n: p[1]))
            }
            stripe(s.id, s.layer, s.lines)
            for (i, rings) in s.areas.enumerated() {
                func poly(_ r: [Double], _ inner: [MKPolygon]) -> MKPolygon {
                    let c = path(r)
                    return MKPolygon(coordinates: c, count: c.count, interiorPolygons: inner)
                }
                let holes = rings.dropFirst().map { poly($0, []) }
                areas.append(Area(id: "\(s.id):\(i)", layer: s.layer, polygon: poly(rings[0], Array(holes)), opacity: MapLayers.opacity(s)))
            }
        }
    }

    /// Högre ljudnivå ritas mörkare. Övriga ytor har samma ton.
    private static func opacity(_ s: TileShape) -> Double {
        guard s.layer == .buller else { return s.layer == .oversvamning ? 0.32 : 0.18 }
        return s.name.hasPrefix("över") ? 0.55 : s.name.hasPrefix("60") ? 0.38 : 0.20
    }

    /// Ytorna och linjerna ur kartrutorna som ligger vid en punkt.
    func tileHits(_ c: CLLocationCoordinate2D, tolerance: Double, on: Set<MapLayer>) -> [TileShape] {
        let p = Sweref.fromWGS84(c, crs: crs)
        return tile.values.filter { s in
            on.contains(s.layer) && (s.contains(e: p.e, n: p.n) || (!s.lines.isEmpty && ParkingData.distance(s.lines, e: p.e, n: p.n) < tolerance))
        }
        .sorted { ($0.layer.rawValue, $0.id) < ($1.layer.rawValue, $1.id) }
    }
}

// MARK: - Kartan

struct ReportMapView: View {
    let model: ReportModel
    var interactive: Bool
    @Binding var selected: String?
    /// Ytor vid senaste trycket, till exempel buller och översvämning på samma plats.
    @Binding var areas: [TileShape]
    /// Markeringar på samma ställe, när en siffra inte går att zooma isär.
    @Binding var stack: [MapMarker]
    let layers: MapLayers?
    @Environment(UserStore.self) private var user
    @State private var position: MapCameraPosition = .automatic
    /// Kartans bredd i meter och på skärmen. Avgör hur tätt markeringar slås ihop.
    @State private var camera: Camera
    /// Skalan i steg. Kartan ritas bara om när den ändras, inte vid varje liten rörelse.
    @State private var step = 0
    @State private var clusters: [MapCluster] = []

    init(model: ReportModel, layers: MapLayers?, interactive: Bool, selected: Binding<String?> = .constant(nil), areas: Binding<[TileShape]> = .constant([]),
         stack: Binding<[MapMarker]> = .constant([])) {
        self.model = model
        self.layers = layers
        self.interactive = interactive
        self._selected = selected
        self._areas = areas
        self._stack = stack
        let d = interactive ? 1400.0 : 1300.0
        let cam = Camera(meters: d)
        _camera = State(initialValue: cam)
        _step = State(initialValue: cam.step)
        _position = State(initialValue: .region(MKCoordinateRegion(center: model.address.coordinate, latitudinalMeters: d, longitudinalMeters: d)))
    }

    private var on: Set<MapLayer> { user.map.on }

    /// Ligger utanför vyns tillstånd, så att ytorna inte ritas om när kartan flyttas.
    private final class Camera {
        var meters: Double
        var width: Double = 390
        init(meters: Double) { self.meters = meters }
        var metersPerPoint: Double { meters / max(width, 1) }
        var step: Int { Int((log2(max(metersPerPoint, 0.01)) * 3).rounded()) }
    }

    var body: some View {
        MapReader { proxy in
            map
                .onTapGesture(coordinateSpace: .local) { pt in
                    guard interactive, let layers else { return }
                    tapped(pt, layers, proxy)
                }
        }
        .background(GeometryReader { g in
            Color.clear
                .onAppear { camera.width = g.size.width; step = camera.step }
                .onChange(of: g.size.width) { camera.width = $1; step = camera.step }
        })
        .onChange(of: ClusterKey(on: on, selected: selected, step: step, count: layers?.markers.count ?? 0), initial: true) { recluster() }
    }

    private struct ClusterKey: Equatable { let on: Set<MapLayer>; let selected: String?; let step: Int; let count: Int }

    private func recluster() {
        guard let layers else { clusters = []; return }
        let shown = layers.markers.filter { on.contains($0.layer) }
        // Minst så här många punkter mellan två markeringar på skärmen.
        clusters = MapCluster.build(shown, radius: pow(2, Double(step) / 3) * (interactive ? 46 : 58), selected: selected)
        Log.write("Karta: \(shown.count) markeringar i \(clusters.count) grupper")
    }

    private var map: some View {
        Map(position: $position, interactionModes: interactive ? .all : [], selection: $selected) {
            if let layers {
                surfaces(layers)
                if on.contains(.planerat) {
                    ForEach(layers.shapes) { s in planned(s) }
                }
                marks(layers)
            }
            Annotation(model.address.label, coordinate: model.address.coordinate, anchor: .center) {
                ZStack {
                    Circle().fill(Theme.dark.opacity(0.10)).frame(width: 34, height: 34)
                    Circle().fill(Theme.dark).frame(width: 16, height: 16).overlay(Circle().stroke(.white, lineWidth: 2.5))
                }
            }
            .annotationTitles(.visible)
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: false))
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        .onMapCameraChange(frequency: .onEnd) { ctx in
            let r = ctx.region
            camera.meters = r.span.longitudeDelta * 111_320 * cos(r.center.latitude * .pi / 180)
            if step != camera.step { step = camera.step }
        }
        .onChange(of: selected) { _, id in select(id) }
    }

    /// Ytor och linjer ur Miljö och risk, och gatorna under Parkering.
    @MapContentBuilder
    private func surfaces(_ layers: MapLayers) -> some MapContent {
        ForEach(layers.areas.filter { on.contains($0.layer) }) { a in
            MapPolygon(a.polygon).foregroundStyle(a.layer.color.opacity(a.opacity))
        }
        ForEach(layers.stripes.filter { on.contains($0.layer) }) { s in
            MapPolyline(coordinates: s.coordinates)
                .stroke(s.layer.color.opacity(0.75), style: StrokeStyle(lineWidth: s.layer == .skyfall ? 3 : 4, lineCap: .round))
        }
    }

    @MapContentBuilder
    private func marks(_ layers: MapLayers) -> some MapContent {
        if let id = selected, let p = layers.police[id] {
            MapCircle(center: layers.coordinate(p.event.e, p.event.n), radius: max(p.event.r, 100))
                .foregroundStyle(MapLayer.polis.color.opacity(0.12))
                .stroke(MapLayer.polis.color.opacity(0.6), style: StrokeStyle(lineWidth: 1.5))
        }
        ForEach(clusters) { c in
            Annotation(c.markers[0].title, coordinate: layers.coordinate(c.markers[0].e, c.markers[0].n), anchor: .center) {
                if c.markers.count == 1 {
                    MarkerBadge(marker: c.markers[0], selected: selected == c.id)
                } else {
                    ClusterBadge(cluster: c, selected: selected == c.id)
                }
            }
            // Namnet står i rutan under kartan.
            .annotationTitles(.hidden)
            .tag(c.id)
        }
    }

    @MapContentBuilder
    private func planned(_ s: MapLayers.Shape) -> some MapContent {
        let on = selected == s.id
        ForEach(Array(s.polygons.enumerated()), id: \.offset) { _, p in
            MapPolygon(coordinates: p)
                .foregroundStyle(Theme.future.opacity(on ? 0.28 : 0.08))
                .stroke(Theme.future.opacity(on ? 1 : 0.7), style: StrokeStyle(lineWidth: on ? 3 : 1.2, dash: on ? [] : [5, 4]))
        }
        ForEach(Array(s.lines.enumerated()), id: \.offset) { _, l in
            MapPolyline(coordinates: l)
                .stroke(Theme.future.opacity(on ? 1 : 0.8), style: StrokeStyle(lineWidth: on ? 5 : 2.5, lineCap: .round, dash: on ? [] : [6, 5]))
        }
    }

    /// En siffra zoomar in tills markeringarna går isär. Ligger de på samma ställe visas de som en lista.
    private func select(_ id: String?) {
        guard interactive, let layers else { return }
        stack = []
        guard let id else { return }
        areas = []
        if let c = clusters.first(where: { $0.id == id }), c.markers.count > 1 {
            if c.spread > 15, camera.meters > 250 {
                selected = nil
                move(to: (c.e, c.n), meters: max(200, min(camera.meters * 0.6, c.spread * 5)), layers)
            } else {
                stack = c.markers
            }
            return
        }
        // Flytta kartan så att det valda hamnar ovanför rutan med sammanfattningen.
        if let m = layers.markers.first(where: { $0.id == id }) {
            let d = min(camera.meters, 1600)
            move(to: (m.e, m.n - d * 0.35), meters: d, layers)
        }
    }

    private func move(to p: (e: Double, n: Double), meters d: Double, _ layers: MapLayers) {
        withAnimation(.easeInOut(duration: 0.35)) {
            position = .region(MKCoordinateRegion(center: layers.coordinate(p.e, p.n), latitudinalMeters: d, longitudinalMeters: d))
        }
    }

    /// Ett tryck bredvid markeringarna: det planerade som ligger där, annars ytorna ur Miljö och risk.
    private func tapped(_ pt: CGPoint, _ layers: MapLayers, _ proxy: MapProxy) {
        // Tryck på en markering hanteras av kartan själv.
        let near = clusters.contains { c in
            proxy.convert(layers.coordinate(c.markers[0].e, c.markers[0].n), to: .local).map { hypot($0.x - pt.x, $0.y - pt.y) < 22 } ?? false
        }
        if near { return }
        if on.contains(.planerat), let hit = hitShape(at: pt, layers: layers, proxy: proxy) {
            withAnimation(.easeOut(duration: 0.2)) { selected = hit }
            return
        }
        guard let c = proxy.convert(pt, from: .local) else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            selected = nil
            areas = layers.tileHits(c, tolerance: camera.metersPerPoint * 14, on: on)
        }
    }

    /// Vilken planerad yta eller linje som ligger under en tryckning.
    private func hitShape(at pt: CGPoint, layers: MapLayers, proxy: MapProxy) -> String? {
        func screen(_ c: CLLocationCoordinate2D) -> CGPoint? { proxy.convert(c, to: .local) }
        // Linjer först (de ligger ofta ovanpå ytor), inom 16 punkter.
        for s in layers.shapes {
            for l in s.lines {
                let ps = l.compactMap(screen)
                for i in ps.indices.dropFirst() where segmentDistance(pt, ps[i - 1], ps[i]) < 16 { return s.id }
            }
        }
        // Minsta ytan som innehåller punkten, så att en liten yta inuti en stor går att välja.
        var best: (String, CGFloat)?
        for s in layers.shapes {
            for poly in s.polygons {
                let ps = poly.compactMap(screen)
                guard ps.count > 2 else { continue }
                var path = Path(); path.addLines(ps); path.closeSubpath()
                if path.contains(pt) {
                    let b = path.boundingRect, area = b.width * b.height
                    if best == nil || area < best!.1 { best = (s.id, area) }
                }
            }
        }
        return best?.0
    }

    private func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

// MARK: - Markeringar

struct MarkerBadge: View {
    let marker: MapMarker
    var selected = false

    var body: some View {
        BadgeIcon(layer: marker.layer, symbol: marker.building ? "hammer.fill" : nil, color: marker.building ? Theme.accent : nil,
                  label: marker.label, size: selected ? 30 : 22, filled: selected || !marker.layer.outlined)
            .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
            .accessibilityLabel("\(marker.sub), \(marker.title)")
    }
}

/// Lagrets symbol i en cirkel, eller en kort text i en kapsel.
struct BadgeIcon: View {
    let layer: MapLayer
    var symbol: String? = nil
    var color: Color? = nil
    var label: String? = nil
    var size: CGFloat = 22
    var filled = true

    var body: some View {
        let c = color ?? layer.color
        Group {
            if let label {
                Text(label).font(.system(size: size * 0.5, weight: .bold)).padding(.horizontal, 5)
            } else {
                Image(systemName: symbol ?? layer.symbol).font(.system(size: size * 0.46, weight: .semibold))
            }
        }
        .foregroundStyle(filled ? Color.white : c)
        .frame(minWidth: size, minHeight: size, maxHeight: size)
        .background(filled ? c : Color.white, in: Capsule())
        .overlay(Capsule().stroke(filled ? Color.white : c, lineWidth: 1.5))
    }
}

struct ClusterBadge: View {
    let cluster: MapCluster
    var selected = false

    var body: some View {
        let c = cluster.group?.color ?? Theme.dark
        let size: CGFloat = cluster.markers.count > 9 ? 36 : 30
        Text("\(cluster.markers.count)")
            .font(.system(size: 13, weight: .bold)).monospacedDigit()
            .foregroundStyle(selected ? Color.white : c)
            .frame(width: size, height: size)
            .background(selected ? c : Color.white, in: Circle())
            .overlay(Circle().stroke(c, lineWidth: 2))
            .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
            .accessibilityLabel("\(cluster.markers.count) markeringar")
            .accessibilityHint("Zoomar in")
    }
}

/// Visar innehållet i sin hela höjd om det får plats, annars i en rullbar ruta på högst 230 punkter.
struct Capped<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            content.background(GeometryReader { g in Color.clear.preference(key: HeightKey.self, value: g.size.height) })
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(max(height, 1), 230))
        .onPreferenceChange(HeightKey.self) { height = $0 }
    }
}

private struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// MARK: - Helskärm

struct FullMapView: View {
    let model: ReportModel
    @Environment(\.dismiss) private var dismiss
    @Environment(DataStore.self) private var store
    @Environment(UserStore.self) private var user
    @State private var layers: MapLayers?
    @State private var selected: String?
    @State private var areas: [TileShape] = []
    @State private var stack: [MapMarker] = []
    @State private var filter = false
    /// Länkar öppnas ovanpå kartan. Rapportens egen webbvy ligger under helskärmskartan och
    /// visades förut först när kartan stängts.
    @State private var safari: URL?

    var body: some View {
        let K = store.kommun(model.address)
        ZStack(alignment: .top) {
            ReportMapView(model: model, layers: layers, interactive: true, selected: $selected, areas: $areas, stack: $stack)
                .ignoresSafeArea()
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                        .frame(width: 40, height: 40).background(.regularMaterial, in: Circle())
                }
                .accessibilityLabel("Stäng kartan")
                Spacer()
            }
            .padding(.horizontal, 16)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                if let layers, detailShown(layers) {
                    detail(layers, K).padding(.horizontal, 16)
                } else if let hint {
                    Text(hint).font(BCFont.small).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16)
                }
                MapFilterBar(available: MapLayer.available(K, info: model.mapInfo)) { filter = true }
                    .padding(.horizontal, 6)
            }
            .padding(.vertical, 14)
            .background(Theme.card.opacity(0.96), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
        }
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == "https" { safari = url; return .handled }
            return .systemAction
        })
        .sheet(item: $safari) { SafariView(url: $0).ignoresSafeArea() }
        .sheet(isPresented: $filter) {
            MapFilterSheet(kommun: K, info: model.mapInfo, counts: counts)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationBackground(Theme.bg)
        }
        .modifier(MapLoader(model: model, layers: $layers))
        .onChange(of: user.map.on) {
            // Det valda försvinner när dess lager stängs av.
            if let id = selected, let m = layers?.markers.first(where: { $0.id == id }), !user.map.on.contains(m.layer) { selected = nil }
            if selected?.hasPrefix("c:") == true { selected = nil }
            areas = areas.filter { user.map.on.contains($0.layer) }
        }
        .task(id: layers == nil) {
            // Skärmbildsskriptet kan välja något på kartan (-uiMap shape, work eller bygglov) eller öppna filtret (-uiMap filter).
            guard let layers, let m = UserDefaults.standard.string(forKey: "uiMap") else { return }
            try? await Task.sleep(for: .milliseconds(600))
            let l: MapLayer? = m == "work" ? .planarbete : m == "bygglov" ? .bygglov : m == "shape" ? .planerat : nil
            if let l { selected = layers.markers.first { $0.layer == l }?.id }
            if m == "filter" { filter = true }
        }
    }

    /// Bara när något behöver sägas, så att kartan får så mycket plats som möjligt.
    private var hint: String? {
        if user.map.on.isEmpty { return "Välj vad kartan ska visa." }
        if model.mapTileFailed, !user.map.on.isDisjoint(with: MapLayer.tiled) { return "Kartlagren under Risker kunde inte hämtas." }
        return nil
    }

    /// Antal markeringar per lager, till filtret.
    private var counts: [MapLayer: Int] {
        Dictionary((layers?.markers ?? []).map { ($0.layer, 1) }, uniquingKeysWith: +)
    }

    private func detailShown(_ layers: MapLayers) -> Bool {
        !areas.isEmpty || layers.markers.contains { $0.id == selected } || !stack.isEmpty
    }

    @ViewBuilder private func detail(_ layers: MapLayers, _ K: Kommun) -> some View {
        if let id = selected, let m = layers.markers.first(where: { $0.id == id }) {
            Capped { one(m, layers, K).id(id) }
        } else if !stack.isEmpty {
            Capped {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(stack.enumerated()), id: \.element.id) { i, m in
                        if i > 0 { Hairline() }
                        Button { selected = m.id } label: { head(m).padding(.vertical, 9).contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                    }
                }
            }
        } else {
            Capped {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(areas) { tile($0, K) }
                }
            }
        }
    }

    private func head(_ m: MapMarker) -> some View {
        HStack(spacing: 10) {
            BadgeIcon(layer: m.layer, symbol: m.building ? "hammer.fill" : nil, color: m.building ? Theme.accent : nil, label: m.label,
                      filled: !m.layer.outlined)
            VStack(alignment: .leading, spacing: 2) {
                Text(m.title).font(BCFont.semibold(16)).foregroundStyle(Theme.text)
                Text(m.sub.isEmpty ? "\(Txt.dist(m.m)) från adressen" : "\(m.sub) · \(Txt.dist(m.m)) från adressen")
                    .font(BCFont.small).foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func one(_ m: MapMarker, _ layers: MapLayers, _ K: Kommun) -> some View {
        if let s = layers.shapes.first(where: { $0.id == m.id }), let data = model.future {
            FutureRow(item: s.item, data: data, kommun: K, compact: true)
        } else if let w = layers.works[m.id] {
            PlanWorkRow(item: w, phases: model.work?.phases ?? [:], compact: true)
        } else if let b = layers.permits[m.id], let data = model.permits {
            PermitRow(item: b, data: data, compact: true)
        } else if let p = layers.police[m.id] {
            PoliceRow(item: p, compact: true)
        } else if let s = layers.spots[m.id] {
            ParkingRow(item: s, compact: true)
        } else if let c = layers.cleaning[m.id] {
            VStack(alignment: .leading, spacing: 4) {
                Text("Städdag, \(c.street)").font(BCFont.semibold(16)).foregroundStyle(Theme.text)
                Text(c.text).font(BCFont.small).foregroundStyle(Theme.muted)
                if let r = c.rule, let next = r.next(1).first {
                    Text("Nästa: \(r.text(next))").font(BCFont.body(15)).foregroundStyle(Theme.text)
                }
                Text("Påminnelsen slås på under Parkering i rapporten.").font(BCFont.small).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let t = layers.tile[m.id] {
            VStack(alignment: .leading, spacing: 8) {
                head(m)
                tileText(t)
            }
        } else {
            head(m)
        }
    }

    /// En yta eller linje som användaren har tryckt på.
    private func tile(_ s: TileShape, _ K: Kommun) -> some View {
        HStack(alignment: .top, spacing: 10) {
            BadgeIcon(layer: s.layer)
            VStack(alignment: .leading, spacing: 3) {
                Text(s.layer.title(K, model.mapInfo) + (s.name.isEmpty ? "" : ": \(s.name)")).font(BCFont.semibold(16)).foregroundStyle(Theme.text)
                if !s.detail.isEmpty { Text(s.detail).font(BCFont.small).foregroundStyle(Theme.text) }
                tileText(s)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func tileText(_ s: TileShape) -> some View {
        if let i = model.mapInfo?.layers[s.layer.rawValue] {
            Text(i.text).font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Text("Källa: \(i.source)").font(BCFont.caption).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
        }
        if let u = s.link {
            Link(destination: u) { Label("Läs mer", systemImage: "arrow.up.right.square") }.font(BCFont.semibold(14))
        }
    }
}

/// Räknar fram det som ritas när datan har laddats, och hämtar kartrutan när ett av dess lager slås på.
struct MapLoader: ViewModifier {
    let model: ReportModel
    @Binding var layers: MapLayers?
    @Environment(DataStore.self) private var store
    @Environment(UserStore.self) private var user

    private struct Key: Equatable { let id: Int; let loading: Bool; let tile: Bool }

    func body(content: Content) -> some View {
        content
            .task(id: Key(id: model.address.id, loading: model.loading, tile: model.mapTile != nil)) {
                layers = MapLayers(model: model, store: store)
            }
            .task(id: Key(id: model.address.id, loading: model.loading, tile: needsTile)) {
                if needsTile, !model.loading { await model.loadMapTile(store) }
            }
    }

    private var needsTile: Bool {
        let here = MapLayer.available(store.kommun(model.address), info: model.mapInfo)
        return here.contains { $0.isTiled && user.map.on.contains($0) }
    }
}

// MARK: - Filter

/// Grupperna som knappar i en rad, så att alla syns samtidigt på en mobil. Sist en knapp till alla lager.
struct MapFilterBar: View {
    let available: [MapLayer]
    let open: () -> Void
    @Environment(UserStore.self) private var user

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(MapGroup.allCases.filter { !Set($0.layers).isDisjoint(with: available) }) { g in
                let on = !user.map.on.intersection(available).isDisjoint(with: g.layers)
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { user.map.toggle(g, available: available) }
                } label: {
                    item(g.short, g.symbol, on ? g.color : nil)
                }
                .accessibilityLabel(g.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Button(action: open) { item("Filter", "slider.horizontal.3", nil) }
                .accessibilityHint("Visar alla lager på kartan")
        }
        .buttonStyle(.plain)
    }

    private func item(_ title: String, _ symbol: String, _ color: Color?) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color == nil ? Theme.muted : Color.white)
                .frame(width: 42, height: 42)
                .background(color ?? Theme.subtle, in: Circle())
            Text(title).font(BCFont.medium(12, .caption)).foregroundStyle(color == nil ? Theme.muted : Theme.text)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

/// Alla lager i grupper, med symbol, antal och källa.
struct MapFilterSheet: View {
    let kommun: Kommun
    let info: MapInfo?
    let counts: [MapLayer: Int]
    @Environment(UserStore.self) private var user
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let available = MapLayer.available(kommun, info: info)
        VStack(spacing: 0) {
            HStack {
                Text("Visa på kartan").font(BCFont.display(22)).foregroundStyle(Theme.text)
                Spacer()
                Button("Klar") { dismiss() }.font(BCFont.semibold(16)).foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 8) {
                        Button("Rensa kartan") { user.map.on.subtract(available) }
                        Button("Återställ") { user.map = MapChoice() }
                    }
                    .buttonStyle(PillButtonStyle())
                    ForEach(MapGroup.allCases) { g in
                        let list = g.layers.filter(available.contains)
                        if !list.isEmpty { group(g, list) }
                    }
                    Text("En siffra på kartan samlar flera markeringar. Karta från Apple Maps. Avstånd fågelvägen från adresspunkten. Ytor och linjer är ungefärliga.")
                        .font(BCFont.caption).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 20).padding(.bottom, 30)
            }
        }
    }

    private func group(_ g: MapGroup, _ list: [MapLayer]) -> some View {
        let all = list.allSatisfy(user.map.on.contains)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(g.title).font(BCFont.serif(18)).foregroundStyle(Theme.text)
                Spacer()
                if list.count > 1 {
                    Button(all ? "Dölj alla" : "Visa alla") {
                        if all { user.map.on.subtract(list) } else { user.map.on.formUnion(list) }
                    }
                    .font(BCFont.semibold(14)).foregroundStyle(Theme.accent)
                    .accessibilityLabel("\(all ? "Dölj" : "Visa") alla under \(g.title)")
                }
            }
            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element) { i, l in
                        if i > 0 { Hairline() }
                        row(l)
                    }
                }
            }
        }
    }

    private func row(_ l: MapLayer) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { user.map.on.contains(l) }, set: { if $0 { user.map.on.insert(l) } else { user.map.on.remove(l) } })) {
                HStack(spacing: 12) {
                    BadgeIcon(layer: l, size: 26, filled: !l.outlined)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.title(kommun, info)).font(BCFont.medium(15)).foregroundStyle(Theme.text)
                        Text(about(l)).font(BCFont.small).foregroundStyle(Theme.muted)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(Theme.accent)
            if let s = info?.layers[l.rawValue]?.source { Text("Källa: \(s)").font(BCFont.caption).foregroundStyle(Theme.faint).padding(.leading, 38) }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }

    /// "Inom 500 m · 3 st". Rutornas lager räknas inte förrän de har hämtats.
    private func about(_ l: MapLayer) -> String {
        guard !l.isTiled else { return l.about(info) }
        return "\(l.about(info)) · \(counts[l] ?? 0) st"
    }
}

/// Gatubild från Apple Look Around nära adressen. Visas bara där Apple har gatubilder.
struct StreetView: View {
    let coordinate: CLLocationCoordinate2D
    let label: String
    @State private var scene: MKLookAroundScene?
    @State private var checked = false

    var body: some View {
        // En tom Group får ingen .task, så platshållaren måste finnas även utan bild.
        VStack(alignment: .leading, spacing: 0) {
            if let scene {
                VStack(alignment: .leading, spacing: 8) {
                    LookAroundPreview(initialScene: scene, allowsNavigation: true, showsRoadLabels: true, pointsOfInterest: .excludingAll)
                        .frame(height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                        .accessibilityLabel("Gatubild nära \(label)")
                    SourceText("Gatubild från Apple Look Around, tagen från gatan närmast adressen. Tryck för att se i helskärm och se dig omkring. Bilden kan vara några år gammal.")
                }
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .task(id: "\(coordinate.latitude),\(coordinate.longitude)") {
            let req = MKLookAroundSceneRequest(coordinate: coordinate)
            scene = try? await req.scene
            checked = true
            Log.write("Gatubild: \(scene == nil ? "saknas" : "finns")")
        }
    }
}
