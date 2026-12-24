import Foundation

/// Ett ord på en sida med sin ruta. y räknas uppifrån och ned.
struct BrfWord: Equatable {
    var text: String
    var x: Double
    var y: Double
    var w: Double
    var h: Double
    var maxX: Double { x + w }
    var midY: Double { y + h / 2 }
}

struct BrfPage {
    let number: Int
    let words: [BrfWord]
    /// Sidans löpande text, för meningarna.
    let text: String
}

/// Hittar nyckeltalen i en årsredovisning. Får ord med lägen, antingen ur PDF:ens text eller ur
/// textigenkänning av en bild, och gissar aldrig: det som inte går att tolka säkert lämnas tomt.
enum BrfParser {
    struct Row {
        var midY: Double
        var h: Double
        var words: [BrfWord]
    }

    static func parse(_ pages: [BrfPage]) -> BrfReport {
        var r = BrfReport()
        r.scanned = true
        let tables = pages.map { ($0.number, table($0.words)) }
        // Flerårsöversikten är sidan med flest olika nyckeltal.
        let best = tables.max { a, b in a.1.found.count < b.1.found.count || (a.1.found.count == b.1.found.count && a.0 > b.0) }
        if let (page, t) = best, !t.found.isEmpty {
            let count = t.years?.count ?? t.found.values.map(\.values.count).max() ?? 0
            r.years = t.years.map { $0.map { Optional($0) } } ?? Array(repeating: nil, count: count)
            for (k, f) in t.found {
                r.values[k.rawValue] = (0..<count).map { f.values.indices.contains($0) ? f.values[$0] : nil }
                r.pages[k.rawValue] = page
            }
            // Nyckeltal som står på en annan sida tas bara med om raden säger "per kvm" och åren går att matcha.
            if let years = t.years {
                for (p, o) in tables where p != page {
                    guard let oy = o.years else { continue }
                    for (k, f) in o.found where f.strict && r.values[k.rawValue] == nil {
                        let v: [Double?] = years.map { y in oy.firstIndex(of: y).flatMap { f.values.indices.contains($0) ? f.values[$0] : nil } }
                        if v.contains(where: { $0 != nil }) { r.values[k.rawValue] = v; r.pages[k.rawValue] = p }
                    }
                }
            }
            // Senaste året först.
            if let a = r.years.first ?? nil, let b = r.years.last ?? nil, a < b {
                r.years.reverse()
                for k in r.values.keys { r.values[k]?.reverse() }
            }
            if r.years.count > 5 {
                r.years = Array(r.years.prefix(5))
                for k in r.values.keys { r.values[k] = r.values[k].map { Array($0.prefix(5)) } }
            }
        }
        r.namn = name(pages)
        r.quotes = quotes(pages)
        r.mark = mark(pages)
        return r
    }

    // MARK: Tabellen

    struct Found { var values: [Double?]; var strict: Bool }

    static func table(_ words: [BrfWord]) -> (years: [Int]?, found: [BrfKey: Found]) {
        let rs = rows(words)
        let split = rs.map(splitRow)
        let heads = rs.map(header)
        var head: [(year: Int, word: BrfWord)]?
        var found: [BrfKey: Found] = [:]
        for (i, r) in rs.enumerated() {
            if let h = heads[i] {
                // Åren överst i tabellen gäller. En ny tabell längre ned får inte byta år på det som redan är läst.
                if found.isEmpty { head = h } else if head.map({ $0.map(\.year) != h.map(\.year) }) ?? true { break }
                continue
            }
            let (label, nums) = split[i]
            guard !nums.isEmpty else { continue }
            // Långa radnamn bryts över två rader. Raden före eller efter hör till om den saknar siffror.
            func free(_ j: Int) -> Bool {
                rs.indices.contains(j) && split[j].numbers.isEmpty && heads[j] == nil && abs(rs[j].midY - r.midY) < 2.2 * r.h
            }
            var full = label
            if label.first?.isLowercase ?? true, free(i - 1) { full = split[i - 1].label + " " + full }
            if free(i + 1), split[i + 1].label.first?.isLowercase ?? false { full += " " + split[i + 1].label }
            guard full.count <= 90, let (key, strict) = classify(full) else { continue }
            // Första träffen gäller, men en rad som säger "per kvm" går före en som inte gör det.
            if let old = found[key], old.strict || !strict { continue }

            let groups = group(nums, h: r.h)
            var vals = groups.map { BrfReport.parse($0.text) }
            if let head, groups.count != head.count {
                if let v = regroup(nums.map(\.text), count: head.count, range: key.range) {
                    vals = v
                } else {
                    // Någon ruta är tom: para ihop talen med åren efter högerkanten.
                    var v = [Double?](repeating: nil, count: head.count)
                    for (g, x) in zip(groups, vals) {
                        let j = head.indices.min { abs(head[$0].word.maxX - g.maxX) < abs(head[$1].word.maxX - g.maxX) }!
                        v[j] = x
                    }
                    vals = v
                }
            }
            vals = vals.map { v in v.flatMap { key.range.contains($0) ? $0 : nil } }
            // Många skriver 0 för år där nyckeltalet inte räknades fram.
            if vals.contains(where: { $0 != nil && $0 != 0 }) { vals = vals.map { $0 == 0 ? nil : $0 } }
            if vals.contains(where: { $0 != nil }) { found[key] = Found(values: vals, strict: strict) }
        }
        // Utan en riktig flerårsöversikt räknas bara entydiga rader, annars kan resultaträkningens "Årsavgifter" komma med.
        if found.count < 3 { found = found.filter { $0.value.strict } }
        return (head?.map(\.year), found)
    }

    static func rows(_ words: [BrfWord]) -> [Row] {
        var out: [Row] = []
        for w in words.enumerated().sorted(by: { ($0.element.midY, $0.offset) < ($1.element.midY, $1.offset) }).map(\.element) {
            if let l = out.last, abs(w.midY - l.midY) < 0.45 * min(w.h, l.h) {
                let i = out.count - 1
                out[i].words.append(w)
                out[i].midY += (w.midY - out[i].midY) / Double(out[i].words.count)
            } else {
                out.append(Row(midY: w.midY, h: w.h, words: [w]))
            }
        }
        for i in out.indices {
            out[i].words = out[i].words.enumerated().sorted { ($0.element.x, $0.offset) < ($1.element.x, $1.offset) }.map(\.element)
        }
        return out
    }

    /// "2025", "2023/2024" (året det slutar) eller "2025-12-31".
    static func year(_ s: String) -> Int? {
        func m(_ p: String) -> Bool { s.range(of: "^(?:\(p))$", options: .regularExpression) != nil }
        if m(#"20\d\d"#) || m(#"20\d\d-\d\d-\d\d"#) { return Int(s.prefix(4)) }
        if m(#"20\d\d/(20)?\d\d"#) || m(#"20\d\d-20\d\d"#) { return Int(s.suffix(2)).map { 2000 + $0 } }
        return nil
    }

    /// En rad med minst två år i följd är tabellens rubrik.
    static func header(_ r: Row) -> [(year: Int, word: BrfWord)]? {
        let ys = r.words.compactMap { w in year(w.text).map { (year: $0, word: w) } }
        guard ys.count > 1 else { return nil }
        var best: [(year: Int, word: BrfWord)] = []
        for i in ys.indices {
            for step in [1, -1] {
                var run = [ys[i]]
                for y in ys[(i + 1)...] { if y.year == run[run.count - 1].year + step { run.append(y) } else { break } }
                if run.count > best.count { best = run }
            }
        }
        return best.count > 1 ? best : nil
    }

    private static func matches(_ s: String, _ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
    private static func isNumber(_ s: String) -> Bool { matches(s, #"^[−–-]?\d[\d.,]*%?$"#) }
    private static func isDash(_ s: String) -> Bool { matches(s, "^[−–-]$") }
    private static func isUnit(_ s: String) -> Bool { matches(s.lowercased(), #"^(t?kr|%|kr/(kvm|m²|m2))$"#) }

    /// Radens namn, och siffrorna som står till höger om det.
    static func splitRow(_ r: Row) -> (label: String, numbers: [BrfWord]) {
        var i = r.words.count
        while i > 0, isNumber(r.words[i - 1].text) || isUnit(r.words[i - 1].text) || isDash(r.words[i - 1].text) { i -= 1 }
        // Enheten direkt efter namnet hör till namnet: "Sparande, kr/kvm".
        while i < r.words.count, isUnit(r.words[i].text) { i += 1 }
        return (r.words[..<i].map(\.text).joined(separator: " "), r.words[i...].filter { !isUnit($0.text) })
    }

    /// Vilket nyckeltal raden gäller. `strict` är sant när namnet är entydigt även utanför flerårsöversikten.
    static func classify(_ label: String) -> (BrfKey, Bool)? {
        let f = Txt.fold(label.lowercased().replacingOccurrences(of: "m²", with: "kvm").replacingOccurrences(of: "m2", with: "kvm")
            .replacingOccurrences(of: "kvadratmeter", with: "kvm"))
        let kvm = f.contains("kvm")
        if f.contains("rantekanslighet") { return (.ranta, true) }
        if f.contains("energikostnad") { return (.energi, kvm) }
        if f.contains("sparande") { return (.spar, kvm) }
        if f.contains("arsavgift"), f.contains("andel") || f.contains("intakter") { return (.andel, true) }
        if f.contains("skuldsattning") || (kvm && matches(f, #"belaning|\b(lan|skuld)\b"#)) { return (f.contains("bostadsratt") ? .skuldbr : .skuld, kvm) }
        if f.contains("arsavgift") { return (.avg, kvm) }
        return nil
    }

    private static let canGrow = #"^[−–-]?[1-9]\d{0,2}( \d{3})?$"#

    /// Slår ihop "3" och "566" till "3 566" när mellanrummet är ett blanksteg och inte en ny kolumn.
    static func group(_ words: [BrfWord], h: Double) -> [(text: String, maxX: Double)] {
        var out: [(text: String, maxX: Double)] = []
        for w in words {
            if let p = out.last, w.x - p.maxX < 0.55 * h, isDash(p.text) || (matches(p.text, #"\d,$"#) && matches(w.text, #"^\d{1,2}%?$"#)) || (matches(w.text, #"^\d{3}%?$"#) && matches(p.text, canGrow)) {
                out[out.count - 1] = (p.text + (isDash(p.text) || p.text.hasSuffix(",") ? "" : " ") + w.text, w.maxX)
            } else {
                out.append((w.text, w.maxX))
            }
        }
        return out
    }

    /// Delar siffrorna i exakt `count` tal när mellanrummen inte räcker, till exempel i en bild.
    /// Väljer den uppdelning där åren ligger närmast varandra.
    static func regroup(_ t: [String], count: Int, range: ClosedRange<Double>) -> [Double]? {
        guard t.count >= count, t.count <= 20 else { return nil }
        var best: (Double, [Double])?
        func rec(_ i: Int, _ cur: [String]) {
            if cur.count > count || cur.count + t.count - i < count { return }
            if i == t.count {
                let v = cur.compactMap { BrfReport.parse($0) }
                guard v.count == count, v.allSatisfy({ range.contains($0) }) else { return }
                let a = v.map { abs($0) }.filter { $0 > 0 }
                let spread = (a.max() ?? 1) / (a.min() ?? 1)
                if best == nil || spread < best!.0 { best = (spread, v) }
                return
            }
            if let l = cur.last, matches(t[i], #"^\d{3}%?$"#), matches(l, canGrow) { rec(i + 1, Array(cur.dropLast()) + [l + " " + t[i]]) }
            rec(i + 1, cur + [t[i]])
        }
        rec(0, [])
        return best?.1
    }

    // MARK: Texten

    /// Meningar ur sidans text. Radbrytningar mitt i en mening slås ihop, rubriker och listor delas.
    static func sentences(_ text: String) -> [String] {
        var parts: [String] = []
        var cur = ""
        func flush() { let s = Txt.clean(cur); if !s.isEmpty { parts.append(s) }; cur = "" }
        for raw in text.components(separatedBy: .newlines) {
            let line = Txt.clean(raw)
            guard let f = line.first else { flush(); continue }
            let newStart = f.isUppercase || !(f.isLetter || f.isNumber)
            if !cur.isEmpty, newStart, cur.count < 60 || cur.hasSuffix(".") || cur == cur.uppercased() { flush() }
            cur += (cur.isEmpty ? "" : " ") + line
        }
        flush()
        return parts.flatMap { p in
            p.replacingOccurrences(of: #"([.!?])\s+(?=[A-ZÅÄÖ])"#, with: "$1\n", options: .regularExpression).components(separatedBy: "\n")
        }
    }

    static func quotes(_ pages: [BrfPage]) -> [BrfReport.Quote] {
        let rules: [(BrfReport.Quote.Topic, String)] = [
            (.mark, #"tomträtt|äganderätt|friköpt|äger marken|marken ägs"#),
            (.avgift, #"^(?=.*avgift)(?=.*(höj|sänk|förändr|oförändr|ändra))(?=.*(20\d\d|\d\s*%))(?!.*tomträtt)"#),
            (.stammar, #"stambyt|stamrenover|relin|avloppsstam|stammar"#),
            (.lan, #"^(?=.*\blån)(?=.*(villkorsänd|läggas om|omförhandl|omsätt|amorter))(?=.*\d)"#),
            (.underhall, #"underhållsplan"#),
        ]
        var out: [BrfReport.Quote] = []
        var per: [BrfReport.Quote.Topic: Int] = [:]
        for p in pages {
            for s in sentences(p.text) where (20...320).contains(s.count) {
                let l = s.lowercased()
                for (topic, rx) in rules where per[topic, default: 0] < (topic == .underhall ? 1 : 3) && matches(l, rx) {
                    if out.contains(where: { $0.text == s }) { continue }
                    out.append(.init(topic: topic, text: s, page: p.number))
                    per[topic, default: 0] += 1
                }
            }
        }
        let order = BrfReport.Quote.Topic.allCases
        return order.flatMap { t in out.filter { $0.topic == t } }
    }

    /// Bara tydliga formuleringar räknas. Säger rapporten både och lämnas uppgiften tom.
    static func mark(_ pages: [BrfPage]) -> BrfReport.Mark? {
        let f = pages.map { Txt.fold($0.text) }.joined(separator: " ")
        let tomt = matches(f, "(upplats|upplaten|upplatna|innehas|innehar|disponeras) (marken |fastigheten )?med tomtratt|tomtratt ja")
        let ager = matches(f, "(upplaten|innehas|innehar) (marken |fastigheten )?med aganderatt|marken ags av foreningen|foreningen ager marken|marken ar frikopt|byggnaderna och marken|tomtratt nej")
        return tomt == ager ? nil : tomt ? .tomtratt : .ager
    }

    static func name(_ pages: [BrfPage]) -> String {
        for p in pages.prefix(5) {
            for raw in p.text.components(separatedBy: .newlines) {
                let line = Txt.clean(raw)
                guard line.count < 160, let r = line.range(of: #"((HSB|Riksbyggen)(s)?\s+)?(Brf|BRF|Bostadsrättsförening(en)?)\s+[A-ZÅÄÖ0-9][^,.:;(]{1,60}"#, options: .regularExpression) else { continue }
                var s = String(line[r])
                if let cut = s.range(of: #"\s+(med säte|org|Org|\d{6}|får|avger|har|Årsredovisning|är|i)\b.*$"#, options: .regularExpression) { s.removeSubrange(cut) }
                return Txt.clean(s)
            }
        }
        return ""
    }
}
