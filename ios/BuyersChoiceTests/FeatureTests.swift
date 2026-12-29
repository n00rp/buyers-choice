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
        XCTAssertEqual(m[1].body, "Park, 100 m bort. t Lämna dem i tid om du vill kunna överklaga planen senare.")
    }
}

final class PermitWatchTests: XCTestCase {
    private let home = WatchedAddress(key: "A 1", label: "A 1", e: 1000, n: 1000)
    private let today = Txt.ymd("20261229")!

    private func permit(_ dnr: String, application: Bool = false, m: Double, upp: String = "2026-12-28", svar: String? = nil) -> Permit {
        Permit(dnr: dnr, isApplication: application, atgard: "Bygglov för garage", fastighet: "Prov 1:1", adress: "Provgatan 2",
               e: 1000 + m, n: 1000, ungefar: false, beslut: application ? nil : "Bygglov, bifall", datum: nil, svar: svar, upp: upp, ner: nil)
    }

    func testHits() {
        let list = [permit("1", m: 100), permit("2", m: 400), permit("3", m: 50, upp: "2026-11-20"), permit("4", application: true, m: 200)]
        XCTAssertEqual(PermitWatch.hits(list, near: [home], seen: [], today: today).map(\.item.id), ["1", "4"])
        // En ansökan som användaren redan har fått veta om hindrar inte notisen om beslutet.
        XCTAssertEqual(PermitWatch.hits(list, near: [home], seen: ["1|ansokan", "4|ansokan"], today: today).map(\.item.id), ["1"])
    }

    func testMessages() {
        let two = [permit("1", m: 100), permit("4", application: true, m: 200, svar: "2027-01-15")]
        let m = PermitWatch.messages(PermitWatch.hits(two, near: [home], seen: [], today: today), today: today)
        XCTAssertEqual(m.map(\.title), ["Beviljat lov nära A 1", "Ny ansökan nära A 1"])
        XCTAssertEqual(m[0].body, "Bygglov för garage, Provgatan 2, 100 m bort. Den som berörs kan överklaga till och med 25 januari 2027.")
        XCTAssertEqual(m[1].body, "Bygglov för garage, Provgatan 2, 200 m bort. Berörda grannar kan lämna synpunkter till och med 15 januari 2027.")
        let many = PermitWatch.messages(PermitWatch.hits(two + [permit("5", m: 10)], near: [home], seen: [], today: today), today: today)
        XCTAssertEqual(many.map(\.title), ["3 bygglovsärenden nära A 1"])
    }

    func testAppeal() {
        let x = PermitItem(permit: permit("1", m: 1), m: 1, sameProperty: false)
        XCTAssertEqual(x.appealUntil(today: Txt.ymd("20270125")!), "25 januari 2027")
        XCTAssertNil(x.appealUntil(today: Txt.ymd("20270126")!))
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

final class MapTests: XCTestCase {
    private func marker(_ id: String, _ layer: MapLayer, _ e: Double, _ n: Double) -> MapMarker {
        MapMarker(id: id, layer: layer, title: id, sub: "", m: Int(hypot(e, n)), e: e, n: n)
    }

    func testClustersByDistance() {
        let m = [marker("a", .skola, 10, 0), marker("b", .butik, 40, 0), marker("c", .bygglov, 500, 0)]
        let c = MapCluster.build(m, radius: 100)
        XCTAssertEqual(c.map { $0.markers.count }, [2, 1])
        XCTAssertEqual(c[0].e, 25, accuracy: 0.001)
        XCTAssertEqual(c[0].group, .vardag)
        XCTAssertEqual(c[0].spread, 15, accuracy: 0.001)
        XCTAssertEqual(c[1].id, "c")
        XCTAssertEqual(MapCluster.build(m, radius: 5).count, 3)
        XCTAssertNil(MapCluster.build(m, radius: 1000)[0].group)
    }

    func testSelectedMarkerStandsAlone() {
        let m = [marker("a", .skola, 10, 0), marker("b", .skola, 12, 0), marker("c", .skola, 14, 0)]
        for id in ["a", "b", "c"] {
            let c = MapCluster.build(m, radius: 100, selected: id)
            XCTAssertEqual(c.count, 2)
            XCTAssertTrue(c.contains { $0.id == id })
        }
    }

    func testChoiceRemembersGroup() {
        var x = MapChoice()
        XCTAssertEqual(MapGroup.allCases.filter { x.isOn($0) }, [.bygge], "Bara en grupp från början")
        let all = MapLayer.allCases
        XCTAssertFalse(x.isOn(.risk))
        x.toggle(.risk, available: all)
        XCTAssertEqual(x.on.intersection(MapGroup.risk.layers), [.oversvamning, .skyfall])
        x.toggle(MapLayer.skyfall)
        x.toggle(.risk, available: all)
        XCTAssertFalse(x.isOn(.risk))
        x.toggle(.risk, available: all)
        XCTAssertEqual(x.on.intersection(MapGroup.risk.layers), [.oversvamning])
        // Finns inget av gruppens förval i kommunen slås det som finns på.
        var y = MapChoice(on: [])
        y.toggle(.risk, available: [.strandskydd])
        XCTAssertEqual(y.on, [.strandskydd])
    }

    func testEveryLayerHasOneGroup() {
        XCTAssertEqual(MapGroup.allCases.flatMap(\.layers).count, MapLayer.allCases.count)
        XCTAssertEqual(Set(MapGroup.allCases.flatMap(\.layers)), Set(MapLayer.allCases))
    }

    func testTile() throws {
        let json = #"""
        {"o":[1000,2000],"l":{"buller":[["55–60 dBA","","",[[2,[0,0,100,0,100,100,0,100],[40,40,60,40,60,60,40,60]],[2,[3000,0,3100,0,3100,100]]]]],
         "skyfall":[["","","",[[1,[0,-50,100,-50]]]]],
         "ebh":[["Kemtvätt","riskklass 2","",[[0,[10,20]]]],["Långt bort","","",[[0,[3000,3000]]]]],"okänt":[["x","","",[[0,[1,1]]]]]}}
        """#
        let t = try Parse.mapTile(Data(json.utf8), e: 1050, n: 2050)
        XCTAssertEqual(t.shapes.map(\.layer), [.buller, .ebh, .skyfall])
        let b = t.shapes[0]
        XCTAssertEqual(b.areas.count, 1)
        XCTAssertTrue(b.contains(e: 1010, n: 2010))
        XCTAssertFalse(b.contains(e: 1050, n: 2050), "Hålet räknas inte")
        XCTAssertFalse(b.contains(e: 1200, n: 2010))
        XCTAssertEqual(t.shapes[1].points, [[1010, 2020]])
        XCTAssertEqual(t.shapes[2].lines, [[1000, 1950, 1100, 1950]])
        XCTAssertEqual(MapTile.path(Kommun.all[0], e: 147119, n: 6396980), "karta/goteborg/58_2558.json")
    }

    func testAvailableLayers() throws {
        let info = try Parse.mapInfo(Data(#"{"lager":{"ebh":{"titel":"Förorenad mark","text":"T","kalla":"K"}},"kommuner":{"goteborg":["ebh","buller"],"partille":["ebh"]}}"#.utf8))
        XCTAssertEqual(info.layers["ebh"]?.title, "Förorenad mark")
        let g = MapLayer.available(Kommun.all[0], info: info), p = MapLayer.available(Kommun.all[1], info: info)
        XCTAssertTrue(g.contains(.buller) && g.contains(.parkering) && g.contains(.polis))
        XCTAssertFalse(g.contains(.strandskydd))
        XCTAssertTrue(p.contains(.ebh) && p.contains(.planarbete))
        XCTAssertFalse(p.contains(.parkering) || p.contains(.buller))
    }

    func testMiddleOfLine() {
        XCTAssertEqual(MapLayers.middle([[0, 0, 100, 50]])?.e, 50)
        XCTAssertEqual(MapLayers.middle([[0, 0, 10, 5, 100, 50]])?.e, 10)
        XCTAssertEqual(MapLayers.middle([[7, 8]])?.n, 8)
        XCTAssertNil(MapLayers.middle([]))
    }
}

final class ParkingTests: XCTestCase {
    private let json = #"""
    {"uppdaterad":"2026-12-28","kol":["typ","namn","platser","zon","kostnad","maxtid","villkor","stad","ovrigt","lage"],
     "regler":[["Tisdagar klockan 09.00 - 12.00 udda veckor.",[2,540,720,1,101,1231]],["Klockan 07.00 - 18.00.",null]],
     "z":[["Provgatan",0,[[1000,1100,1100,1100]]],["Bortgatan",0,[[9000,9000,9100,9000]]]],
     "p":[["avgift","Provgatan",10,"X4n","7 kr/tim","24 tim",null,0,null,[[1000,1050,1100,1050]]],
          ["boende","Sidogatan",4,"X4",null,null,null,1,null,[[1300,1000,1300,1100]]],
          ["tid","Torget",1,null,null,"30 min",null,null,null,[[1000,1200]]],
          ["bolag","P-huset",null,null,null,null,null,null,"Öppet dygnet runt.",[[1000,5000]]]]}
    """#
    private let address = Address(id: 0, label: "Provgatan 2", street: 0, kommun: 0, local: 0, nr: "2", e: 1000, n: 1000, plans: [])

    private func time(_ s: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Europe/Stockholm")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: s)!
    }

    func testNear() throws {
        let d = try Parse.parking(Data(json.utf8))
        let p = ParkingNear(address, data: d)
        XCTAssertEqual(p.zones.map(\.zone), ["X4n", "X4"])
        XCTAssertEqual(p.zones[0].m, 50)
        XCTAssertEqual(p.cleaning.map(\.street), ["Provgatan", "Sidogatan"])
        XCTAssertEqual(p.cleaning[0].m, 50)
        XCTAssertNil(p.cleaning[1].rule)
        XCTAssertEqual(p.spots.map(\.spot.name), ["Provgatan", "Torget"])
        XCTAssertEqual(p.spots[0].spot.priceText, "7 kr/tim")
        XCTAssertEqual(p.spots[1].spot.priceText, "Ingen avgift")
        XCTAssertEqual(p.spots[1].spot.details, "Högst 30 min. 1 plats.")
        XCTAssertTrue(d.has(street: "Provgatan", rule: d.cleaning[0].rule!))
        XCTAssertFalse(d.has(street: "Torget", rule: d.cleaning[0].rule!))
    }

    func testDistanceToLine() {
        XCTAssertEqual(ParkingData.distance([[0, 0, 100, 0]], e: 50, n: 30), 30, accuracy: 0.001)
        XCTAssertEqual(ParkingData.distance([[0, 0, 100, 0]], e: 130, n: 40), 50, accuracy: 0.001)
        XCTAssertEqual(ParkingData.distance([[0, 0]], e: 3, n: 4), 5, accuracy: 0.001)
    }

    func testOddWeeksOverNewYear() {
        // 2026 har 53 veckor, så vecka 53 och vecka 1 är båda udda.
        let r = CleaningRule(weekday: 2, start: 540, end: 720, weeks: 1, from: 101, to: 1231)
        let x = r.next(3, after: time("2026-12-28 20:00"))
        XCTAssertEqual(x.map(\.start), [time("2026-12-29 09:00"), time("2027-01-05 09:00"), time("2027-01-19 09:00")])
        XCTAssertEqual(r.text(x[0]), "tisdag 29 december kl. 09.00–12.00")
        XCTAssertEqual(r.next(1, after: time("2026-12-29 11:00"))[0].start, time("2026-12-29 09:00"))
        XCTAssertEqual(r.next(1, after: time("2026-12-29 12:00"))[0].start, time("2027-01-05 09:00"))
    }

    func testSeason() {
        let winter = CleaningRule(weekday: 1, start: 540, end: 720, weeks: 2, from: 1001, to: 430)
        XCTAssertEqual(winter.next(1, after: time("2026-12-28 20:00"))[0].start, time("2027-01-11 09:00"))
        XCTAssertEqual(winter.next(1, after: time("2027-05-01 08:00"))[0].start, time("2027-10-04 09:00"))
        let spring = CleaningRule(weekday: 2, start: 540, end: 720, weeks: 0, from: 315, to: 430)
        XCTAssertEqual(spring.next(1, after: time("2026-12-28 20:00"))[0].start, time("2027-03-16 09:00"))
    }

    func testParkedCar() {
        let day = CleaningRule(weekday: 3, start: 480, end: 600, weeks: 0, from: 101, to: 1231)
        let car = ParkedCar(street: "Provgatan", text: "Onsdagar", rule: day, since: time("2026-12-28 20:00"))
        let a = car.alerts(now: time("2026-12-28 20:00"))
        XCTAssertEqual(a.map(\.fire), [time("2026-12-29 18:00"), time("2026-12-30 07:00")])
        XCTAssertEqual(a[0].title, "Flytta bilen före kl. 08.00 i morgon")
        XCTAssertEqual(a[1].title, "Flytta bilen före kl. 08.00")
        XCTAssertEqual(a[1].body, "Städdag på Provgatan onsdag 30 december kl. 08.00–10.00. Skylten på gatan gäller.")
        // Parkerar man på kvällen före, efter kl. 18, återstår bara den sista.
        XCTAssertEqual(car.alerts(now: time("2026-12-29 19:00")).map(\.id), ["bil-sist"])
        XCTAssertTrue(car.alerts(now: time("2026-12-30 07:30")).isEmpty)
        // Städning på natten: sista notisen kommer kvällen före.
        let night = CleaningRule(weekday: 3, start: 120, end: 420, weeks: 0, from: 101, to: 1231)
        let b = ParkedCar(street: "Provgatan", text: "Onsdagar", rule: night, since: time("2026-12-28 20:00")).alerts(now: time("2026-12-28 20:00"))
        XCTAssertEqual(b.map(\.fire), [time("2026-12-29 18:00"), time("2026-12-29 21:00")])
        XCTAssertEqual(night.moveText(car.cleaning!), "onsdag 30 december kl. 02.00")
    }

    func testCarReplacesReminder() {
        let r = CleaningRule(weekday: 3, start: 480, end: 600, weeks: 0, from: 101, to: 1231)
        let list = [CleaningReminder(street: "Provgatan", text: "Onsdagar", rule: r, address: "")]
        let now = time("2026-12-28 20:00")
        let car = ParkedCar(street: "Provgatan", text: "Onsdagar", rule: r, since: now)
        XCTAssertEqual(CleaningWatch.plan(list, car: nil, now: now)[0].fire, time("2026-12-29 18:00"))
        XCTAssertEqual(CleaningWatch.plan(list, car: car, now: now)[0].fire, time("2027-01-05 18:00"))
        let other = ParkedCar(street: "Bortgatan", text: "Onsdagar", rule: r, since: now)
        XCTAssertEqual(CleaningWatch.plan(list, car: other, now: now)[0].fire, time("2026-12-29 18:00"))
    }

    func testStreets() throws {
        let d = try Parse.parking(Data(json.utf8))
        XCTAssertEqual(d.streets(matching: "prov").map(\.street), ["Provgatan"])
        XCTAssertEqual(d.streets(matching: "BORT").map(\.street), ["Bortgatan"])
        XCTAssertTrue(d.streets(matching: "p").isEmpty)
        XCTAssertEqual(d.streets(e: 1050, n: 1055, radius: 60).map(\.street), ["Provgatan"])
        XCTAssertEqual(d.streets(e: 1050, n: 1055, radius: 60)[0].m, 5)
    }

    func testRemindersTheDayBefore() {
        let r = CleaningRule(weekday: 3, start: 120, end: 420, weeks: 0, from: 101, to: 1231)
        let x = CleaningReminder(street: "Provgatan", text: "Onsdagar", rule: r, address: "Provgatan 2")
        // Kvällen före klockan 20 är det för sent för den första.
        XCTAssertEqual(x.planned(2, now: time("2026-12-29 20:00")).map(\.fire), [time("2027-01-05 18:00"), time("2027-01-12 18:00")])
        let p = x.planned(1, now: time("2026-12-28 20:00"))
        XCTAssertEqual(p[0].fire, time("2026-12-29 18:00"))
        XCTAssertEqual(p[0].title, "Städdag i morgon: Provgatan")
        XCTAssertEqual(p[0].body, "Parkering är förbjuden onsdag 30 december kl. 02.00–07.00. Skylten på gatan gäller.")
        XCTAssertEqual(CleaningWatch.plan([x, x], now: time("2026-12-28 20:00")).count, CleaningWatch.maxPending)
        // Över sommartiden 28 mars 2027 är klockslaget detsamma.
        XCTAssertEqual(x.planned(1, now: time("2027-03-29 08:00"))[0].fire, time("2027-03-30 18:00"))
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
