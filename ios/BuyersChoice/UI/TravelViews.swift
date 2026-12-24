import MapKit
import SwiftUI

/// Restider från adressen till platser som användaren har lagt in.
struct TravelSection: View {
    let address: Address
    @Environment(UserStore.self) private var user
    @State private var times: [UUID: TravelTime] = [:]
    @State private var loading = false
    @State private var adding = false
    private let departure = Travel.departure()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Restider", lead: "Hur lång tid det tar till jobbet, skolan eller andra platser. Platserna följer med till alla adresser du öppnar.")
            Card {
                ForEach(places) { p in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.namn).font(BCFont.semibold(16)).foregroundStyle(Theme.text)
                            if p.adress != p.namn { Text(p.adress).font(BCFont.small).foregroundStyle(Theme.muted) }
                        }
                        Spacer()
                        Menu {
                            Link("Visa resan i Apple Maps", destination: Travel.mapsURL(from: address.coordinate, to: p.coordinate))
                            Button("Ta bort \(p.namn)", role: .destructive) { user.setPlaces(user.places.filter { $0.id != p.id }) }
                        } label: {
                            Image(systemName: "ellipsis").foregroundStyle(Theme.muted).frame(width: 36, height: 28).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Mer om \(p.namn)")
                    }
                    if let t = times[p.id] {
                        if t.isEmpty {
                            Text("Restiden gick inte att hämta. Kontrollera att du är ansluten till internet.").font(BCFont.small).foregroundStyle(Theme.muted)
                        } else {
                            HStack(alignment: .top, spacing: 8) {
                                mode("tram", "Kollektivt", t.transit)
                                mode("car", "Bil", t.car)
                                mode("figure.walk", "Till fots", t.walk)
                            }
                        }
                    } else {
                        ProgressView()
                    }
                    Hairline()
                }
                if places.isEmpty {
                    Text("Lägg till en plats, så visas restiden med kollektivtrafik, bil och till fots.")
                        .font(BCFont.body(15)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                if places.count < 5 {
                    Button { adding = true } label: { Label("Lägg till plats", systemImage: "plus") }.buttonStyle(PillButtonStyle())
                }
                SourceText("Restiderna kommer från Apple Maps och gäller avresa klockan 8 en vanlig vardag, \(Txt.date(departure, year: false)). De är uppskattningar och räknar inte med väntan innan du går hemifrån. Adressen och platsen skickas till Apple för att få restiden.")
            }
        }
        .task(id: places) { await load() }
        .sheet(isPresented: $adding) {
            PlaceSearch(near: address.coordinate) { user.setPlaces(user.places + [$0]) }
        }
    }

    private var places: [TravelPlace] {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "uiRestid") != nil, user.places.isEmpty {
            return [TravelPlace(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, namn: "Jobbet", adress: "Lindholmen, Göteborg", lat: 57.7066, lon: 11.9385)]
        }
        #endif
        return user.places
    }

    private func load() async {
        for p in places where times[p.id] == nil || times[p.id]!.isEmpty {
            let t = await Travel.times(from: address.coordinate, to: p.coordinate, at: departure)
            if Task.isCancelled { return }
            times[p.id] = t
        }
    }

    private func mode(_ icon: String, _ name: String, _ m: Int?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(name, systemImage: icon).font(BCFont.small).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
            Text(m.map(Travel.text) ?? "Saknas").font(BCFont.serif(m == nil ? 16 : 20)).foregroundStyle(m == nil ? Theme.faint : Theme.text)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Söker en plats i Apple Maps och ger den ett namn.
private struct PlaceSearch: View {
    let near: CLLocationCoordinate2D
    let onAdd: (TravelPlace) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var searching = false
    @State private var none = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Namn").font(BCFont.semibold(15))
                    FlowLayout(spacing: 8) {
                        ForEach(["Jobbet", "Skolan", "Förskolan", "Familjen"], id: \.self) { n in
                            Button(n) { name = n }.buttonStyle(PillButtonStyle(primary: name == n))
                        }
                    }
                    input("Eller skriv ett eget namn", $name)
                    Text("Adress eller plats").font(BCFont.semibold(15)).padding(.top, 8)
                    input("t.ex. Lindholmsplatsen 1", $query)
                        .focused($focused).submitLabel(.search).onSubmit { Task { await search() } }
                    Button("Sök") { Task { await search() } }.buttonStyle(PillButtonStyle(primary: true)).disabled(query.isEmpty || searching)
                    if searching { ProgressView() }
                    if none { Text("Inget hittades. Prova med gata, nummer och ort.").font(BCFont.body(15)).foregroundStyle(Theme.muted) }
                    ForEach(Array(results.enumerated()), id: \.offset) { _, item in
                        Button { add(item) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name ?? "Plats").font(BCFont.medium(16)).foregroundStyle(Theme.text)
                                Text(item.placemark.title ?? "").font(BCFont.small).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .foregroundStyle(Theme.text)
                .padding(20)
            }
            .background(Theme.bg)
            .navigationTitle("Lägg till plats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } } }
        }
    }

    private func input(_ hint: String, _ t: Binding<String>) -> some View {
        TextField(hint, text: t).font(BCFont.body(16)).autocorrectionDisabled()
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func search() async {
        focused = false
        searching = true
        none = false
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = query
        r.region = MKCoordinateRegion(center: near, latitudinalMeters: 60_000, longitudinalMeters: 60_000)
        results = Array(((try? await MKLocalSearch(request: r).start())?.mapItems ?? []).prefix(8))
        none = results.isEmpty
        searching = false
    }

    private func add(_ item: MKMapItem) {
        let c = item.placemark.coordinate
        let place = item.name ?? query
        let title = name.trimmingCharacters(in: .whitespaces)
        onAdd(TravelPlace(namn: title.isEmpty ? place : title, adress: place, lat: c.latitude, lon: c.longitude))
        dismiss()
    }
}
