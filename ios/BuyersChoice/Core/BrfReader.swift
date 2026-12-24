import PDFKit
import UIKit
import Vision

/// Originalet som lästes in. Finns bara i minnet medan användaren kontrollerar värdena.
enum BrfOriginal: Sendable {
    case pdf(Data)
    case images([Data])

    var pageCount: Int {
        switch self {
        case .pdf(let d): return PDFDocument(data: d)?.pageCount ?? 0
        case .images(let list): return list.count
        }
    }

    /// Sidan som bild, för att jämföra med det som lästes av.
    func image(page: Int, width: CGFloat = 1400) -> UIImage? {
        switch self {
        case .pdf(let d):
            guard let p = PDFDocument(data: d)?.page(at: page - 1) else { return nil }
            return BrfReader.render(p, width: width)
        case .images(let list):
            return list.indices.contains(page - 1) ? UIImage(data: list[page - 1]) : nil
        }
    }
}

enum BrfReadError: LocalizedError {
    case unreadable, locked, noText
    var errorDescription: String? {
        switch self {
        case .unreadable: return "Filen gick inte att öppna. Välj en PDF eller en bild."
        case .locked: return "PDF:en är skyddad med lösenord och går inte att läsa."
        case .noText: return "Ingen text hittades. Prova en skarpare bild, eller fyll i siffrorna själv."
        }
    }
}

/// Läser text ur PDF:er och bilder. Allt görs i telefonen och inget skickas vidare.
enum BrfReader {
    static let maxPages = 60

    static func read(_ o: BrfOriginal, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> BrfReport {
        let work = Task.detached(priority: .userInitiated) {
            let read = try pages(o, progress: progress)
            guard read.contains(where: { !$0.text.isEmpty }) else { throw BrfReadError.noText }
            return BrfParser.parse(read)
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    static func pages(_ o: BrfOriginal, progress: (Int, Int) -> Void) throws -> [BrfPage] {
        var out: [BrfPage] = []
        switch o {
        case .pdf(let d):
            guard let doc = PDFDocument(data: d), doc.pageCount > 0 else { throw BrfReadError.unreadable }
            if doc.isLocked { throw BrfReadError.locked }
            let n = min(doc.pageCount, maxPages)
            for i in 0..<n {
                try Task.checkCancellation()
                progress(i + 1, n)
                try autoreleasepool {
                    guard let p = doc.page(at: i) else { return }
                    if let t = p.string, t.filter(\.isLetter).count >= 40 {
                        out.append(BrfPage(number: i + 1, words: hasKeyFigures(t) ? words(p, t) : [], text: t))
                    } else if let cg = render(p, width: 1800)?.cgImage {
                        out.append(page(i + 1, try recognize(cg)))
                    }
                }
            }
        case .images(let list):
            for (i, d) in list.enumerated() {
                try Task.checkCancellation()
                progress(i + 1, list.count)
                try autoreleasepool {
                    guard let img = UIImage(data: d), let cg = upright(img).cgImage else { throw BrfReadError.unreadable }
                    out.append(page(i + 1, try recognize(cg)))
                }
            }
        }
        return out
    }

    /// Bara sidor som nämner något av nyckeltalen behöver ordens lägen.
    private static func hasKeyFigures(_ t: String) -> Bool {
        let f = Txt.fold(t)
        return ["rantekanslighet", "skuldsattning", "sparande", "energikostnad", "arsavgift"].contains { f.contains($0) }
    }

    private static func words(_ p: PDFPage, _ t: String) -> [BrfWord] {
        let top = p.bounds(for: .mediaBox).maxY
        let rx = try! NSRegularExpression(pattern: #"\S+"#)
        let ns = t as NSString
        return rx.matches(in: t, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let b = p.selection(for: m.range)?.bounds(for: p), b.width > 0, b.height > 0 else { return nil }
            return BrfWord(text: ns.substring(with: m.range), x: b.minX, y: top - b.maxY, w: b.width, h: b.height)
        }
    }

    private static func page(_ n: Int, _ words: [BrfWord]) -> BrfPage {
        BrfPage(number: n, words: words, text: BrfParser.rows(words).map { $0.words.map(\.text).joined(separator: " ") }.joined(separator: "\n"))
    }

    static func recognize(_ cg: CGImage) throws -> [BrfWord] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        // Svenska finns bara i nyare iOS. Utan svenska läses å, ä och ö ändå tillräckligt bra, eftersom tolkningen bortser från prickarna.
        let have = (try? req.supportedRecognitionLanguages()) ?? []
        if let sv = have.first(where: { $0.hasPrefix("sv") }) {
            req.recognitionLanguages = [sv]
        } else {
            req.recognitionLanguages = ["de-DE", "en-US"].filter { have.contains($0) }
        }
        // Språkrättningen är gjord för löpande text och kan ändra siffror.
        req.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: cg).perform([req])
        let W = Double(cg.width), H = Double(cg.height)
        var out: [BrfWord] = []
        for o in req.results ?? [] {
            let all = o.topCandidates(5)
            guard let top = all.first else { continue }
            // En kort ruta med en siffra i är nästan alltid ett tal i tabellen. Går den bästa gissningen inte
            // att läsa som tal används den bästa som gör det.
            let short = top.string.count <= 8 && all.contains { $0.string.contains(where: \.isNumber) }
            let c = short && BrfReport.parse(top.string) == nil ? all.first { BrfReport.parse($0.string) != nil } ?? top : top
            let line = o.boundingBox
            let s = c.string
            for part in s.split(whereSeparator: \.isWhitespace) {
                let b = (try? c.boundingBox(for: part.startIndex..<part.endIndex))?.boundingBox ?? line
                out.append(BrfWord(text: String(part), x: b.minX * W, y: (1 - line.maxY) * H, w: b.width * W, h: line.height * H))
            }
        }
        return out
    }

    static func render(_ p: PDFPage, width: CGFloat) -> UIImage? {
        let box = p.bounds(for: .mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let turned = p.rotation % 180 != 0
        let w = turned ? box.height : box.width, h = turned ? box.width : box.height
        return p.thumbnail(of: CGSize(width: width, height: width * h / w), for: .mediaBox)
    }

    /// Vrider bilden rätt och minskar mycket stora foton.
    static func upright(_ img: UIImage) -> UIImage {
        let k = min(1, 3000 / max(img.size.width, img.size.height, 1))
        if img.imageOrientation == .up, k == 1, img.scale == 1 { return img }
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        let s = CGSize(width: img.size.width * k, height: img.size.height * k)
        return UIGraphicsImageRenderer(size: s, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: s)) }
    }
}
