import SwiftUI
import CoreLocation

struct SearchView: View {
    var openAddress: (Address) -> Void
    @Environment(DataStore.self) private var store
    @Environment(UserStore.self) private var user
    @State private var query = ""
    @State private var message: String?
    @State private var pendingAd: AdLink?
    @State private var locating = false
    @FocusState private var focused: Bool
    @State private var location = LocationFetcher()
    /// Gator i kommuner som inte är laddade än.
    @State private var lazyHits: [LazyStreet] = []
    @State private var loadingKommun: String?

    private let examples = ["Linnégatan 20", "Eriksbergstorget 1", "Saltholmsgatan 20A", "Partille:Fröjas backe 10"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                searchBox
                if !focused || query.isEmpty { quickActions }
                if query.isEmpty {
                    if !user.recent.isEmpty { recentList }
                    examplesList
                    steps
                    SourceText("Uppgifterna är förberäknade från kommunernas, Västtrafiks, Skolverkets och Skatteverkets öppna data, hämtade mellan 2026-11-25 och 2026-11-28. Vad som finns per adress beror på vad kommunen publicerar. Pågående planarbete i Göteborg uppdateras varje morgon.")
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.bg)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: "\(query)|\(store.generation)|\(store.isReady)") { await findLazy() }
        .task(id: store.isReady) { if store.isReady { await store.ensure(keys: user.recent) } }
    }

    // MARK: Delar

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(store.isReady ? "\(store.kommunList)" : "Laddar kommunerna …")
            Text("Vad gäller kring adressen?")
                .font(BCFont.display(36, .largeTitle))
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text("Sök en adress och se gällande detaljplaner, miljö och risker, vad som planeras runt omkring och service i närheten.")
                .font(BCFont.body(16))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 24)
    }

    private var searchBox: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                TextField("Adress, t.ex. Linnégatan 20", text: $query)
                    .font(BCFont.body(17))
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($focused)
                    .onSubmit(submit)
                    .onChange(of: query) { _, q in if !q.isEmpty { message = nil } }
                if !query.isEmpty {
                    Button { query = ""; message = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint) }
                        .accessibilityLabel("Rensa")
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 15)

            if let message {
                Hairline()
                Text(message).font(BCFont.body(15)).foregroundStyle(Theme.muted)
                    .padding(18).fixedSize(horizontal: false, vertical: true)
            } else if !query.isEmpty {
                suggestions
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(focused ? Theme.accent.opacity(0.5) : Theme.line, lineWidth: focused ? 1.5 : 1))
        .shadow(color: .black.opacity(0.05), radius: 14, y: 6)
    }

    @ViewBuilder private var suggestions: some View {
        switch store.state {
        case .ready:
            if AdLink.looksLikeURL(query) {
                Hairline()
                row(title: "Koppla annonslänken", sub: "Tryck på sök så letar vi upp adressen i länken.", icon: "link") { submit() }
            } else {
                let hits = store.search(query)
                let more = Array(lazyHits.prefix(max(0, 8 - hits.count)))
                if let loadingKommun {
                    Hairline()
                    HStack(spacing: 10) { ProgressView(); Text("Laddar adresserna i \(loadingKommun) …").font(BCFont.body(15)).foregroundStyle(Theme.muted) }.padding(18)
                } else if hits.isEmpty, more.isEmpty, Txt.fold(query).count >= 2 {
                    Hairline()
                    Text("Ingen adress i \(store.kommunList) matchar. Prova gatunamn och nummer, t.ex. Linnégatan 20.")
                        .font(BCFont.body(15)).foregroundStyle(Theme.muted).padding(18)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(hits) { hit in
                    Hairline()
                    switch hit {
                    case .address(let k):
                        if let a = store.address(id: k) {
                            row(title: a.label, sub: place(a), icon: "mappin") { open(a) }
                        }
                    case .street(let si):
                        let st = store.streets[si]
                        row(title: st.name, sub: "\(st.count) adresser · \(st.postort)", icon: "road.lanes") { query = st.name + " " }
                    }
                }
                ForEach(more) { st in
                    Hairline()
                    let km = Kommun.all[st.kommun]
                    row(title: st.name, sub: "\(st.count) adresser · \(st.postort == km.namn ? km.namn : st.postort + ", " + km.namn)", icon: "road.lanes") {
                        Task { await load([st.kommun]); query = st.name + " " }
                    }
                }
            }
        case .failed(let msg):
            Hairline()
            failure(msg)
        default:
            Hairline()
            HStack(spacing: 10) { ProgressView(); Text("Laddar adresserna …").font(BCFont.body(15)).foregroundStyle(Theme.muted) }.padding(18)
        }
    }

    private func row(title: String, sub: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.accent)
                    .frame(width: 30, height: 30).background(Theme.accentSoft, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(BCFont.medium(16)).foregroundStyle(Theme.text)
                    Text(sub).font(BCFont.small).foregroundStyle(Theme.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 18).padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func failure(_ msg: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(msg).font(BCFont.body(15)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Button("Försök igen") { Task { await store.retry() } }.buttonStyle(PillButtonStyle())
        }
        .padding(18)
    }

    private var quickActions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Button {
                    Task { await locate() }
                } label: {
                    HStack(spacing: 6) {
                        if locating { ProgressView().controlSize(.small) } else { Image(systemName: "location.fill") }
                        Text("Adressen där jag är")
                    }
                }
                .buttonStyle(PillButtonStyle())
                .disabled(locating)

                PasteButton(payloadType: String.self) { items in
                    guard let s = items.first else { return }
                    Task { @MainActor in await handlePasted(s) }
                }
                .buttonBorderShape(.capsule)
                .labelStyle(.titleAndIcon)
                .tint(Theme.accent)
            }
        }
        .scrollClipDisabled()
    }

    private var recentList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Eyebrow("Senast visade")
                Spacer()
                Button("Rensa") { user.clearRecent() }.font(BCFont.medium(13)).foregroundStyle(Theme.muted)
            }
            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(user.recent.enumerated()), id: \.element) { i, key in
                        if let a = store.address(key: key) {
                            if i > 0 { Hairline() }
                            row(title: a.label, sub: place(a), icon: "clock") { open(a) }
                        }
                    }
                }
            }
        }
    }

    private var examplesList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow("Prova")
            FlowLayout(spacing: 8) {
                ForEach(examples, id: \.self) { key in
                    Button {
                        if let a = store.address(key: key) { open(a) }
                    } label: {
                        Text(key.split(separator: ":").last.map(String.init) ?? key)
                    }
                    .buttonStyle(PillButtonStyle())
                    .disabled(!store.isReady)
                }
            }
        }
    }

    private var steps: some View {
        VStack(spacing: 12) {
            step(1, "Sök adressen", "Alla adresser i \(store.kommunList) går att söka, oavsett om bostaden är till salu eller inte.")
            step(2, "Läs rapporten", "Fastighet och planer, buller, luft, skyfall och radon, vad som planeras i närheten och avstånd till hållplatser, skolor och butiker.")
            step(3, "Koppla annonsen", "Klistra in länken från Hemnet eller Booli så visas annonsen ihop med rapporten. Vi hämtar inget från annonsen.")
        }
    }

    private func step(_ n: Int, _ title: String, _ text: String) -> some View {
        Card {
            HStack(alignment: .top, spacing: 14) {
                Text("\(n)").font(BCFont.display(20)).foregroundStyle(Theme.accent)
                    .frame(width: 36, height: 36).background(Theme.accentSoft, in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(BCFont.serif(19)).foregroundStyle(Theme.text)
                    Text(text).font(BCFont.body(15)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Handlingar

    private func open(_ a: Address) {
        if let ad = pendingAd { user.setAd(ad, for: a.key); pendingAd = nil }
        query = ""
        message = nil
        focused = false
        openAddress(a)
    }

    private func submit() {
        guard store.isReady else { return }
        if AdLink.looksLikeURL(query) { let q = query; Task { await handlePasted(q) }; return }
        if let first = store.search(query).first {
            switch first {
            case .address(let k): if let a = store.address(id: k) { open(a) }
            case .street(let si): query = store.streets[si].name + " "
            }
        } else if let st = lazyHits.first {
            Task {
                await load([st.kommun])
                if case .address(let k)? = store.search(query).first, let a = store.address(id: k) { open(a) }
            }
        }
    }

    /// "Postort" eller "Postort, Kommun" när de skiljer sig.
    private func place(_ a: Address) -> String {
        let p = store.street(a).postort, k = store.kommun(a).namn
        return p == k ? p : "\(p), \(k)"
    }

    /// Söker gator i kommuner som inte är laddade. Med husnummer, eller när gatunamnet
    /// stämmer exakt i högst två kommuner, laddas kommunen direkt, som i portalen.
    private func findLazy() async {
        guard store.isReady, !AdLink.looksLikeURL(query) else { lazyHits = []; return }
        let r = await store.lazyStreets(query)
        guard !Task.isCancelled else { return }
        lazyHits = r.streets
        let exact = r.streets.filter(\.exact)
        let kms = Set((exact.isEmpty ? r.streets : exact).map(\.kommun))
        if !kms.isEmpty, kms.count <= 2, r.number || !exact.isEmpty {
            await load(Array(kms))
        }
    }

    private func load(_ kms: [Int]) async {
        for km in kms {
            loadingKommun = Kommun.all[km].namn
            do { try await store.loadKommun(km) } catch {
                Log.write("Kommun kunde inte laddas: \(error)")
                message = "Adresserna i \(Kommun.all[km].namn) kunde inte hämtas. Kontrollera att du är ansluten till internet och försök igen."
            }
        }
        loadingKommun = nil
    }

    private func loadingMessage(_ namn: String) { message = "Laddar adresserna i \(namn) …" }

    private func handlePasted(_ s: String) async {
        guard let ad = AdLink.parse(s) else {
            if AdLink.looksLikeURL(s) {
                message = "Bara länkar till hemnet.se eller booli.se kan kopplas, och de ska börja med https://."
            } else {
                query = s
            }
            return
        }
        guard store.isReady else { message = "Adresserna laddas fortfarande. Försök igen om en stund."; return }
        let found: Address?
        do { found = try await ad.addressLoading(in: store, loading: loadingMessage) } catch {
            Log.write("Annonslänk: kommunen kunde inte laddas: \(error)")
            message = "Adresserna kunde inte hämtas. Kontrollera att du är ansluten till internet och försök igen."
            return
        }
        if let a = found {
            user.setAd(ad, for: a.key)
            open(a)
        } else {
            pendingAd = ad
            query = ""
            message = "Annonslänken till \(ad.site) är sparad. Adressen går inte att läsa ur länken, så sök fram adressen här så kopplas annonsen till den."
            focused = true
        }
    }

    private func locate() async {
        guard store.isReady else { return }
        locating = true
        defer { locating = false }
        do {
            let c = try await location.current()
            do { try await store.loadKommuner(at: c, loading: loadingMessage) } catch {
                Log.write("Position: kommunen kunde inte laddas: \(error)")
                message = "Adresserna kunde inte hämtas. Kontrollera att du är ansluten till internet och försök igen."
                return
            }
            if let a = store.nearestAddress(c) {
                open(a)
            } else {
                message = "Vi hittade ingen adress inom 300 meter från dig. Appen har än så länge \(store.kommunList). Sök gärna på adressen i stället."
            }
        } catch {
            message = "Din position gick inte att hämta. Tillåt platstjänster för Buyers Choice i Inställningar, eller sök på adressen."
        }
    }
}

/// Hämtar positionen en gång. Positionen sparas inte.
@MainActor
final class LocationFetcher: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var cont: CheckedContinuation<CLLocationCoordinate2D, Error>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    func current() async throws -> CLLocationCoordinate2D {
        cont?.resume(throwing: CancellationError())
        return try await withCheckedThrowingContinuation { c in
            cont = c
            switch manager.authorizationStatus {
            case .notDetermined: manager.requestWhenInUseAuthorization()
            case .denied, .restricted: finish(.failure(CLError(.denied)))
            default: manager.requestLocation()
            }
        }
    }

    private func finish(_ r: Result<CLLocationCoordinate2D, Error>) {
        guard let c = cont else { return }
        cont = nil
        c.resume(with: r)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        Task { @MainActor in
            guard self.cont != nil else { return }
            switch m.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways: m.requestLocation()
            case .denied, .restricted: self.finish(.failure(CLError(.denied)))
            default: break
            }
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        Task { @MainActor in self.finish(.success(c)) }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(.failure(error)) }
    }
}

/// Radbrytande rad med knappar.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > w { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            maxX = max(maxX, x - spacing)
        }
        return CGSize(width: min(maxX, w), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}
