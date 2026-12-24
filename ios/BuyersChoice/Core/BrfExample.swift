#if DEBUG
import UIKit

/// Påhittad årsredovisning för tester och skärmbilder. Finns inte i den version som släpps.
enum BrfExample {
    static let rows: [(String, [String])] = [
        ("Årsavgift per kvm upplåten med bostadsrätt, kr", ["905", "850", "790"]),
        ("Skuldsättning per kvm, kr", ["6 300", "6 450", "6 100"]),
        ("Skuldsättning per kvm upplåten med bostadsrätt, kr", ["7 000", "7 150", "6 800"]),
        ("Sparande per kvm, kr", ["230", "-12", "190"]),
        ("Räntekänslighet, %", ["7,7", "8,4", "8,6"]),
        ("Energikostnad per kvm, kr", ["200", "215", "240"]),
        ("Årsavgifternas andel av rörelseintäkterna, %", ["90", "89", "0"]),
    ]

    static let text = [
        "Marken innehas med tomträtt.",
        "Årsavgifterna höjdes med 6 % den 1 januari 2025.",
        "Styrelsen planerar stambyte i huset under 2031.",
        "Föreningen har en underhållsplan som sträcker sig till 2055.",
    ]

    static let size = CGSize(width: 595, height: 842)

    private static func draw(page: Int) {
        func put(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 10, right: Bool = false) {
            let a = NSAttributedString(string: s, attributes: [.font: UIFont.systemFont(ofSize: size), .foregroundColor: UIColor.black])
            a.draw(at: CGPoint(x: right ? x - a.size().width : x, y: y))
        }
        if page == 1 {
            put("Årsredovisning 2025", 60, 90, 24)
            put("Brf Exempelgården", 60, 130, 18)
            put("Alla uppgifter i den här årsredovisningen är påhittade och används som exempel.", 60, 170)
            return
        }
        put("Förvaltningsberättelse", 60, 60, 16)
        for (i, s) in text.enumerated() { put(s, 60, 100 + CGFloat(i) * 18) }
        put("Flerårsöversikt", 60, 200, 14)
        let xs: [CGFloat] = [400, 465, 530]
        for (x, y) in zip(xs, ["2025", "2024", "2023"]) { put(y, x, 230, right: true) }
        for (i, r) in rows.enumerated() {
            let y = 250 + CGFloat(i) * 20
            put(r.0, 60, y)
            for (x, v) in zip(xs, r.1) { put(v, x, y, right: true) }
        }
    }

    static var pdf: Data {
        UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { c in
            for p in 1...2 { c.beginPage(); draw(page: p) }
        }
    }

    /// Sidan med nyckeltalen som bild, som ett foto utan text i filen.
    static var image: Data {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 3
        return UIGraphicsImageRenderer(size: size, format: f).pngData { c in
            UIColor.white.setFill()
            c.fill(CGRect(origin: .zero, size: size))
            draw(page: 2)
        }
    }

    static var report: BrfReport {
        var r = BrfReport()
        r.namn = "Brf Exempelgården"
        r.years = [2025, 2024, 2023]
        let keys: [BrfKey] = [.avg, .skuld, .skuldbr, .spar, .ranta, .energi, .andel]
        for (k, row) in zip(keys, rows) {
            r.values[k.rawValue] = row.1.map { s -> Double? in
                let v = BrfReport.parse(s)
                return v == 0 ? nil : v
            }
            r.pages[k.rawValue] = 2
        }
        r.mark = .tomtratt
        r.quotes = [.init(topic: .mark, text: text[0], page: 2), .init(topic: .avgift, text: text[1], page: 2),
                    .init(topic: .stammar, text: text[2], page: 2), .init(topic: .underhall, text: text[3], page: 2)]
        r.kvm = 68
        r.man = 4300
        r.scanned = true
        return r
    }
}
#endif
