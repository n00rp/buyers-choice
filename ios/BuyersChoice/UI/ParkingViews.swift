import SwiftUI

/// Boendeparkering, städdagar och andra parkeringar nära adressen, bara i Göteborg.
struct ParkingSection: View {
    let model: ReportModel
    @Environment(\.scenePhase) private var phase
    @State private var on: Set<String> = Set(CleaningWatch.reminders.map(\.id))
    @State private var denied = false
    @State private var allCleaning = false
    @State private var allSpots = false
    private static let limit = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Parkering", lead: "Parkering på gatan och i stadens parkeringsbolag inom 400 m från adressen, fågelvägen. Skylten på platsen gäller alltid.")
            if let p = model.parking {
                Card { CarCard(address: model.address) }.id("bilen")
                zones(p.zones)
                cleaning(p.cleaning)
                spots(p.spots)
                SourceText("Föreningars och fastighetsägares egna platser ingår inte, och uppgifterna visar inte om en plats är ledig. Källa: Göteborgs Stad, Parkeringsplatser.\(model.parkingUpdated.map { " Uppgifterna hämtades \($0)." } ?? "")")
            } else if model.loading {
                Card { ProgressView().frame(maxWidth: .infinity) }
            } else {
                Notice(text: "Uppgifterna om parkering kunde inte hämtas.")
            }
        }
        // Påminnelser kan tas bort under Sparade.
        .onAppear { on = Set(CleaningWatch.reminders.map(\.id)) }
        .onChange(of: phase) { on = Set(CleaningWatch.reminders.map(\.id)) }
    }

    // MARK: Boendeparkering

    @ViewBuilder private func zones(_ z: [ParkingNear.Zone]) -> some View {
        Card {
            Text("Boendeparkering").font(BCFont.serif(20)).foregroundStyle(Theme.text)
            if z.isEmpty {
                Text("Staden har ingen boendeparkering inom 400 m.").font(BCFont.body(15)).foregroundStyle(Theme.text)
            } else {
                ForEach(z) { x in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Tag(text: x.zone, fill: Theme.accentSoft, fg: Theme.accent)
                        Text(x.street).font(BCFont.body(15)).foregroundStyle(Theme.text)
                        Spacer()
                        Text(Txt.dist(x.m)).font(BCFont.small).foregroundStyle(Theme.muted)
                    }
                    .accessibilityElement(children: .combine)
                }
                SourceText("Bokstaven är området och siffran är taxan. Ett n betyder att boende får stå där på natten, vardagar kl. 18.00–09.00. Ett tillstånd gäller i samma område på skyltar med samma eller högre siffra. Staden avgör om en adress ger rätt till tillstånd, och en plats är inte garanterad.")
            }
            Link(destination: URL(string: "https://goteborg.se/wps/portal?uri=gbglnk%3Agbg.page.0689d999-80a3-4ea1-834f-d71d331437c9")!) {
                Label("Stadens regler för boendeparkering", systemImage: "arrow.up.right.square")
            }
            .font(BCFont.semibold(14))
        }
    }

    // MARK: Städdagar

    @ViewBuilder private func cleaning(_ c: [ParkingNear.Cleaning]) -> some View {
        Text("Städdagar").font(BCFont.serif(20)).padding(.top, 4).id("stad")
        if c.isEmpty {
            Notice(text: "Staden har inga städtider registrerade inom 400 m.")
        } else {
            Text("Då är det förbjudet att parkera, så att gatan kan städas. Tryck på klockan för en påminnelse kl. 18 dagen före.")
                .font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if denied {
                Text("Notiser är avstängda för Buyers Choice.").font(BCFont.small).foregroundStyle(Theme.text)
                if let u = URL(string: UIApplication.openNotificationSettingsURLString) { Link("Öppna Inställningar", destination: u).font(BCFont.semibold(14)) }
            }
            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(c.prefix(allCleaning ? c.count : ParkingSection.limit).enumerated()), id: \.element.id) { i, x in
                        if i > 0 { Hairline() }
                        cleaningRow(x)
                    }
                }
            }
            if c.count > ParkingSection.limit { more($allCleaning, c.count) }
        }
    }

    private func cleaningRow(_ x: ParkingNear.Cleaning) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(x.street).font(BCFont.semibold(15)).foregroundStyle(Theme.text)
                    Spacer()
                    Text(Txt.dist(x.m)).font(BCFont.small).foregroundStyle(Theme.muted)
                }
                Text(x.text).font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                if let r = x.rule, let next = r.next(1).first {
                    Text("Nästa: \(r.text(next))").font(BCFont.small).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let r = x.rule {
                Button { toggle(x, r) } label: {
                    Image(systemName: on.contains(x.id) ? "bell.fill" : "bell")
                        .font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.accent)
                        .frame(width: 44, height: 44).background(Theme.accentSoft, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(on.contains(x.id) ? "Ta bort påminnelsen för \(x.street)" : "Påminn om städdag på \(x.street)")
            }
        }
        .padding(16)
    }

    private func toggle(_ x: ParkingNear.Cleaning, _ r: CleaningRule) {
        denied = false
        if on.contains(x.id) {
            on.remove(x.id)
            Task { await CleaningWatch.remove(x.id) }
        } else {
            on.insert(x.id)
            Task {
                if !(await CleaningWatch.add(CleaningReminder(street: x.street, text: x.text, rule: r, address: model.address.key))) {
                    on.remove(x.id)
                    denied = true
                }
            }
        }
    }

    // MARK: Andra parkeringar

    @ViewBuilder private func spots(_ s: [ParkingNear.Spot]) -> some View {
        Text("Parkeringar i närheten").font(BCFont.serif(20)).padding(.top, 4).id("parkeringar")
        if s.isEmpty {
            Notice(text: "Staden har inga andra parkeringar registrerade inom 400 m.")
        } else {
            Text("För besök, eller när du behöver flytta bilen på en städdag.")
                .font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(s.prefix(allSpots ? s.count : ParkingSection.limit).enumerated()), id: \.element.id) { i, x in
                        if i > 0 { Hairline() }
                        ParkingRow(item: x)
                    }
                }
            }
            if s.count > ParkingSection.limit { more($allSpots, s.count) }
        }
    }

    private func more(_ all: Binding<Bool>, _ count: Int) -> some View {
        Button(all.wrappedValue ? "Visa färre" : "Visa alla \(count)") {
            withAnimation(.easeInOut(duration: 0.2)) { all.wrappedValue.toggle() }
        }
        .buttonStyle(PillButtonStyle())
    }
}

struct ParkingRow: View {
    let item: ParkingNear.Spot
    /// Utan luft runt om, för rutan på kartan.
    var compact = false

    var body: some View {
        let s = item.spot
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(s.name).font(BCFont.semibold(15)).foregroundStyle(Theme.text)
                Spacer()
                Text(Txt.dist(item.m)).font(BCFont.small).foregroundStyle(Theme.muted)
            }
            Text(s.priceText).font(BCFont.body(15)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
            if !s.details.isEmpty {
                Text(s.details).font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(compact ? 0 : 16)
        .accessibilityElement(children: .combine)
    }
}

/// Städpåminnelserna som är påslagna, under Sparade.
struct CleaningReminderList: View {
    @Environment(\.scenePhase) private var phase
    @State private var list = CleaningWatch.reminders

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Påminnelser om städdagar").font(BCFont.semibold(16)).foregroundStyle(Theme.text)
            if list.isEmpty {
                Text("Slå på dem med klockan vid en gata, under Parkering i rapporten för en adress i Göteborg.")
                    .font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(list) { r in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.street).font(BCFont.medium(15)).foregroundStyle(Theme.text)
                        Text(r.text).font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button("Ta bort") {
                        list.removeAll { $0.id == r.id }
                        Task { await CleaningWatch.remove(r.id) }
                    }
                    .buttonStyle(.borderless)
                    .font(BCFont.semibold(14)).foregroundStyle(Theme.accent)
                    .accessibilityLabel("Ta bort påminnelsen för \(r.street)")
                }
            }
        }
        .onAppear { list = CleaningWatch.reminders }
        .onChange(of: phase) { list = CleaningWatch.reminders }
    }
}
