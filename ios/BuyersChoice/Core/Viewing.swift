import Foundation
import UIKit

/// Anteckningar från visningen. Ligger bara i telefonen.
struct Viewing: Codable, Equatable {
    struct Note: Codable, Equatable, Identifiable {
        var id = UUID()
        var created = Date()
        var text = ""
        /// Filnamn i PhotoStore.
        var photo: String?
    }

    /// Svar på frågorna i checklistan, per fråga.
    var answers: [String: String] = [:]
    var notes: [Note] = []

    var isEmpty: Bool { notes.isEmpty && answers.values.allSatisfy(\.isEmpty) }

    /// Allt som text, för att dela med någon.
    func summary(label: String, questions: [Question]) -> String {
        var out = ["Visning: \(label)"]
        let answered = questions.filter { !(answers[$0.id] ?? "").isEmpty }
        if !answered.isEmpty { out.append(answered.map { "\($0.text)\n\(answers[$0.id]!)" }.joined(separator: "\n\n")) }
        let texts = notes.map(\.text).filter { !$0.isEmpty }
        if !texts.isEmpty { out.append("Anteckningar\n" + texts.map { "– " + $0 }.joined(separator: "\n")) }
        return out.joined(separator: "\n\n")
    }
}

/// Foton från visningar, i appens egen mapp.
enum PhotoStore {
    static var folder: URL {
        let d = URL.applicationSupportDirectory.appending(path: "visning", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func url(_ name: String) -> URL { folder.appending(path: name) }

    /// Sparar bilden, högst 2000 punkter på längsta sidan.
    static func save(_ img: UIImage) -> String? {
        let k = min(1, 2000 / max(img.size.width, img.size.height, 1))
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        let s = CGSize(width: (img.size.width * k).rounded(), height: (img.size.height * k).rounded())
        let small = UIGraphicsImageRenderer(size: s, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: s)) }
        guard let d = small.jpegData(compressionQuality: 0.8) else { return nil }
        let name = UUID().uuidString + ".jpg"
        do { try d.write(to: url(name), options: .atomic); return name } catch { return nil }
    }

    static func load(_ name: String) -> UIImage? { UIImage(contentsOfFile: url(name).path) }
    static func delete(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }
}
