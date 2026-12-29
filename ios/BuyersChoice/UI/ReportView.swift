import SwiftUI

@MainActor
@Observable
final class ReportModel {
    let address: Address
    var meta: EnvMeta?
    var row: EnvRow?
    var future: FutureData?
    var work: PlanWorkData?
    var permits: PermitData?
    var police: PoliceData?
    var parking: ParkingNear?
    var parkingUpdated: String?
    var parkingData: ParkingData?
    var mapInfo: MapInfo?
    var mapTile: MapTile?
    var mapTileFailed = false
    var layers: [Layer] = []
    var loading = true
    var failed = false

    init(address: Address) { self.address = address }

    func load(_ store: DataStore) async {
        loading = true
        failed = false
        // Hämtas i tur och ordning. async let med try? kraschade i Swift-körtiden (swift_task_dealloc).
        let e = try? await store.env(for: address)
        let f = try? await store.future(for: address)
        let pw: PlanWorkData? = store.kommun(address).visarPlanarbete ? await store.planWork() : nil
        let bl: PermitData? = store.kommun(address).visarBygglov ? await store.permits() : nil
        let po: PoliceData? = store.kommun(address).visarPolis ? await store.police() : nil
        let pa: ParkingData? = store.kommun(address).visarParkering ? await store.parking() : nil
        let ly = await store.layers(for: address)
        let mi = await store.mapInfo()
        meta = e?.0
        row = e?.1
        future = f
        work = pw
        permits = bl
        police = po
        parking = pa.map { ParkingNear(address, data: $0) }
        parkingUpdated = pa?.updated
        parkingData = pa
        mapInfo = mi
        layers = ly
        failed = e == nil
        loading = false
    }

    /// Kartrutan hämtas först när något av dess lager visas.
    func loadMapTile(_ store: DataStore) async {
        guard mapTile == nil else { return }
        let t = await store.mapTile(for: address)
        if mapTile == nil { mapTile = t }
        mapTileFailed = mapTile == nil
    }

    func futureItems(_ K: Kommun) -> [FutureItem] {
        guard let row, let future else { return [] }
        return FutureItem.list(row: row, data: future, kommun: K)
    }

    func workItems() -> [PlanWorkItem] { PlanWorkItem.near(address, data: work) }

    func permitItems() -> [PermitItem] { PermitItem.near(address, fastighet: row?.fastighet, data: permits) }

    /// Lagren som texter, grupperade som i rapporten (t.ex. "Vatten och mark").
    func layerFacts() -> [(grupp: String, facts: [LayerFact])] {
        guard let row, !layers.isEmpty else { return [] }
        var order: [String] = []
        var groups: [String: [LayerFact]] = [:]
        for (i, L) in layers.enumerated() {
            let hits = row.lager.filter { $0.l == i && L.objects.indices.contains($0.o) }.sorted { $0.m < $1.m }
            let f = LayerFact(layer: L, hits: hits.map { (L.objects[$0.o], $0.m) })
            if groups[L.grupp] == nil { order.append(L.grupp) }
            groups[L.grupp, default: []].append(f)
        }
        return order.map { (grupp: $0, facts: groups[$0] ?? []) }
    }
}

enum ReportSection: String, CaseIterable, Identifiable {
    case oversikt, fastighet, forening, kostnad, miljo, omradet, polis, service, parkering, restid, sol, fragor, kallor
    var id: String { rawValue }
    var title: String {
        switch self {
        case .oversikt: return "Översikt"
        case .fastighet: return "Fastighet och plan"
        case .forening: return "Föreningens ekonomi"
        case .kostnad: return "Boendekostnad"
        case .miljo: return "Miljö och risk"
        case .omradet: return "Planer i området"
        case .polis: return "Polisens händelser"
        case .service: return "Närservice"
        case .parkering: return "Parkering"
        case .restid: return "Restider"
        case .sol: return "Solläge"
        case .fragor: return "Frågor till visningen"
        case .kallor: return "Källor"
        }
    }
}

struct ReportView: View {
    let addressID: Int
    @Environment(DataStore.self) private var store
    @Environment(UserStore.self) private var user
    @State private var model: ReportModel?
    @State private var showMap = false
    @State private var mapLayers: MapLayers?
    @State private var safari: URL?
    @State private var reportInfo = false

    var body: some View {
        Group {
            if store.address(id: addressID) != nil, let model {
                content(model)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg)
            }
        }
        .task(id: "\(addressID)-\(store.isReady)") {
            await store.load()
            await store.ensure(id: addressID)
            guard store.isReady, let a = store.address(id: addressID), model?.address.id != addressID else { return }
            let m = ReportModel(address: a)
            model = m
            user.visited(m.address.key)
            Log.write("Rapport: laddar \(m.address.label)")
            await m.load(store)
            Log.write("Rapport: laddad, miljö \(m.row != nil ? "ok" : "saknas")")
        }
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == "https" { safari = url; return .handled }
            return .systemAction
        })
        .sheet(item: $safari) { SafariView(url: $0).ignoresSafeArea() }
    }

    private func content(_ model: ReportModel) -> some View {
        let a = model.address
        let K = store.kommun(a)
        let plans = store.plans(for: a)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Den lilla kartan ritas inte medan den stora ligger ovanpå.
                    ReportMapView(model: model, layers: showMap ? nil : mapLayers, interactive: false)
                        .modifier(MapLoader(model: model, layers: $mapLayers))
                        .frame(height: 300)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                        .overlay(alignment: .bottomTrailing) {
                            Button { showMap = true } label: {
                                Label("Visa karta", systemImage: "arrow.up.left.and.arrow.down.right")
                                    .font(BCFont.semibold(14))
                            }
                            .buttonStyle(PillButtonStyle())
                            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                            .padding(12)
                        }
                        .onTapGesture { showMap = true }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Karta runt \(a.label)")
                        .accessibilityAddTraits(.isButton)

                    header(model, K)
                    StreetView(coordinate: a.coordinate, label: a.label)
                    sectionBar(proxy, sections(a))

                    AdCard(address: a)

                    OverviewSection(model: model, plans: plans)
                        .id(ReportSection.oversikt)
                    PropertySection(model: model, plans: plans)
                        .id(ReportSection.fastighet)
                    if showsBrf(a) {
                        BrfSection(address: a)
                            .id(ReportSection.forening)
                    }
                    if user.form(a.key) != .hyresratt {
                        CostSection(address: a)
                            .id(ReportSection.kostnad)
                    }
                    EnvironmentSection(model: model)
                        .id(ReportSection.miljo)
                    AreaSection(model: model)
                        .id(ReportSection.omradet)
                    if K.visarPolis {
                        PoliceSection(model: model)
                            .id(ReportSection.polis)
                    }
                    ServiceSection(address: a)
                        .id(ReportSection.service)
                    if K.visarParkering {
                        ParkingSection(model: model)
                            .id(ReportSection.parkering)
                    }
                    TravelSection(address: a)
                        .id(ReportSection.restid)
                    SunSection(address: a)
                        .id(ReportSection.sol)
                    QuestionsSection(model: model, plans: plans)
                        .id(ReportSection.fragor)
                    SourcesSection(kommun: K)
                        .id(ReportSection.kallor)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 40)
            }
            .background(Theme.bg)
            .task(id: model.loading) {
                // Skärmbildsskriptet kan be om ett visst avsnitt: -uiSection miljo
                if !model.loading { Log.write("Rapport: visas") }
                if !model.loading, UserDefaults.standard.string(forKey: "uiMap") != nil { showMap = true }
                guard !model.loading, let name = UserDefaults.standard.string(forKey: "uiSection") else { return }
                try? await Task.sleep(for: .milliseconds(400))
                if let s = ReportSection(rawValue: name) { proxy.scrollTo(s, anchor: .top) } else { proxy.scrollTo(name, anchor: .top) }
            }
        }
        .navigationTitle(a.label)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    user.toggleSaved(a.key)
                } label: {
                    Image(systemName: user.isSaved(a.key) ? "bookmark.fill" : "bookmark")
                }
                .accessibilityLabel(user.isSaved(a.key) ? "Ta bort från sparade" : "Spara adressen")
                ShareLink(item: URL(string: AppConfig.portal.absoluteString + "#a\(a.id)")!,
                          subject: Text(a.label),
                          message: Text("\(a.label), \(K.namn). Detaljplaner, miljö och närservice i Buyers Choice.")) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Dela")
            }
        }
        .fullScreenCover(isPresented: $showMap) {
            FullMapView(model: model)
        }
    }

    private func header(_ model: ReportModel, _ K: Kommun) -> some View {
        let a = model.address
        let po = store.street(a).postort
        return VStack(alignment: .leading, spacing: 10) {
            Eyebrow((po != K.namn ? po + ", " : "") + K.namn)
            FitText(a.label, sizes: [34, 30, 26, 22]) { BCFont.display($0, .largeTitle) }
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { reportInfo.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text("Grundrapport")
                        Image(systemName: reportInfo ? "questionmark.circle.fill" : "questionmark.circle")
                    }
                    .font(BCFont.medium(12, .caption)).foregroundStyle(Theme.muted)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Theme.subtle, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Förklarar vad en grundrapport är")
                if let f = model.row?.fastighet { Tag(text: f, fill: Theme.accentSoft, fg: Theme.accent) }
            }
            NavigationLink(value: CompareRoute(ids: [a.id])) { Label("Jämför med en annan adress", systemImage: "square.split.2x1") }
                .buttonStyle(PillButtonStyle())
            if reportInfo {
                Notice(text: "Grundrapporten finns för alla adresser och bygger på öppna data om platsen: gällande planer, miljö, planer i området och närservice. Det som saknas är en tolkning av detaljplanens bestämmelser för just din fastighet, till exempel byggrätt, högsta höjd och prickmark. Bestämmelserna står i plankartan som PDF och tolkas i dag för hand, så det finns bara för exempeladressen i portalen. Tills vidare når du plankartan under Fastighet och detaljplan.")
                    .transition(.opacity)
            }
        }
    }

    private func sections(_ a: Address) -> [ReportSection] {
        ReportSection.allCases.filter { s in
            switch s {
            case .forening: return showsBrf(a)
            case .polis: return store.kommun(a).visarPolis
            case .parkering: return store.kommun(a).visarParkering
            case .kostnad: return user.form(a.key) != .hyresratt
            default: return true
            }
        }
    }

    /// Avsnittet gäller bostadsrätter. Innan boendeformen är vald visas det också.
    private func showsBrf(_ a: Address) -> Bool {
        let f = user.form(a.key)
        return f == nil || f == .bostadsratt
    }

    private func sectionBar(_ proxy: ScrollViewProxy, _ sections: [ReportSection]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(sections.dropFirst()) { s in
                    Button(s.title) {
                        withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(s, anchor: .top) }
                    }
                    .font(BCFont.medium(14))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Theme.card, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.line))
                }
            }
        }
        .scrollClipDisabled()
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
