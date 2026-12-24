import XCTest
@testable import BuyersChoice

/// Alla siffror här är påhittade.
final class BrfTests: XCTestCase {
    /// Bygger ord med lägen ur rader. Siffrorna högerställs i sina kolumner.
    private func words(_ lines: [(String, [String])], xs: [Double]) -> [BrfWord] {
        var out: [BrfWord] = []
        for (i, line) in lines.enumerated() {
            let y = 100 + Double(i) * 14
            var x = 40.0
            for t in line.0.split(separator: " ") {
                out.append(BrfWord(text: String(t), x: x, y: y, w: Double(t.count) * 5, h: 10))
                x += Double(t.count) * 5 + 2.5
            }
            for (v, cx) in zip(line.1, xs) {
                var e = cx
                for t in v.split(separator: " ").reversed() {
                    let w = Double(t.count) * 5
                    out.append(BrfWord(text: String(t), x: e - w, y: y, w: w, h: 10))
                    e -= w + 2.5
                }
            }
        }
        return out
    }

    private func parse(_ lines: [(String, [String])], xs: [Double] = [330, 380, 430, 480], text: String = "") -> BrfReport {
        BrfParser.parse([BrfPage(number: 5, words: words(lines, xs: xs), text: text)])
    }

    private let table: [(String, [String])] = [
        ("Nyckeltal", ["2025", "2024", "2023", "2022"]),
        ("Årsavgift per kvm upplåten med", []),
        ("bostadsrätt, kr", ["761", "746", "704", "690"]),
        ("Skuldsättning per kvm, kr", ["14 567", "14 820", "15 010", "-"]),
        ("Skuldsättning/kvm bostadsrätt, kr", ["16 100", "16 380", "16 600", "16 900"]),
        ("Sparande per kvm, kr", ["-12", "154", "198", "201"]),
        ("Räntekänslighet (%)", ["21,2", "21,9", "23,6", "24,5"]),
        ("Energikostnad per kvm, kr", ["210", "198", "187", "0"]),
        ("Årsavgifternas andel av totala", ["88,1", "89", "90", "91"]),
        ("rörelseintäkter (%)", []),
    ]

    func testTable() {
        let r = parse(table)
        XCTAssertEqual(r.years, [2025, 2024, 2023, 2022])
        XCTAssertEqual(r[.avg], [761, 746, 704, 690])
        XCTAssertEqual(r[.skuld], [14567, 14820, 15010, nil])
        XCTAssertEqual(r[.skuldbr], [16100, 16380, 16600, 16900])
        XCTAssertEqual(r[.spar], [-12, 154, 198, 201])
        XCTAssertEqual(r[.ranta], [21.2, 21.9, 23.6, 24.5])
        XCTAssertEqual(r[.energi], [210, 198, 187, nil], "Noll betyder att uppgiften saknas")
        XCTAssertEqual(r[.andel], [88.1, 89, 90, 91])
        XCTAssertEqual(r.pages["avg"], 5)
        XCTAssertEqual(r.foundKeys.count, 7)
    }

    /// Textigenkänningen ger ibland en ruta för hela raden. Då får siffrorna delas efter antalet år.
    func testNoWordBoxes() {
        let w = BrfParser.rows(words(table, xs: [330, 380, 430, 480])).flatMap { r in
            r.words.enumerated().map { BrfWord(text: $1.text, x: 40 + Double($0) * 1e-6, y: r.midY - 5, w: 400, h: 10) }
        }
        let r = BrfParser.parse([BrfPage(number: 1, words: w, text: "")])
        XCTAssertEqual(r[.skuldbr], [16100, 16380, 16600, 16900])
        XCTAssertEqual(r[.avg], [761, 746, 704, 690])
    }

    /// Äldst till vänster och brutna räkenskapsår vänds så att det senaste står först.
    func testOldestFirst() {
        let r = parse([
            ("Flerårsöversikt", ["2022/2023", "2023/2024", "2024/2025"]),
            ("Årsavgift per kvm", ["600", "650", "700"]),
            ("Skuldsättning per kvm", ["5 000", "4 900", "4 800"]),
        ], xs: [330, 400, 470])
        XCTAssertEqual(r.years, [2025, 2024, 2023])
        XCTAssertEqual(r[.avg], [700, 650, 600])
        XCTAssertEqual(r[.skuld], [4800, 4900, 5000])
    }

    /// En tom ruta får inte flytta siffrorna till fel år.
    func testEmptyCell() {
        var l = words([("Nyckeltal", ["2025", "2024", "2023"]), ("Sparande per kvm", [])], xs: [330, 400, 470])
        l.append(BrfWord(text: "150", x: 385, y: 114, w: 15, h: 10))
        l.append(BrfWord(text: "160", x: 455, y: 114, w: 15, h: 10))
        XCTAssertEqual(BrfParser.parse([BrfPage(number: 1, words: l, text: "")])[.spar], [nil, 150, 160])
    }

    /// Textigenkänningen kan sätta ett mellanrum efter decimalkommat.
    func testSplitDecimal() {
        XCTAssertEqual(BrfParser.group([BrfWord(text: "7,", x: 0, y: 0, w: 8, h: 10), BrfWord(text: "7", x: 10, y: 0, w: 5, h: 10)], h: 10).map(\.text), ["7,7"])
    }

    /// "Årsavgifter" i resultaträkningen är inte avgiften per kvm.
    func testIncomeStatementIsIgnored() {
        XCTAssertTrue(parse([("Not 2", ["2025", "2024"]), ("Årsavgifter", ["1 115", "1 020"])], xs: [330, 400]).isEmpty)
    }

    func testFacts() {
        let text = """
        Brf Exempelgården
        Marken innehas med tomträtt.
        Årsavgifterna höjdes med 6 % den 1 januari
        2025. Föreningen har en underhållsplan som sträcker sig till 2055.

        Styrelsen planerar stambyte i huset under 2031.
        """
        let r = parse(table, text: text)
        XCTAssertEqual(r.namn, "Brf Exempelgården")
        XCTAssertEqual(r.mark, .tomtratt)
        XCTAssertEqual(r.quotes.map(\.topic), [.mark, .avgift, .stammar, .underhall])
        XCTAssertEqual(r.quotes[1].text, "Årsavgifterna höjdes med 6 % den 1 januari 2025.")
        XCTAssertEqual(r.quotes[1].page, 5)
        let owns = BrfPage(number: 1, words: [], text: "Fastigheten innehas med äganderätt.")
        XCTAssertEqual(BrfParser.mark([owns]), .ager)
        XCTAssertNil(BrfParser.mark([owns, BrfPage(number: 2, words: [], text: "Marken innehas med tomträtt.")]))
    }

    func testNumbers() {
        XCTAssertEqual(BrfReport.parse("3 566"), 3566)
        XCTAssertEqual(BrfReport.parse("3\u{a0}566"), 3566)
        XCTAssertEqual(BrfReport.parse("3.566"), 3566)
        XCTAssertEqual(BrfReport.parse("5,85 %"), 5.85)
        XCTAssertEqual(BrfReport.parse("−12"), -12)
        XCTAssertNil(BrfReport.parse("-"))
        XCTAssertNil(BrfReport.parse("12a"))
        XCTAssertEqual(BrfReport.number(5.85), "5,85")
        XCTAssertEqual(BrfReport.number(7.7), "7,7")
        XCTAssertEqual(BrfReport.number(-12), "−12")
        XCTAssertEqual(BrfReport.parse(BrfReport.number(14567)), 14567)
    }

    func testCalculations() {
        let c = Dictionary(uniqueKeysWithValues: BrfExample.report.calculations.map { ($0.id, BrfReport.parse($0.value.filter { $0.isNumber })) })
        XCTAssertEqual(c["lan"], 476_000)   // 68 × 7 000
        XCTAssertEqual(c["kvm"], 759)       // 4 300 × 12 / 68
        XCTAssertEqual(c["ranta1"], 331)    // 4 300 × 7,7 %
        XCTAssertEqual(c["ranta2"], 662)
    }

    func testQuestions() {
        XCTAssertEqual(Question.brfQuestions(nil).map(\.id), ["brf-reno", "brf-avgift", "brf-mark"])
        let q = Question.brfQuestions(BrfExample.report)
        XCTAssertEqual(q.map(\.id), ["brf-reno", "brf-avgift", "brf-lan", "brf-spar", "brf-mark"])
        XCTAssertTrue(q[4].text.contains("tomträttsavgälden"))
    }

    func testCodable() throws {
        let r = BrfExample.report
        XCTAssertEqual(try JSONDecoder().decode(BrfReport.self, from: JSONEncoder().encode(r)), r)
    }

    private func check(_ r: BrfReport, page: Int, file: StaticString = #filePath, line: UInt = #line) {
        let e = BrfExample.report
        XCTAssertEqual(r.years, e.years, file: file, line: line)
        for k in BrfKey.allCases {
            XCTAssertEqual(r[k], e[k], k.rawValue, file: file, line: line)
            XCTAssertEqual(r.pages[k.rawValue], page, k.rawValue, file: file, line: line)
        }
        XCTAssertEqual(r.mark, .tomtratt, file: file, line: line)
    }

    /// Hela vägen genom PDFKit med en riktig PDF.
    func testReadPDF() async throws {
        let r = try await BrfReader.read(.pdf(BrfExample.pdf)) { _, _ in }
        check(r, page: 2)
        XCTAssertEqual(r.namn, "Brf Exempelgården")
    }

    /// Hela vägen genom textigenkänningen med en bild.
    func testReadImage() async throws {
        let r = try await BrfReader.read(.images([BrfExample.image])) { _, _ in }
        // Vad textigenkänningen läste, så att ett fel går att förstå ur byggloggen.
        let cg = try XCTUnwrap(UIImage(data: BrfExample.image)?.cgImage)
        for row in BrfParser.rows(try BrfReader.recognize(cg)) { print("OCR:", row.words.map(\.text).joined(separator: " | ")) }
        check(r, page: 1)
    }

    func testUnreadableFile() async {
        do {
            _ = try await BrfReader.read(.pdf(Data("inte en pdf".utf8))) { _, _ in }
            XCTFail("Skulle ha gett fel")
        } catch { XCTAssertEqual(error as? BrfReadError, .unreadable) }
    }
}
