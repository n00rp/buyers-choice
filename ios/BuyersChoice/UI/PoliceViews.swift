import SwiftUI

/// Polisens händelser nära adressen, bara i Göteborg.
struct PoliceSection: View {
    let model: ReportModel
    @State private var all = false
    private static let limit = 5

    var body: some View {
        let items = PoliceItem.near(model.address, data: model.police)
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Polisens händelser", lead: "Händelser som polisen har publicerat och som har en plats nära adressen. Det är ett urval av polisens utryckningar och ingen brottsstatistik, så det går inte att jämföra områden med hjälp av listan.")
            if let data = model.police {
                let since = PermitItem.date(data.since).map { " sedan \($0)" } ?? ""
                if items.isEmpty {
                    Notice(text: "Appen har inte hittat någon händelse nära adressen\(since).")
                } else {
                    Card(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(items.prefix(all ? items.count : PoliceSection.limit).enumerated()), id: \.element.id) { i, x in
                                if i > 0 { Hairline() }
                                PoliceRow(item: x)
                            }
                        }
                    }
                    if items.count > PoliceSection.limit {
                        Button(all ? "Visa färre" : "Visa alla \(items.count)") {
                            withAnimation(.easeInOut(duration: 0.2)) { all.toggle() }
                        }
                        .buttonStyle(PillButtonStyle())
                    }
                }
                SourceText("Platsen är utläst ur polisens text och är en gata, en hållplats eller en stadsdel, aldrig en exakt adress. Händelser inom 1 km visas, eller i samma stadsdel. \(data.unplaced) av \(data.unplaced + data.items.count) händelser i Göteborg\(since) saknar plats som går att hitta och visas inte. Källa: Polisen, öppna data.\(data.updated.map { " Uppgifterna hämtades \($0)." } ?? "")")
            } else if model.loading {
                Card { ProgressView().frame(maxWidth: .infinity) }
            } else {
                Notice(text: "Polisens händelser kunde inte hämtas.")
            }
        }
    }
}

struct PoliceRow: View {
    let item: PoliceItem
    /// Utan luft runt om, för rutan på kartan.
    var compact = false

    var body: some View {
        let ev = item.event
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(ev.typ).font(BCFont.semibold(15)).foregroundStyle(Theme.text)
                Spacer()
                Text(item.distanceText).font(BCFont.small).foregroundStyle(Theme.muted)
            }
            Text("\(ev.plats) · \(ev.timeText)").font(BCFont.small).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let u = ev.url {
                Link(destination: u) { Label("Läs hos polisen", systemImage: "arrow.up.right.square") }
                    .font(BCFont.semibold(14)).padding(.top, 2)
                    .accessibilityLabel("Läs om \(ev.typ), \(ev.plats), hos polisen")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(compact ? 0 : 16)
    }
}
