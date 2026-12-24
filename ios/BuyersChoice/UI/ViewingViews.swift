import PhotosUI
import SwiftUI

/// Visningsläget: frågorna, anteckningar och foton samlade på en skärm att använda på plats.
struct ViewingView: View {
    let address: Address
    let questions: [Question]
    @Environment(UserStore.self) private var user
    @Environment(\.dismiss) private var dismiss
    @State private var camera = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var shown: Viewing.Note?
    @State private var removing: Viewing.Note?
    @State private var failed = false
    @FocusState private var focus: String?

    var body: some View {
        let key = address.key
        let v = user.viewing(key)
        let done = questions.filter { user.isChecked(key, $0.id) }.count
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Eyebrow("Visning")
                        FitText(address.label, sizes: [32, 28, 24, 20]) { BCFont.display($0, .largeTitle) }
                        Text("\(done) av \(questions.count) frågor avbockade").font(BCFont.body(15)).foregroundStyle(Theme.muted).monospacedDigit()
                    }
                    FlowLayout(spacing: 8) {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button { camera = true } label: { Label("Fota", systemImage: "camera") }.buttonStyle(PillButtonStyle(primary: true))
                        }
                        PhotosPicker(selection: $picked, maxSelectionCount: 10, matching: .images) { Label("Välj bilder", systemImage: "photo") }
                            .buttonStyle(PillButtonStyle())
                        Button { addText() } label: { Label("Anteckna", systemImage: "square.and.pencil") }.buttonStyle(PillButtonStyle())
                    }
                    if failed { Text("Bilden gick inte att spara.").font(BCFont.small) }

                    ForEach(v.notes) { n in note(n) }

                    Text("Frågor").font(BCFont.display(24)).foregroundStyle(Theme.text).padding(.top, 8)
                    ForEach(questions) { q in question(q, v) }
                    SourceText("Anteckningar, svar och foton ligger bara i telefonen. Fråga innan du fotar i någon annans hem.")
                }
                .padding(16)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Klar") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    if !v.isEmpty {
                        ShareLink(item: v.summary(label: address.label, questions: questions)) { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel("Dela anteckningarna")
                    }
                }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Klar") { focus = nil } }
            }
        }
        .fullScreenCover(isPresented: $camera) {
            CameraPicker { img in
                camera = false
                if let img { add(img) }
            }
            .ignoresSafeArea()
        }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            Task {
                for i in items {
                    if let d = try? await i.loadTransferable(type: Data.self), let img = UIImage(data: d) { add(img) } else { failed = true }
                }
                picked = []
            }
        }
        .sheet(item: $shown) { n in
            if let p = n.photo, let img = PhotoStore.load(p) {
                Image(uiImage: img).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black)
                    .presentationDragIndicator(.visible)
            }
        }
        .confirmationDialog("Ta bort anteckningen?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { n in
            Button("Ta bort", role: .destructive) { remove(n) }
        }
        // Skärmen ska inte släckas mitt i visningen.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func note(_ n: Viewing.Note) -> some View {
        Card(padding: 14) {
            if let p = n.photo {
                Button { shown = n } label: { PhotoThumb(name: p) }.buttonStyle(.plain).accessibilityLabel("Visa fotot större")
            }
            TextField(n.photo == nil ? "Skriv en anteckning" : "Vad visar bilden?", text: text(n), axis: .vertical)
                .font(BCFont.body(16)).focused($focus, equals: n.id.uuidString)
            HStack {
                Text(Txt.date(n.created, year: false) + " " + Sun.time(n.created)).font(BCFont.caption).foregroundStyle(Theme.faint).monospacedDigit()
                Spacer()
                Button { removing = n } label: { Image(systemName: "trash").foregroundStyle(Theme.muted).frame(width: 36, height: 28).contentShape(Rectangle()) }
                    .accessibilityLabel("Ta bort anteckningen")
            }
        }
    }

    private func question(_ q: Question, _ v: Viewing) -> some View {
        let on = user.isChecked(address.key, q.id)
        return Card(padding: 14) {
            Button { user.toggleChecked(address.key, q.id) } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 24)).foregroundStyle(on ? Theme.accent : Theme.faint)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(q.text).font(BCFont.medium(16)).foregroundStyle(Theme.text).multilineTextAlignment(.leading)
                        if !q.detail.isEmpty { Text(q.detail).font(BCFont.small).foregroundStyle(Theme.muted).multilineTextAlignment(.leading) }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
            TextField("Skriv svaret", text: Binding(get: { v.answers[q.id] ?? "" }, set: { t in update { $0.answers[q.id] = t.isEmpty ? nil : t } }), axis: .vertical)
                .font(BCFont.body(15)).focused($focus, equals: q.id)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel("Svar: \(q.text)")
        }
    }

    private func text(_ n: Viewing.Note) -> Binding<String> {
        Binding(get: { user.viewing(address.key).notes.first { $0.id == n.id }?.text ?? "" },
                set: { t in update { v in if let i = v.notes.firstIndex(where: { $0.id == n.id }) { v.notes[i].text = t } } })
    }

    private func update(_ f: (inout Viewing) -> Void) {
        var v = user.viewing(address.key)
        f(&v)
        user.setViewing(v, for: address.key)
    }

    private func addText() {
        let n = Viewing.Note()
        update { $0.notes.insert(n, at: 0) }
        focus = n.id.uuidString
    }

    private func add(_ img: UIImage) {
        guard let name = PhotoStore.save(img) else { failed = true; return }
        failed = false
        update { $0.notes.insert(Viewing.Note(photo: name), at: 0) }
    }

    private func remove(_ n: Viewing.Note) {
        if let p = n.photo { PhotoStore.delete(p) }
        update { $0.notes.removeAll { $0.id == n.id } }
    }
}

private struct PhotoThumb: View {
    let name: String
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Theme.subtle
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 200)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .task(id: name) {
            let n = name
            image = await Task.detached { PhotoStore.load(n)?.preparingThumbnail(of: CGSize(width: 1000, height: 1000)) }.value
        }
    }
}

private struct CameraPicker: UIViewControllerRepresentable {
    let onDone: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        c.delegate = context.coordinator
        return c
    }

    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onDone: (UIImage?) -> Void
        init(_ f: @escaping (UIImage?) -> Void) { onDone = f }

        func imagePickerController(_ p: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onDone(info[.originalImage] as? UIImage)
        }
        func imagePickerControllerDidCancel(_ p: UIImagePickerController) { onDone(nil) }
    }
}
