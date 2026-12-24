import SwiftUI

/// Inmatningsfält för ett tal. Skickar nil när fältet är tomt eller inte går att läsa.
struct NumberField: View {
    let title: String
    let hint: String
    let value: Double?
    let onChange: (Double?) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(BCFont.medium(12, .caption)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
            TextField(hint, text: $text)
                .font(BCFont.medium(16)).keyboardType(.decimalPad).focused($focused)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel(title)
        }
        .onAppear { text = value.map(BrfReport.number) ?? "" }
        .onChange(of: text) { _, t in if focused { onChange(BrfReport.parse(t)) } }
        .onChange(of: focused) { _, f in if !f { text = value.map(BrfReport.number) ?? "" } }
        .onChange(of: value) { _, v in if !focused { text = v.map(BrfReport.number) ?? "" } }
    }
}

struct CostSection: View {
    let address: Address
    @Environment(UserStore.self) private var user

    var body: some View {
        let key = address.key
        let c = user.cost(key)
        let villa = user.form(key) == .villa
        let sensitivity = villa ? nil : user.brf(key)?.latest(.ranta)?.value
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Boendekostnad", lead: "Fyll i priset och räntan du har fått från banken, så räknar appen ut vad bostaden kostar i månaden.")
            Card {
                Picker("Boendeform", selection: Binding(get: { villa }, set: { user.setForm($0 ? .villa : .bostadsratt, for: key) })) {
                    Text("Bostadsrätt").tag(false)
                    Text("Villa eller radhus").tag(true)
                }
                .pickerStyle(.segmented)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 12) {
                    field("Pris, kr", "t.ex. 3 500 000", \.pris, c)
                    field("Kontantinsats, kr", "t.ex. 525 000", \.insats, c)
                    field("Bolåneränta, %", "t.ex. 3,2", \.ranta, c)
                    field("Drift per månad, kr", "t.ex. 600", \.drift, c)
                    if villa {
                        field("Taxeringsvärde, kr", "t.ex. 2 400 000", \.taxering, c)
                        field("Befintliga pantbrev, kr", "t.ex. 1 500 000", \.pantbrev, c)
                    } else {
                        field("Månadsavgift, kr", "t.ex. 4 300", \.man, c)
                    }
                }
                Stepper(value: Binding(get: { c.personer }, set: { v in update { $0.personer = v } }), in: 1...4) {
                    Text(c.personer == 1 ? "1 låntagare" : "\(c.personer) låntagare").font(BCFont.body(15))
                }
                if villa {
                    Toggle(isOn: Binding(get: { c.nybyggd }, set: { v in update { $0.nybyggd = v } })) {
                        Text("Nybyggt: värdeåret ger ingen fastighetsavgift än").font(BCFont.body(15))
                    }
                    .tint(Theme.accent)
                }
            }
            if let r = c.result(villa: villa) {
                result(c, r, villa: villa, sensitivity: sensitivity)
            }
        }
    }

    @ViewBuilder private func result(_ c: HousingCost, _ r: HousingCost.Result, villa: Bool, sensitivity: Double?) -> some View {
        Card(fill: Theme.accentSoft) {
            Eyebrow("Kostnad per månad")
            Text(kr(r.total)).font(BCFont.display(34, .largeTitle)).foregroundStyle(Theme.accent).monospacedDigit()
            Text("Lån \(kr(r.loan)), \(BrfReport.number((r.ltv * 1000).rounded() / 10)) % av priset.").font(BCFont.small).foregroundStyle(Theme.muted)
            if r.ltv > HousingCost.Rules.maxLoan {
                Text("Bolånet får vara högst 90 % av bostadens värde. Resten behöver finansieras på annat sätt, och då kan räntan och avdraget bli annorlunda.")
                    .font(BCFont.small).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(r.rows) { line($0) }
        }
        Card {
            Text("Om räntan stiger").font(BCFont.serif(20)).foregroundStyle(Theme.text)
            ForEach([1.0, 2.0], id: \.self) { p in
                if let x = c.result(villa: villa, extra: p, sensitivity: sensitivity) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(p == 1 ? "1 procentenhet" : "2 procentenheter").font(BCFont.body(15))
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(kr(x.total)).font(BCFont.semibold(16)).monospacedDigit()
                            Text("+\(kr(x.total - r.total))").font(BCFont.small).foregroundStyle(Theme.muted).monospacedDigit()
                        }
                    }
                }
            }
            if !villa {
                Text(sensitivity != nil
                    ? "Föreningens lån är inräknade: avgiften antas stiga enligt räntekänsligheten i årsredovisningen."
                    : "Bara ditt eget lån är inräknat. Läs in årsredovisningen under Föreningens ekonomi, så räknas även föreningens lån med.")
                    .font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        if !r.once.isEmpty {
            Card {
                Text("Engångskostnader vid köpet").font(BCFont.serif(20)).foregroundStyle(Theme.text)
                ForEach(r.once) { line($0) }
            }
        }
        SourceText("Källa: Skatteverket (fastighetsavgift för inkomståret 2027, skattereduktion för ränta), reglerna om amortering och bolånetak från 1 april 2026, och Lantmäteriets avgifter för lagfart och pantbrev. Hämtat 2026-12-24. Beräkningen är en uppskattning. Banken kan kräva mer, och ränteavdraget förutsätter att du betalar tillräckligt med skatt.")
    }

    private func line(_ r: HousingCost.Row) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Hairline()
            HStack(alignment: .firstTextBaseline) {
                Text(r.title).font(BCFont.medium(15)).foregroundStyle(Theme.text)
                Spacer()
                Text(kr(r.value)).font(BCFont.semibold(15)).foregroundStyle(Theme.text).monospacedDigit()
            }
            .padding(.top, 8)
            Text(r.detail).font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func kr(_ v: Double) -> String { BrfReport.number(v.rounded()) + "\u{a0}kr" }

    private func field(_ title: String, _ hint: String, _ path: WritableKeyPath<HousingCost, Double?>, _ c: HousingCost) -> some View {
        NumberField(title: title, hint: hint, value: c[keyPath: path]) { v in update { $0[keyPath: path] = v } }
    }

    private func update(_ f: (inout HousingCost) -> Void) {
        var c = user.cost(address.key)
        f(&c)
        user.setCost(c, for: address.key)
    }
}
