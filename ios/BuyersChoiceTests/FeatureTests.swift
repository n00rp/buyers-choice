import XCTest
import CoreLocation
@testable import BuyersChoice

final class HousingCostTests: XCTestCase {
    func testApartment() throws {
        let c = HousingCost(pris: 3_500_000, insats: 700_000, ranta: 3, drift: 600, man: 4300)
        let r = try XCTUnwrap(c.result(villa: false))
        XCTAssertEqual(r.loan, 2_800_000)
        XCTAssertEqual(r.ltv, 0.8, accuracy: 1e-9)
        // Ränta 7 000, avdrag 2 100, amortering 2 % 4 666,67, avgift 4 300, drift 600.
        XCTAssertEqual(r.total, 14466.67, accuracy: 0.01)
        XCTAssertTrue(r.once.isEmpty)
        // En procentenhet mer: ränta 9 333,33 och avdrag 2 800 med 21 % över gränsen, och avgiften stiger 10 %.
        let up = try XCTUnwrap(c.result(villa: false, extra: 1, sensitivity: 10))
        XCTAssertEqual(up.rows.first { $0.id == "avgift" }?.value ?? 0, 4730, accuracy: 0.01)
        XCTAssertEqual(up.rows.first { $0.id == "avdrag" }?.value ?? 0, -(30_000 + 12_000 * 0.21) / 12, accuracy: 0.01)
    }

    func testDeductionPerPerson() {
        XCTAssertEqual(HousingCost.deduction(interest: 150_000, people: 1), 40_500, accuracy: 0.01)
        XCTAssertEqual(HousingCost.deduction(interest: 150_000, people: 2), 45_000, accuracy: 0.01)
    }

    func testAmortization() {
        XCTAssertEqual(HousingCost.amortization(ltv: 0.5), 0)
        XCTAssertEqual(HousingCost.amortization(ltv: 0.7), 0.01)
        XCTAssertEqual(HousingCost.amortization(ltv: 0.71), 0.02)
    }

    func testHouse() throws {
        var c = HousingCost(pris: 4_000_500, insats: 2_000_500, ranta: 3, taxering: 2_400_000, pantbrev: 1_500_000)
        let r = try XCTUnwrap(c.result(villa: true))
        XCTAssertEqual(r.rows.first { $0.id == "avgift" }?.value ?? 0, 10_824 / 12, accuracy: 0.01)
        XCTAssertEqual(r.once.map(\.value), [60_825, 10_375])
        c.nybyggd = true
        XCTAssertEqual(c.result(villa: true)?.rows.first { $0.id == "avgift" }?.value, 0)
        XCTAssertNil(HousingCost(pris: 1).result(villa: true))
    }
}

final class SunTests: XCTestCase {
    private func utc(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    // Facit från PyEphem för 57,70 N 11,97 Ö, utan ljusbrytning.
    func testPosition() {
        for (t, az, alt) in [("2027-06-21T06:00:00Z", 86.349, 25.738), ("2027-06-21T16:00:00Z", 267.809, 29.444),
                             ("2027-12-21T11:00:00Z", 177.672, 8.835), ("2027-03-20T09:00:00Z", 140.515, 25.806)] {
            let p = Sun.position(utc(t), lat: 57.7, lon: 11.97)
            XCTAssertEqual(p.azimuth, az, accuracy: 0.05, t)
            XCTAssertEqual(p.altitude, alt, accuracy: 0.05, t)
        }
    }

    // Facit från PyEphem med solens mitt 0,833 grader under horisonten (ljusbrytning och solens radie).
    func testRiseAndSet() throws {
        let june = try XCTUnwrap(Sun.day(utc("2027-06-21T10:00:00Z"), lat: 57.7, lon: 11.97))
        XCTAssertEqual(june.from.timeIntervalSince(utc("2027-06-21T02:11:08Z")), 0, accuracy: 90)
        XCTAssertEqual(june.to.timeIntervalSince(utc("2027-06-21T20:16:38Z")), 0, accuracy: 90)
        let dec = try XCTUnwrap(Sun.day(utc("2027-12-21T10:00:00Z"), lat: 57.7, lon: 11.97))
        XCTAssertEqual(Sun.time(dec.to), "15.26")
    }

    func testFacade() {
        let day = utc("2027-06-21T10:00:00Z")
        let west = Sun.facade(day, facing: 270, lat: 57.7, lon: 11.97)
        XCTAssertEqual(west.count, 1)
        XCTAssertEqual(west[0].from.timeIntervalSince(utc("2027-06-21T11:14:00Z")), 0, accuracy: 120)
        // Mot norr når solen både morgon och kväll på sommaren, och inte alls på vintern.
        XCTAssertEqual(Sun.facade(day, facing: 0, lat: 57.7, lon: 11.97).count, 2)
        XCTAssertTrue(Sun.facade(utc("2027-12-21T10:00:00Z"), facing: 0, lat: 57.7, lon: 11.97).isEmpty)
        XCTAssertEqual(Facing.nearest(350), .n)
        XCTAssertEqual(Facing.nearest(230), .sv)
    }
}

final class TravelTests: XCTestCase {
    func testDeparture() {
        let f = ISO8601DateFormatter()
        // Julafton 2026 är en torsdag. Nästa vanliga vardag är tisdag 29 december.
        XCTAssertEqual(Travel.departure(after: f.date(from: "2026-12-24T14:00:00Z")!), f.date(from: "2026-12-29T07:00:00Z"))
        // Tisdag morgon före åtta gäller samma dag, och sommartid räknas med.
        XCTAssertEqual(Travel.departure(after: f.date(from: "2027-06-15T04:00:00Z")!), f.date(from: "2027-06-15T06:00:00Z"))
        // 6 januari 2027 är en onsdag och helgdag.
        XCTAssertEqual(Travel.departure(after: f.date(from: "2027-01-05T10:00:00Z")!), f.date(from: "2027-01-12T07:00:00Z"))
    }

    func testText() {
        XCTAssertEqual(Travel.text(45), "45 min")
        XCTAssertEqual(Travel.text(60), "1 h")
        XCTAssertEqual(Travel.text(75), "1 h 15 min")
    }
}

final class PlanWatchTests: XCTestCase {
    private let a = WatchedAddress(key: "A 1", label: "A 1", e: 1000, n: 1000)
    private let b = WatchedAddress(key: "B 2", label: "B 2", e: 5000, n: 1000)

    private func events() throws -> [WatchEvent] {
        let json = #"""
        {"uppdaterad":"2026-12-24","h":[
         {"id":"1","typ":"nytt_planarbete","rubrik":"Bostäder","text":"t","datum":"2026-12-24","x":1300,"y":1400,"lank":"https://x","fas":"tidigt"},
         {"id":"2","typ":"nytt_skede","rubrik":"Skola","text":"t","datum":"2026-12-24","x":1000,"y":1900},
         {"id":"3","typ":"notis","rubrik":"Långt bort","text":"t","datum":"2026-12-24","x":3000,"y":1000},
         {"id":"4","typ":"notis","rubrik":"Utan läge","text":"t","datum":"2026-12-24","x":null,"y":null},
         {"id":"5","typ":"synpunkter","rubrik":"Park","text":"t","datum":"2026-12-24","x":5100,"y":1000}]}
        """#
        return try JSONDecoder().decode(WatchEvent.File.self, from: Data(json.utf8)).h
    }

    func testHits() throws {
        let h = PlanWatch.hits(try events(), near: [a, b], seen: ["2"])
        XCTAssertEqual(h.map(\.event.id), ["1", "5"])
        XCTAssertEqual(h[0].m, 500)
        XCTAssertEqual(h[1].address, b)
        XCTAssertTrue(PlanWatch.hits(try events(), near: [], seen: []).isEmpty)
    }

    func testMessages() throws {
        let m = PlanWatch.messages(PlanWatch.hits(try events(), near: [a, b], seen: []))
        XCTAssertEqual(m.map(\.key), ["A 1", "B 2"])
        XCTAssertEqual(m[0].title, "2 nyheter nära A 1")
        XCTAssertEqual(m[0].body, "Bostäder. Skola.")
        XCTAssertEqual(m[1].title, "Öppet för synpunkter nära B 2")
        XCTAssertEqual(m[1].body, "Park, 100 m bort.")
    }
}

final class PoliceTests: XCTestCase {
    private let json = #"""
    {"uppdaterad":"2026-12-28","kol":["id","typ","tid","plats","x","y","r","lank"],"h":[
     [5,"Brand","2026-12-28T11:11","Provgatan",1300,1400,50,"https://polisen.se/5"],
     [4,"Rån, försök","2026-12-27T06:58","Testby",1000,2400,1500,"https://polisen.se/4"],
     [3,"Trafikolycka","2026-12-26T10:00","Provgatan",1300,1400,50,"https://polisen.se/3"],
     [2,"Stöld","2026-12-01T10:00","Provgatan",1300,1400,50,"http://polisen.se/2"],
     [1,"Stöld","2026-12-27T10:00","Bortom",9000,9000,50,"https://polisen.se/1"],
     [0,"Brand","2026-12-27T10:00",null,null,null,null,"https://polisen.se/0"]]}
    """#
    private let a = WatchedAddress(key: "A 1", label: "A 1", e: 1000, n: 1000)
    private let today = Txt.ymd("20261228")!

    func testNear() throws {
        let d = try Parse.police(Data(json.utf8))
        XCTAssertEqual(d.items.count, 5)
        XCTAssertEqual(d.unplaced, 1)
        XCTAssertEqual(d.since, "2026-12-01")
        XCTAssertNil(d.items[3].url)
        let address = Address(id: 0, label: "A 1", street: 0, kommun: 0, local: 0, nr: "1", e: 1000, n: 1000, plans: [])
        let x = PoliceItem.near(address, data: d)
        XCTAssertEqual(x.map(\.id), [5, 4, 3, 2])
        XCTAssertEqual(x[0].distanceText, "ca 500 m")
        XCTAssertEqual(x[1].distanceText, "I området")
        XCTAssertEqual(x[0].event.timeText, "28 december 2026 kl. 11.11")
        XCTAssertTrue(PoliceItem.near(address, data: nil).isEmpty)
    }

    func testHitsSkipTrafficOldAndSeen() throws {
        let ev = try Parse.police(Data(json.utf8)).items
        XCTAssertEqual(PoliceWatch.hits(ev, near: [a], seen: [], today: today).map(\.event.id), [5, 4])
        XCTAssertEqual(PoliceWatch.hits(ev, near: [a], seen: [5], today: today).map(\.event.id), [4])
        XCTAssertTrue(PoliceWatch.hits(ev, near: [], seen: [], today: today).isEmpty)
    }

    func testMessages() throws {
        let ev = try Parse.police(Data(json.utf8)).items
        let one = PoliceWatch.messages(PoliceWatch.hits(ev, near: [a], seen: [4], today: today))
        XCTAssertEqual(one[0].title, "Polisen: Brand, Provgatan")
        XCTAssertEqual(one[0].body, "Nära A 1, 28 december 2026 kl. 11.11.")
        let two = PoliceWatch.messages(PoliceWatch.hits(ev, near: [a], seen: [], today: today))
        XCTAssertEqual(two[0].title, "2 polishändelser nära A 1")
        XCTAssertEqual(two[0].body, "Brand, Provgatan. Rån, försök, Testby.")
    }
}

final class ViewingTests: XCTestCase {
    func testSummary() {
        let q = [Question(id: "a", text: "Fråga ett?", detail: ""), Question(id: "b", text: "Fråga två?", detail: "")]
        let v = Viewing(answers: ["a": "Ja"], notes: [.init(text: "Ljust kök"), .init(photo: "x.jpg")])
        XCTAssertEqual(v.summary(label: "A 1", questions: q), "Visning: A 1\n\nFråga ett?\nJa\n\nAnteckningar\n– Ljust kök")
        XCTAssertTrue(Viewing().isEmpty)
    }

    func testPhoto() throws {
        let img = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 1500)).image { c in c.fill(CGRect(x: 0, y: 0, width: 10, height: 10)) }
        let name = try XCTUnwrap(PhotoStore.save(img))
        XCTAssertEqual(PhotoStore.load(name)?.size, CGSize(width: 2000, height: 1000))
        PhotoStore.delete(name)
        XCTAssertNil(PhotoStore.load(name))
    }
}

final class CompareTests: XCTestCase {
    func testSame() {
        let v = CompareValue(main: "120 m", sub: "Hållplats")
        XCTAssertTrue(CompareRow(id: "a", title: "A", values: [v, v]).same)
        XCTAssertFalse(CompareRow(id: "a", title: "A", values: [v, CompareValue(main: "130 m")]).same)
        XCTAssertFalse(CompareRow(id: "a", title: "A", values: [v]).same)
    }
}
