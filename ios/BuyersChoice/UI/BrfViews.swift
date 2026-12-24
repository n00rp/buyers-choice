import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

/// En årsredovisning på väg in: en fil eller bilder som ska läsas av, eller uppgifter att ändra för hand.
struct BrfJob: Identifiable {
    enum Source {
        case file(URL)
        case original(BrfOriginal)
        case draft(BrfReport)
    }
    let id = UUID()
    let source: Source
}

/// Påminnelsen som följer med överallt där avlästa siffror visas.
struct BrfWarning: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                .padding(.top, 1)
            Text(text).font(BCFont.medium(14)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Avsnittet i rapporten

struct BrfSection: View {
    let address: Address
    @Environment(UserStore.self) private var user
    @State private var job: BrfJob?
    @State private var pickFile = false
    @State private var pickPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var scan = false
    @State private var scanned: [Data] = []
    @State private var error: String?
    @State private var confirmRemove = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Föreningens ekonomi", lead: "När du köper en bostadsrätt delar du på föreningens lån, avgifter och underhåll. Siffrorna står i årsredovisningen, som du får av mäklaren eller föreningen.")
            if let r = user.brf(address.key) {
                BrfResult(key: address.key, report: r)
                Card(padding: 16) {
                    FlowLayout(spacing: 8) {
                        Button("Ändra siffrorna") { job = BrfJob(source: .draft(r)) }.buttonStyle(PillButtonStyle())
                        Menu("Läs in en annan") { inputs }.buttonStyle(PillButtonStyle())
                        Button("Ta bort") { confirmRemove = true }.buttonStyle(PillButtonStyle())
                    }
                    if let error { Text(error).font(BCFont.small).foregroundStyle(Theme.text) }
                }
            } else {
                Card {
                    Text("Läs in årsredovisningen").font(BCFont.serif(20)).foregroundStyle(Theme.text)
                    Text("Appen letar upp de viktigaste siffrorna och förklarar vad de betyder för dig. Allt läses av i telefonen och filen sparas inte.")
                        .font(BCFont.body(15)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    FlowLayout(spacing: 8) { inputs.buttonStyle(PillButtonStyle()) }
                    BrfWarning(text: "Avläsningen kan bli fel. Du får jämföra siffrorna med originalet innan de sparas.")
                    if let error { Text(error).font(BCFont.small).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true) }
                    SourceText("Fotar du räcker det med sidan som heter Flerårsöversikt, i början av årsredovisningen. Där står nyckeltalen som varje förening ska redovisa.")
                }
            }
        }
        .fileImporter(isPresented: $pickFile, allowedContentTypes: [.pdf, .image]) { r in
            switch r {
            case .success(let url): start(.file(url))
            case .failure: error = BrfReadError.unreadable.errorDescription
            }
        }
        .photosPicker(isPresented: $pickPhotos, selection: $photos, maxSelectionCount: 20, selectionBehavior: .ordered, matching: .images)
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            Task { await load(items) }
        }
        .fullScreenCover(isPresented: $scan, onDismiss: {
            if !scanned.isEmpty { start(.original(.images(scanned))); scanned = [] }
        }) {
            DocumentCamera { scanned = $0; scan = false }.ignoresSafeArea()
        }
        .sheet(item: $job) { j in
            NavigationStack {
                BrfReview(job: j, label: address.label, existing: user.brf(address.key)) { r in
                    save(r)
                    job = nil
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { job = nil } } }
            }
            .interactiveDismissDisabled()
        }
        .confirmationDialog("Ta bort uppgifterna om föreningen?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Ta bort", role: .destructive) { user.setBrf(nil, for: address.key) }
        }
        #if DEBUG
        .task {
            if UserDefaults.standard.string(forKey: "uiBrf") == "granska" { job = BrfJob(source: .original(.pdf(BrfExample.pdf))) }
        }
        #endif
    }

    @ViewBuilder private var inputs: some View {
        Button { pickFile = true } label: { Label("Välj PDF", systemImage: "doc") }
        if VNDocumentCameraViewController.isSupported {
            Button { scan = true } label: { Label("Fota sidorna", systemImage: "camera") }
        }
        Button { pickPhotos = true } label: { Label("Välj bilder", systemImage: "photo") }
        Button { start(.draft(BrfReport())) } label: { Label("Fyll i själv", systemImage: "pencil") }
    }

    private func start(_ s: BrfJob.Source) {
        error = nil
        job = BrfJob(source: s)
    }

    private func load(_ items: [PhotosPickerItem]) async {
        var list: [Data] = []
        for i in items { if let d = try? await i.loadTransferable(type: Data.self) { list.append(d) } }
        photos = []
        if list.isEmpty { error = "Bilderna gick inte att öppna." } else { start(.original(.images(list))) }
    }

    private func save(_ r: BrfReport) {
        user.setBrf(r, for: address.key)
        user.setForm(.bostadsratt, for: address.key)
    }
}

// MARK: - Resultatet

struct BrfResult: View {
    let key: String
    let report: BrfReport
    @Environment(UserStore.self) private var user
    @State private var kvm = ""
    @State private var man = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if report.scanned {
                BrfWarning(text: "Siffrorna är avlästa automatiskt och kan vara fel. Kontrollera dem mot årsredovisningen innan du bestämmer dig.")
            }
            Card {
                Eyebrow(report.namn.isEmpty ? "Ur årsredovisningen" : report.namn)
                Text("Börja med de här fyra").font(BCFont.serif(22)).foregroundStyle(Theme.text)
                ForEach(BrfKey.first) { k in
                    Hairline()
                    figure(k)
                }
            }
            Card(fill: Theme.accentSoft) {
                Text("Din lägenhet").font(BCFont.serif(22)).foregroundStyle(Theme.text)
                HStack(spacing: 10) {
                    field("Boarea, kvm", $kvm, "t.ex. 68")
                    field("Månadsavgift, kr", $man, "t.ex. 4 300")
                }
                ForEach(report.calculations) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.value).font(BCFont.serif(24)).foregroundStyle(Theme.accent).monospacedDigit()
                        Text(c.text).font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if report.calculations.isEmpty {
                    Text("Fyll i uppgifterna från annonsen, så räknar appen ut vad föreningens siffror betyder för lägenheten.")
                        .font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                } else {
                    SourceText("Uppskattning utifrån boarean. Föreningen fördelar egentligen lån och avgifter efter andelstal, som kan skilja sig från boarean.")
                }
            }
            .id("foreningLagenhet")
            Card {
                Text("Mer om föreningen").font(BCFont.serif(22)).foregroundStyle(Theme.text)
                FactRow(title: "Marken", text: markText)
                ForEach(BrfKey.more) { k in
                    Hairline()
                    figure(k)
                }
                SourceText("Källa: föreningens årsredovisning. Nyckeltalen och hur de räknas fram anges i Bokföringsnämndens allmänna råd BFNAR 2023:1. Appen värderar inte nivåerna, eftersom de beror på bland annat husets ålder, läge och vad som nyligen har renoverats.")
            }
            if !report.quotes.isEmpty {
                Card {
                    Text("Det står i årsredovisningen").font(BCFont.serif(22)).foregroundStyle(Theme.text)
                    ForEach(report.quotes) { q in
                        Hairline()
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(q.topic.title) · sidan \(q.page)").font(BCFont.medium(12, .caption)).foregroundStyle(Theme.muted)
                            Text("”\(q.text)”").font(BCFont.body(15)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    SourceText("Appen letar efter meningar om bland annat avgifter, stammar och lån. Det kan stå mer i årsredovisningen, så läs den också själv.")
                }
            }
        }
        .onAppear {
            kvm = report.kvm.map(BrfReport.number) ?? ""
            man = report.man.map(BrfReport.number) ?? ""
        }
    }

    private var markText: String {
        switch report.mark {
        case .ager: return "Föreningen äger marken."
        case .tomtratt: return "Föreningen har tomträtt. Den hyr marken, oftast av kommunen, och betalar en avgäld som kan ändras."
        case nil: return "Framgår inte av det som är inläst. Fråga om föreningen äger marken eller har tomträtt."
        }
    }

    private func figure(_ k: BrfKey) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(k.title).font(BCFont.semibold(15)).foregroundStyle(Theme.text)
            if let v = report.latest(k) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(k.format(v.value)).font(BCFont.serif(26)).foregroundStyle(Theme.text).monospacedDigit()
                    if let y = v.year { Text(String(y)).font(BCFont.small).foregroundStyle(Theme.muted) }
                }
                if let o = report.oldest(k), let y = o.year {
                    Text("\(String(y)): \(k.format(o.value))").font(BCFont.small).foregroundStyle(Theme.muted).monospacedDigit()
                }
            } else {
                Text("Hittades inte").font(BCFont.body(15)).foregroundStyle(Theme.faint)
            }
            Text(k.explanation).font(BCFont.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if report.latest(k) != nil, let p = report.pages[k.rawValue] {
                Text("Sidan \(p)").font(BCFont.caption).foregroundStyle(Theme.faint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func field(_ title: String, _ text: Binding<String>, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(BCFont.medium(12, .caption)).foregroundStyle(Theme.muted)
            TextField(hint, text: text)
                .font(BCFont.medium(16)).keyboardType(.decimalPad)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel(title)
        }
        .onChange(of: text.wrappedValue) { _, _ in store() }
    }

    private func store() {
        var r = report
        r.kvm = BrfReport.parse(kvm)
        r.man = BrfReport.parse(man)
        if r != report { user.setBrf(r, for: key) }
    }
}

// MARK: - Läsa av och kontrollera

struct BrfReview: View {
    let job: BrfJob
    let label: String
    var existing: BrfReport?
    let onSave: (BrfReport) -> Void

    @State private var draft: BrfReport?
    @State private var original: BrfOriginal?
    @State private var progress: (Int, Int)?
    @State private var error: String?
    @State private var years: [String] = []
    @State private var fields: [BrfKey: [String]] = [:]
    @State private var showPage: PageRef?

    private struct PageRef: Identifiable { let id: Int }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let error {
                    Text("Det gick inte att läsa av").font(BCFont.display(26)).foregroundStyle(Theme.text)
                    Text(error).font(BCFont.body(16)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    Button("Fyll i själv") { self.error = nil; edit(BrfReport()) }.buttonStyle(PillButtonStyle(primary: true))
                } else if let draft {
                    form(draft)
                } else {
                    VStack(spacing: 14) {
                        ProgressView()
                        Text(progress.map { "Läser sida \($0.0) av \($0.1)" } ?? "Öppnar årsredovisningen")
                            .font(BCFont.body(16)).foregroundStyle(Theme.muted).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity).padding(.top, 120)
                }
            }
            .padding(16)
            .padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.bg)
        .navigationTitle(label)
        .navigationBarTitleDisplayMode(.inline)
        .task { await run() }
        .sheet(item: $showPage) { p in
            if let original { BrfOriginalView(original: original, page: p.id) }
        }
    }

    @ViewBuilder private func form(_ d: BrfReport) -> some View {
        let missing = BrfKey.allCases.filter { k in !(fields[k] ?? []).contains { !$0.isEmpty } }
        Text(d.scanned ? "Kontrollera siffrorna" : "Fyll i siffrorna").font(BCFont.display(28)).foregroundStyle(Theme.text)
        if d.scanned {
            BrfWarning(text: "Avläsningen kan bli fel. Jämför varje siffra med originalet och rätta det som inte stämmer. Appen kan ha läst fel rad eller fel år.")
        } else {
            Text("Siffrorna står i årsredovisningen under Flerårsöversikt. Fyll i det du hittar och lämna resten tomt.")
                .font(BCFont.body(15)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        if d.scanned, !missing.isEmpty {
            Notice(text: missing.count == BrfKey.allCases.count
                ? "Inga nyckeltal hittades. Fyll i dem själv, eller prova med sidan som heter Flerårsöversikt."
                : "Hittades inte: \(missing.map { $0.title.lowercased() }.joined(separator: ", ")). Titta efter dem i originalet.")
        }
        Card(padding: 16) {
            input("Föreningens namn", Binding(get: { draft?.namn ?? "" }, set: { draft?.namn = $0 }), keyboard: .default)
            Text("Räkenskapsår").font(BCFont.semibold(15)).foregroundStyle(Theme.text)
            grid { i in input("Kolumn \(i + 1)", year(i), bad: !years[i].isEmpty && yearValue(years[i]) == nil, keyboard: .numberPad) }
            Text("Marken").font(BCFont.semibold(15)).foregroundStyle(Theme.text)
            Picker("Marken", selection: Binding(get: { draft?.mark }, set: { draft?.mark = $0 })) {
                Text("Vet inte").tag(BrfReport.Mark?.none)
                Text("Äger").tag(BrfReport.Mark?.some(.ager))
                Text("Tomträtt").tag(BrfReport.Mark?.some(.tomtratt))
            }
            .pickerStyle(.segmented)
        }
        ForEach(BrfKey.first + BrfKey.more) { k in
            Card(padding: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(k.title).font(BCFont.semibold(16)).foregroundStyle(Theme.text)
                    Text(k.isPercent ? "Procent" : "Kronor per kvm").font(BCFont.small).foregroundStyle(Theme.muted)
                }
                grid { i in input(years[i].isEmpty ? "Kolumn \(i + 1)" : years[i], cell(k, i), bad: isBad(k, i), keyboard: .numbersAndPunctuation) }
                if (0..<years.count).contains(where: { isBad(k, $0) }) {
                    Text("Kontrollera talet. Det går inte att läsa eller är ovanligt stort eller litet.").font(BCFont.small).foregroundStyle(Theme.text)
                }
                if original != nil, let p = d.pages[k.rawValue] {
                    Button { showPage = PageRef(id: p) } label: { Label("Visa originalet, sidan \(p)", systemImage: "doc.text.magnifyingglass") }
                        .font(BCFont.medium(14)).foregroundStyle(Theme.accent)
                }
            }
        }
        if original != nil {
            Button { showPage = PageRef(id: d.pages.values.min() ?? 1) } label: { Label("Bläddra i originalet", systemImage: "doc.text") }
                .buttonStyle(PillButtonStyle())
        }
        Button { save() } label: {
            Text(d.scanned ? "Spara, jag har kontrollerat siffrorna" : "Spara").frame(maxWidth: .infinity)
        }
        .buttonStyle(PillButtonStyle(primary: true))
        .disabled(!canSave)
        .opacity(canSave ? 1 : 0.4)
        SourceText("Uppgifterna sparas bara i telefonen. Filen eller bilderna sparas inte i appen.")
    }

    // MARK: Fälten

    private func grid<V: View>(@ViewBuilder _ cell: @escaping (Int) -> V) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(years.indices, id: \.self) { cell($0) }
        }
    }

    private func input(_ title: String, _ text: Binding<String>, bad: Bool = false, keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(BCFont.medium(12, .caption)).foregroundStyle(Theme.muted).lineLimit(1)
            TextField("Saknas", text: text)
                .font(BCFont.medium(16)).monospacedDigit().keyboardType(keyboard).autocorrectionDisabled()
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(bad ? Theme.text : .clear, lineWidth: 1.5))
                .accessibilityLabel(title)
        }
    }

    private func year(_ i: Int) -> Binding<String> {
        Binding(get: { years.indices.contains(i) ? years[i] : "" }, set: { if years.indices.contains(i) { years[i] = $0 } })
    }

    private func cell(_ k: BrfKey, _ i: Int) -> Binding<String> {
        Binding(get: { text(k, i) }, set: { v in
            if fields[k]?.indices.contains(i) == true { fields[k]?[i] = v }
        })
    }

    private func text(_ k: BrfKey, _ i: Int) -> String {
        guard let f = fields[k], f.indices.contains(i) else { return "" }
        return f[i]
    }

    private func yearValue(_ s: String) -> Int? {
        guard let y = Int(s.trimmingCharacters(in: .whitespaces)), (1990...2100).contains(y) else { return nil }
        return y
    }

    private func isBad(_ k: BrfKey, _ i: Int) -> Bool {
        let t = text(k, i)
        if t.isEmpty { return false }
        guard let v = BrfReport.parse(t) else { return true }
        return !k.range.contains(v)
    }

    private var canSave: Bool {
        let all = BrfKey.allCases.flatMap { fields[$0] ?? [] }.filter { !$0.isEmpty }
        return !all.isEmpty && all.allSatisfy { BrfReport.parse($0) != nil } && years.allSatisfy { $0.isEmpty || yearValue($0) != nil }
    }

    // MARK: Flödet

    private func run() async {
        guard draft == nil, error == nil else { return }
        switch job.source {
        case .draft(let r): edit(r)
        case .original(let o): await read(o)
        case .file(let url):
            guard let o = try? Self.open(url) else { error = BrfReadError.unreadable.errorDescription; return }
            await read(o)
        }
    }

    private static func open(_ url: URL) throws -> BrfOriginal {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        // Filer som delas till appen läggs som en kopia i Inbox. Den behövs inte längre.
        if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
        return data.starts(with: Data("%PDF".utf8)) || url.pathExtension.lowercased() == "pdf" ? .pdf(data) : .images([data])
    }

    private func read(_ o: BrfOriginal) async {
        original = o
        do {
            var r = try await BrfReader.read(o) { i, n in Task { @MainActor in progress = (i, n) } }
            r.kvm = existing?.kvm
            r.man = existing?.man
            Log.write("Årsredovisning: \(r.foundKeys.count) nyckeltal, \(r.years.count) år")
            edit(r)
        } catch is CancellationError {
        } catch {
            self.error = (error as? BrfReadError)?.errorDescription ?? BrfReadError.unreadable.errorDescription
        }
    }

    private func edit(_ r: BrfReport) {
        let now = Calendar(identifier: .gregorian).component(.year, from: Date())
        let list: [Int?] = r.years.isEmpty ? [now - 1, now - 2, now - 3] : r.years
        years = list.map { $0.map { String($0) } ?? "" }
        for k in BrfKey.allCases {
            let v = r[k]
            fields[k] = list.indices.map { i in v.indices.contains(i) ? v[i].map(BrfReport.number) ?? "" : "" }
        }
        draft = r
    }

    private func save() {
        guard canSave, var r = draft else { return }
        r.years = years.map(yearValue)
        for k in BrfKey.allCases {
            let v = (fields[k] ?? []).map { BrfReport.parse($0) }
            r.values[k.rawValue] = v.contains { $0 != nil } ? v : nil
        }
        onSave(r)
    }
}

/// Originalets sidor, för att jämföra med det som lästes av.
struct BrfOriginalView: View {
    let original: BrfOriginal
    @State var page: Int
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var missing = false
    @State private var zoomed = false

    var body: some View {
        NavigationStack {
            GeometryReader { g in
                ScrollView([.horizontal, .vertical]) {
                    if let image {
                        let w = g.size.width * (zoomed ? 2.2 : 1)
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(width: w)
                            .onTapGesture(count: 2) { withAnimation { zoomed.toggle() } }
                            .accessibilityLabel("Sidan \(page) i originalet")
                    } else if missing {
                        Text("Sidan gick inte att visa.").font(BCFont.body(16)).foregroundStyle(Theme.muted).padding(40)
                    } else {
                        ProgressView().padding(40)
                    }
                }
            }
            .background(Theme.subtle)
            .navigationTitle("Sidan \(page)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Stäng") { dismiss() } }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { page -= 1 } label: { Image(systemName: "chevron.left") }.disabled(page <= 1).accessibilityLabel("Förra sidan")
                    Spacer()
                    Button(zoomed ? "Zooma ut" : "Zooma in") { withAnimation { zoomed.toggle() } }
                    Spacer()
                    Button { page += 1 } label: { Image(systemName: "chevron.right") }.disabled(page >= original.pageCount).accessibilityLabel("Nästa sida")
                }
            }
            .task(id: page) {
                let o = original, p = page
                let img = await Task.detached { o.image(page: p) }.value
                guard p == page else { return }
                image = img
                missing = img == nil
            }
        }
    }
}

// MARK: - PDF som delas till appen

/// Väljer vilken adress en delad årsredovisning gäller, bland sparade och senast öppnade.
struct BrfIncomingView: View {
    let job: BrfJob
    let onDone: (Int) -> Void
    @Environment(DataStore.self) private var store
    @Environment(UserStore.self) private var user
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Address?

    var body: some View {
        let keys = user.saved + user.recent.filter { !user.saved.contains($0) }
        NavigationStack {
            Group {
                if let a = chosen {
                    BrfReview(job: job, label: a.label, existing: user.brf(a.key)) { r in
                        user.setBrf(r, for: a.key)
                        user.setForm(.bostadsratt, for: a.key)
                        onDone(a.id)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Vilken adress gäller årsredovisningen?").font(BCFont.display(26)).foregroundStyle(Theme.text)
                            if keys.isEmpty {
                                Text("Sök upp adressen i appen först. Läs sedan in årsredovisningen under Föreningens ekonomi i rapporten.")
                                    .font(BCFont.body(16)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                            } else if !store.isReady {
                                ProgressView()
                            }
                            ForEach(keys, id: \.self) { key in
                                if let a = store.address(key: key) {
                                    Button { chosen = a } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(a.label).font(BCFont.medium(16)).foregroundStyle(Theme.text)
                                                Text(store.kommun(a).namn).font(BCFont.small).foregroundStyle(Theme.muted)
                                            }
                                            Spacer()
                                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.faint)
                                        }
                                        .padding(16)
                                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                    }
                    .background(Theme.bg)
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } } }
        }
        .interactiveDismissDisabled()
        .task(id: store.isReady) { if store.isReady { await store.ensure(keys: keys) } }
    }
}

/// Apples dokumentkamera, som hittar sidans kanter och rätar upp den.
struct DocumentCamera: UIViewControllerRepresentable {
    let onDone: ([Data]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let c = VNDocumentCameraViewController()
        c.delegate = context.coordinator
        return c
    }

    func updateUIViewController(_ c: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onDone: ([Data]) -> Void
        init(_ f: @escaping ([Data]) -> Void) { onDone = f }

        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            onDone((0..<scan.pageCount).compactMap { scan.imageOfPage(at: $0).jpegData(compressionQuality: 0.9) })
        }
        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { onDone([]) }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError error: Error) { onDone([]) }
    }
}
