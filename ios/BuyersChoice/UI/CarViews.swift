import SwiftUI

/// Var bilen står och när den måste flyttas. Visas under Parkering i rapporten och under Sparade.
struct CarCard: View {
    /// Adressen vars gator visas först när användaren väljer gata.
    var address: Address?
    @Environment(\.scenePhase) private var phase
    @State private var watch = CarWatch.shared
    @State private var choosing = false
    @State private var denied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let c = watch.car, let next = c.cleaning {
                Label("Bilen står på \(c.street)", systemImage: "car.fill").font(BCFont.semibold(16)).foregroundStyle(Theme.text)
                Text(next.start > Date() ? "Flytta den före \(c.rule.moveText(next))." : "Gatan städas nu, till kl. \(c.rule.endText).")
                    .font(BCFont.body(15)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                if denied || c.alerts().isEmpty {
                    Text(denied ? "Du får ingen notis, eftersom notiser är avstängda för Buyers Choice." : "Det är för nära inpå för en ny notis.")
                        .font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    if denied, let u = URL(string: UIApplication.openNotificationSettingsURLString) {
                        Link("Öppna Inställningar", destination: u).font(BCFont.semibold(14))
                    }
                } else {
                    Text("Du får en notis kvällen före och en sista gång innan det är dags. Skylten på gatan gäller.")
                        .font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Button("Bilen är flyttad") { Task { await watch.moved() } }
                    Button("Byt gata") { choosing = true }
                }
                .buttonStyle(PillButtonStyle())
                .padding(.top, 4)
            } else {
                Text("Var står bilen?").font(BCFont.semibold(16)).foregroundStyle(Theme.text)
                Text("Välj gatan, så får du en notis när bilen måste flyttas för städning. Finns för Göteborg.")
                    .font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                Button { choosing = true } label: { Label("Här står bilen", systemImage: "car.fill") }
                    .buttonStyle(PillButtonStyle(primary: true))
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: phase) { if phase == .active { Task { await watch.check() } } }
        .sheet(isPresented: $choosing) {
            CarSheet(address: address) { x, r in park(x, r) }
        }
        #if DEBUG
        .task {
            // Skärmbildsskriptet: -uiBil valj eller -uiBil star
            guard let v = UserDefaults.standard.string(forKey: "uiBil"), watch.car == nil else { return }
            if v == "valj" { choosing = true } else {
                watch.preview(ParkedCar(street: "Linnégatan", text: "Onsdagar klockan 02.00 - 07.00.",
                                               rule: CleaningRule(weekday: 3, start: 120, end: 420, weeks: 0, from: 101, to: 1231), since: Date()))
            }
        }
        #endif
    }

    private func park(_ x: ParkingNear.Cleaning, _ r: CleaningRule) {
        choosing = false
        Task { denied = !(await watch.park(ParkedCar(street: x.street, text: x.text, rule: r, since: Date(), address: address?.key ?? ""))) }
    }
}

/// Knappen på kartan när användaren har tryckt på en gata med städtid.
struct ParkHereButton: View {
    let cleaning: ParkingNear.Cleaning
    let rule: CleaningRule
    let address: String
    @State private var watch = CarWatch.shared
    @State private var denied = false

    var body: some View {
        if let c = watch.car, c.street == cleaning.street, c.text == cleaning.text {
            VStack(alignment: .leading, spacing: 6) {
                Label(denied ? "Bilen står här, men notiser är avstängda" : "Bilen står här, du får en notis", systemImage: "checkmark")
                    .font(BCFont.semibold(14)).foregroundStyle(Theme.accent)
                Button("Bilen är flyttad") { Task { await watch.moved() } }.buttonStyle(PillButtonStyle())
            }
        } else {
            Button {
                Task { denied = !(await watch.park(ParkedCar(street: cleaning.street, text: cleaning.text, rule: rule, since: Date(), address: address))) }
            } label: { Label("Här står bilen", systemImage: "car.fill") }
                .buttonStyle(PillButtonStyle(primary: true))
        }
    }
}

/// Välj gatan där bilen står: nära telefonen, nära adressen eller genom att söka.
struct CarSheet: View {
    let address: Address?
    let choose: (ParkingNear.Cleaning, CleaningRule) -> Void
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var location = LocationFetcher()
    @State private var data: ParkingData?
    @State private var loading = true
    @State private var locating = false
    @State private var query = ""
    @State private var here: [ParkingNear.Cleaning]?
    @State private var message: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Button { Task { await locate() } } label: {
                        Label(locating ? "Letar" : "Använd min position", systemImage: "location.fill")
                    }
                    .buttonStyle(PillButtonStyle(primary: true))
                    .disabled(locating || data == nil)
                    TextField("Eller sök gata", text: $query)
                        .font(BCFont.body(16)).autocorrectionDisabled()
                        .padding(14)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line))
                    if loading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if let data {
                        results(data)
                    } else {
                        Notice(text: "Städtiderna kunde inte hämtas. Kontrollera att du är ansluten till internet.")
                    }
                }
                .padding(20)
            }
            .background(Theme.bg)
            .navigationTitle("Var står bilen?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } } }
        }
        .task {
            data = await store.parking()
            loading = false
        }
    }

    @ViewBuilder private func results(_ data: ParkingData) -> some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        if let message, q.isEmpty { Notice(text: message) }
        if q.count >= 2 {
            list("Sökträffar", data.streets(matching: q), empty: "Staden har ingen städtid registrerad för en gata som heter så. Skylten på gatan gäller.")
        } else if let here {
            list("Nära dig", here, empty: "Staden har ingen städtid registrerad inom 60 m från dig. Skylten på gatan gäller.")
        } else if let a = address {
            list("Nära \(a.label)", Array(data.streets(e: a.e, n: a.n, radius: ParkingNear.radius).prefix(12)), empty: "Staden har ingen städtid registrerad inom 400 m från adressen.")
        }
    }

    @ViewBuilder private func list(_ title: String, _ rows: [ParkingNear.Cleaning], empty: String) -> some View {
        if rows.isEmpty {
            Notice(text: empty)
        } else {
            Text(title).font(BCFont.serif(18)).foregroundStyle(Theme.text)
            Text("Olika sidor av en gata kan ha olika tider. Välj den tid som står på skylten.")
                .font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, x in
                        if i > 0 { Hairline() }
                        row(x)
                    }
                }
            }
        }
    }

    private func row(_ x: ParkingNear.Cleaning) -> some View {
        Button { if let r = x.rule { choose(x, r) } } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(x.street).font(BCFont.semibold(15)).foregroundStyle(Theme.text)
                    Spacer()
                    if !x.lines.isEmpty { Text(Txt.dist(x.m)).font(BCFont.small).foregroundStyle(Theme.muted) }
                }
                Text(x.text).font(BCFont.small).foregroundStyle(Theme.muted)
                if x.rule == nil { Text("Appen kan inte räkna ut datumen för den här tiden.").font(BCFont.small).foregroundStyle(Theme.muted) }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(x.rule == nil)
    }

    private func locate() async {
        guard let data else { return }
        locating = true
        defer { locating = false }
        do {
            let p = Sweref.fromWGS84(try await location.current())
            message = nil
            query = ""
            here = data.streets(e: p.e, n: p.n, radius: 60)
        } catch {
            message = "Din position gick inte att hämta. Tillåt platstjänster för Buyers Choice i Inställningar, eller sök på gatan."
        }
    }
}
