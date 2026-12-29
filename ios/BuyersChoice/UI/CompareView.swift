import SwiftUI

struct CompareRoute: Hashable { let ids: [Int] }

/// Två eller tre adresser sida vid sida, med samma uppgifter som i rapporterna.
struct CompareView: View {
    @State private var ids: [Int]
    @Environment(DataStore.self) private var store
    @Environment(UserStore.self) private var user
    @State private var models: [Int: ReportModel] = [:]
    @State private var adding = false
    @State private var onlyDifferent = false

    init(ids: [Int]) { _ids = State(initialValue: Array(ids.prefix(Compare.max))) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Jämför adresser").font(BCFont.display(30, .largeTitle)).foregroundStyle(Theme.text)
                    Text("Samma uppgifter som i rapporterna, sida vid sida. Appen värderar inte adresserna.")
                        .font(BCFont.body(15)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                addresses
                if ids.count < Compare.max { picker }
                if ids.count > 1 {
                    if ids.allSatisfy({ models[$0]?.loading == false }) {
                        Toggle(isOn: $onlyDifferent.animation(.easeInOut(duration: 0.2))) { Text("Visa bara det som skiljer").font(BCFont.body(15)) }
                            .tint(Theme.accent)
                        table
                    } else {
                        HStack(spacing: 10) { ProgressView(); Text("Hämtar uppgifterna …").font(BCFont.body(15)).foregroundStyle(Theme.muted) }
                    }
                }
            }
            .padding(16)
            .padding(.bottom, 40)
        }
        .background(Theme.bg)
        .navigationTitle("Jämför")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(ids)|\(store.isReady)") { await load() }
        .sheet(isPresented: $adding) {
            SearchView { a in add(a); adding = false }
                .presentationDragIndicator(.visible)
        }
    }

    private var addresses: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                if let a = store.address(id: id) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("\(i + 1)").font(BCFont.semibold(12, .caption)).foregroundStyle(Theme.accent)
                                .frame(width: 22, height: 22).background(Theme.accentSoft, in: Circle())
                            Spacer()
                            Button { ids.removeAll { $0 == id } } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.muted).frame(width: 28, height: 28).contentShape(Rectangle()) }
                                .accessibilityLabel("Ta bort \(a.label) från jämförelsen")
                        }
                        FitText(a.label, sizes: [17, 15, 13, 11])
                        Text(store.kommun(a).namn).font(BCFont.caption).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line))
                }
            }
        }
    }

    private var picker: some View {
        let quick = (user.saved + user.recent.filter { !user.saved.contains($0) }).compactMap { store.address(key: $0) }.filter { !ids.contains($0.id) }
        return VStack(alignment: .leading, spacing: 10) {
            Text(ids.count < 2 ? "Lägg till en adress att jämföra med" : "Lägg till en tredje adress").font(BCFont.semibold(15)).foregroundStyle(Theme.text)
            FlowLayout(spacing: 8) {
                ForEach(quick.prefix(6)) { a in
                    Button { add(a) } label: { Label(a.label, systemImage: "plus") }.buttonStyle(PillButtonStyle())
                }
                Button { adding = true } label: { Label("Sök adress", systemImage: "magnifyingglass") }.buttonStyle(PillButtonStyle(primary: ids.count < 2))
            }
        }
    }

    private var table: some View {
        let cols = ids.compactMap { column($0) }
        let groups = Compare.groups(cols, store: store)
        return ForEach(groups) { g in
            let rows = g.rows.filter { !onlyDifferent || !$0.same }
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(g.title).font(BCFont.serif(22)).foregroundStyle(Theme.text)
                    Card(padding: 16) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                            if i > 0 { Hairline() }
                            VStack(alignment: .leading, spacing: 6) {
                                Text(r.title).font(BCFont.semibold(14)).foregroundStyle(Theme.text)
                                if !r.hint.isEmpty { Text(r.hint).font(BCFont.caption).foregroundStyle(Theme.faint) }
                                HStack(alignment: .top, spacing: 10) {
                                    ForEach(Array(r.values.enumerated()), id: \.offset) { j, v in
                                        VStack(alignment: .leading, spacing: 2) {
                                            FitText(v.main, sizes: [15, 13, 11]) { BCFont.medium($0) }
                                            if !v.sub.isEmpty { Text(v.sub).font(BCFont.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .accessibilityElement(children: .combine)
                                        .accessibilityLabel("\(cols[j].address.label): \(v.main) \(v.sub)")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func column(_ id: Int) -> CompareColumn? {
        guard let a = store.address(id: id), let m = models[id] else { return nil }
        let K = store.kommun(a)
        return CompareColumn(address: a, kommun: K, plans: store.plans(for: a), row: m.row, meta: m.meta,
                             future: m.futureItems(K), work: m.workItems(), brf: user.brf(a.key), cost: user.costResult(a.key))
    }

    private func add(_ a: Address) {
        if !ids.contains(a.id), ids.count < Compare.max { ids.append(a.id) }
    }

    private func load() async {
        await store.load()
        for id in ids where models[id] == nil {
            await store.ensure(id: id)
            guard let a = store.address(id: id) else { continue }
            let m = ReportModel(address: a)
            await m.load(store)
            if Task.isCancelled { return }
            models[id] = m
        }
    }
}

/// Reglagen för notiser om planer och polisens händelser nära sparade adresser.
struct WatchCard: View {
    @Environment(DataStore.self) private var store
    @Environment(UserStore.self) private var user
    @State private var on = PlanWatch.isOn
    @State private var permits = PermitWatch.isOn
    @State private var police = PoliceWatch.isOn
    @State private var denied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { on }, set: { change($0) })) {
                Text("Notiser om detaljplaner").font(BCFont.semibold(16)).foregroundStyle(Theme.text)
            }
            .tint(Theme.accent)
            Text("Få veta när ett planarbete inom 1 km från en sparad adress startar, byter skede eller öppnar för synpunkter. För att kunna överklaga en plan behöver du ha lämnat synpunkter i tid. Finns för adresser i Göteborg och Partille.")
                .font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Hairline().padding(.vertical, 6)
            Toggle(isOn: Binding(get: { permits }, set: { changePermits($0) })) {
                Text("Notiser om bygglov hos grannar").font(BCFont.semibold(16)).foregroundStyle(Theme.text)
            }
            .tint(Theme.accent)
            Text("Få veta när någon söker eller får bygglov inom 300 m från en sparad adress, och sista dagen att lämna synpunkter eller överklaga. Finns för Göteborg.")
                .font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Hairline().padding(.vertical, 6)
            Toggle(isOn: Binding(get: { police }, set: { changePolice($0) })) {
                Text("Notiser om polisens händelser").font(BCFont.semibold(16)).foregroundStyle(Theme.text)
            }
            .tint(Theme.accent)
            Text("Få veta när polisen har publicerat en händelse inom 1 km från en sparad adress, eller i samma stadsdel. Finns för Göteborg. Olyckor och trafikärenden ger ingen notis, och händelser där polisen inte nämner någon plats kommer inte med.")
                .font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Hairline().padding(.vertical, 6)
            CarCard()
            Hairline().padding(.vertical, 6)
            CleaningReminderList()
            if denied {
                Text("Notiser är avstängda för Buyers Choice.").font(BCFont.small).foregroundStyle(Theme.text)
                if let u = URL(string: UIApplication.openNotificationSettingsURLString) { Link("Öppna Inställningar", destination: u).font(BCFont.semibold(14)) }
            }
            SourceText("Källa: Göteborgs Stads databas för plan- och byggprojekt och digitala anslagstavla, som läses varje morgon, och Polisens öppna data, som läses fyra gånger per dag. Några planarbeten och bygglov saknar läge hos staden och ger ingen notis. Telefonen kontrollerar själv dina sparade adresser, oftast någon gång per dygn. iOS avgör när, och öppnar du sällan appen kan det dröja längre.")
        }
    }

    private func change(_ v: Bool) {
        on = v
        denied = false
        guard v else { PlanWatch.turnOff(); return }
        Task {
            PlanWatch.watched = user.watched(store)
            if !(await PlanWatch.turnOn()) { on = false; denied = true }
        }
    }

    private func changePermits(_ v: Bool) {
        permits = v
        denied = false
        guard v else { PermitWatch.turnOff(); return }
        Task {
            PlanWatch.watched = user.watched(store)
            if !(await PermitWatch.turnOn()) { permits = false; denied = true }
        }
    }

    private func changePolice(_ v: Bool) {
        police = v
        denied = false
        guard v else { PoliceWatch.turnOff(); return }
        Task {
            PlanWatch.watched = user.watched(store)
            if !(await PoliceWatch.turnOn()) { police = false; denied = true }
        }
    }
}

extension UserStore {
    /// De sparade adresser där stadens planarbeten finns.
    @MainActor func watched(_ store: DataStore) -> [WatchedAddress] {
        saved.compactMap { store.address(key: $0) }.filter { store.kommun($0).visarPlanarbete }
            .map { WatchedAddress(key: $0.key, label: $0.label, e: $0.e, n: $0.n) }
    }
}
