import XCTest
import CoreLocation
@testable import BuyersChoice

final class SwerefTests: XCTestCase {
    // Facit från pyproj (EPSG:3007 till EPSG:4326).
    func testToWGS84() {
        let c = Sweref.toWGS84(e: 144338, n: 6398567)
        XCTAssertEqual(c.latitude, 57.706221122, accuracy: 1e-7)
        XCTAssertEqual(c.longitude, 11.905026075, accuracy: 1e-7)
        let p = Sweref.toWGS84(e: 153287, n: 6395901)
        XCTAssertEqual(p.latitude, 57.682307005, accuracy: 1e-7)
        XCTAssertEqual(p.longitude, 12.055099549, accuracy: 1e-7)
    }

    func testRoundTrip() {
        let c = CLLocationCoordinate2D(latitude: 57.709513620, longitude: 11.780057011)
        let p = Sweref.fromWGS84(c)
        XCTAssertEqual(p.e, 136889, accuracy: 0.01)
        XCTAssertEqual(p.n, 6398951, accuracy: 0.01)
    }

    // Facit från pyproj (EPSG:4326 till EPSG:3006), en punkt i Gävle.
    func testSweref99TM() {
        let c = CLLocationCoordinate2D(latitude: 60.6749, longitude: 17.1413)
        let p = Sweref.fromWGS84(c, crs: 3006)
        XCTAssertEqual(p.e, 616981.569, accuracy: 0.01)
        XCTAssertEqual(p.n, 6728483.287, accuracy: 0.01)
        let back = Sweref.toWGS84(e: p.e, n: p.n, crs: 3006)
        XCTAssertEqual(back.latitude, 60.6749, accuracy: 1e-7)
        XCTAssertEqual(back.longitude, 17.1413, accuracy: 1e-7)
    }
}

final class TextTests: XCTestCase {
    func testFold() {
        XCTAssertEqual(Txt.fold("Linnégatan 20"), "linnegatan 20")
        XCTAssertEqual(Txt.fold("  Fröjas  backe, 10 "), "frojas backe 10")
        XCTAssertEqual(Txt.fold("Åkerö-vägen"), "akero vagen")
    }

    func testDistance() {
        XCTAssertEqual(Txt.dist(350), "350 m")
        XCTAssertEqual(Txt.dist(1260), "1,3 km")
        XCTAssertEqual(Txt.num(101868), "101 868")
    }

    func testPrettyName() {
        XCTAssertEqual(Txt.prettyName("ASKIM,DETALJPLAN FÖR BOSTÄDER VID SISJÖVÄGEN"), "Askim,detaljplan för Bostäder vid Sisjövägen")
        XCTAssertEqual(Txt.prettyName("12 - Del av SKF:s område"), "Del av SKF:s område")
    }

    func testBands() {
        XCTAssertEqual(EnvTexts.band([55, 60]), "55–60 dBA")
        XCTAssertEqual(EnvTexts.band([0, 45]), "under 45 dBA")
        XCTAssertEqual(EnvTexts.band([65, 100]), "över 65 dBA")
    }
}

final class SearchTests: XCTestCase {
    private func data() -> ([Street], [Address]) {
        var addrs: [Address] = []
        var streets: [Street] = []
        for (si, (name, nrs)) in [("Linnégatan", ["1", "2", "20", "20A"]), ("Övre Linnégatan", ["3"]), ("Lindholmsallén", ["1", "2"])].enumerated() {
            let first = addrs.count
            for nr in nrs {
                addrs.append(Address(id: addrs.count, label: "\(name) \(nr)", street: si, kommun: 0, local: addrs.count, nr: Txt.fold(nr).replacingOccurrences(of: " ", with: ""), e: 0, n: 0, plans: []))
            }
            streets.append(Street(name: name, folded: Txt.fold(name), first: first, count: nrs.count, kommun: 0, postort: "Göteborg"))
        }
        return (streets, addrs)
    }

    func testStreetAndNumber() {
        let (s, a) = data()
        let hits = AddressSearch.search("linnegatan 20", streets: s, address: { a.indices.contains($0) ? a[$0] : nil })
        XCTAssertEqual(hits, [.address(2), .address(3)])
    }

    func testStreetsFirst() {
        let (s, a) = data()
        let hits = AddressSearch.search("lin", streets: s, address: { a.indices.contains($0) ? a[$0] : nil })
        XCTAssertEqual(hits.first, .street(0))
        XCTAssertTrue(hits.contains(.street(2)))
    }

    func testWordInside() {
        let (s, a) = data()
        let hits = AddressSearch.search("linnégatan 3", streets: s, address: { a.indices.contains($0) ? a[$0] : nil })
        XCTAssertEqual(hits, [.address(4)])
    }

    func testExactNumberFirst() {
        let (s, a) = data()
        let hits = AddressSearch.search("linnegatan 2", streets: s, address: { a.indices.contains($0) ? a[$0] : nil })
        XCTAssertEqual(hits, [.address(1), .address(2), .address(3)])
    }

    func testSplit() {
        XCTAssertEqual(AddressSearch.split("Drottninggatan 2 B")?.0, "drottninggatan")
        XCTAssertEqual(AddressSearch.split("Drottninggatan 2 B")?.1, "2b")
        XCTAssertNil(AddressSearch.split("d"))
    }

    func testKommunFromJSON() {
        let k = Kommun.fromJSON(["id": "gavle", "namn": "Gävle", "kommun": "Gävle kommun", "b": 436_000_000, "ngp": 0,
                                 "har": ["geoteknik": 1], "kt": ["b-plan-src": "Källa: <b>Gävle</b>", "b-kallor": [["Adresser", "Gävle kommun"]]]])
        XCTAssertEqual(k?.dir, "k/gavle/")
        XCTAssertEqual(k?.crs, 3006)
        XCTAssertEqual(k?.fixedBase, 436_000_000)
        XCTAssertEqual(k?.ngp, false)
        XCTAssertEqual(k?.lazy, true)
        XCTAssertTrue(k?.has(.geoteknik) ?? false)
        XCTAssertEqual(k?.text("b-plan-src"), "Källa: Gävle")
        XCTAssertEqual(k?.sourceRows.first?.1, "Gävle kommun")
    }

    // Rutan i kommuner.json avgör vilken kommun en position ligger i innan adresserna är laddade.
    func testRuta() throws {
        let k = try XCTUnwrap(Kommun.fromJSON(["id": "boras", "namn": "Borås", "b": 298_000_000, "ruta": [358779, 6381301, 397590, 6422884]]))
        let boras = Sweref.fromWGS84(CLLocationCoordinate2D(latitude: 57.7210, longitude: 12.9401), crs: k.crs)
        XCTAssertTrue(k.rymmer(e: boras.e, n: boras.n, marginal: 0))
        let gavle = Sweref.fromWGS84(CLLocationCoordinate2D(latitude: 60.6749, longitude: 17.1413), crs: k.crs)
        XCTAssertFalse(k.rymmer(e: gavle.e, n: gavle.n, marginal: 300))
        XCTAssertFalse(k.rymmer(e: 358_400, n: 6_400_000, marginal: 300))
        XCTAssertTrue(k.rymmer(e: 358_500, n: 6_400_000, marginal: 300))
        XCTAssertFalse(try XCTUnwrap(Kommun.fromJSON(["id": "x", "namn": "X", "b": 1])).rymmer(e: 0, n: 0, marginal: 300))
    }

    func testKommunInAdLink() {
        let namn = ["Göteborg", "Partille", "Borås", "Upplands Väsby"]
        func k(_ s: String) -> (index: Int?, named: Bool) { AdLink.kommun(in: s.split(separator: "-").map(String.init), namn: namn) }
        XCTAssertEqual(k("lagenhet-2rum-centrum-boras-kommun-brodalsgatan-17e-12345").index, 2)
        XCTAssertEqual(k("villa-5rum-torslanda-goteborgs-kommun-vildkaprifolen-5-12345").index, 0)
        XCTAssertEqual(k("villa-5rum-upplands-vasby-kommun-storgatan-5-12345").index, 3)
        // En kommun som inte finns i appen ska inte bli en träff någon annanstans.
        XCTAssertNil(k("villa-5rum-malmo-kommun-storgatan-5-12345").index)
        XCTAssertTrue(k("villa-5rum-malmo-kommun-storgatan-5-12345").named)
        XCTAssertFalse(k("villa-storgatan-5-12345").named)
    }

    func testAdLink() {
        XCTAssertEqual(AdLink.parse("https://www.hemnet.se/bostad/x-1")?.site, "Hemnet")
        XCTAssertEqual(AdLink.parse("www.booli.se/annons/123")?.site, "Booli")
        XCTAssertNil(AdLink.parse("http://www.hemnet.se/bostad/x"))
        XCTAssertNil(AdLink.parse("https://example.com"))
    }
}

final class PlanWorkTests: XCTestCase {
    private func item(_ fas: String) -> PlanWorkItem {
        PlanWorkItem(work: PlanWork(namn: "Kviberg - Bostäder", slag: "Detaljplan", steg: "", fas: fas, e: 0, n: 0, lank: nil, syn: (nil, nil), ungefar: false), m: 100)
    }

    func testLagaKraftIsNotBuilding() {
        XCTAssertFalse(item("lagakraft").isBuilding)
        XCTAssertTrue(item("lagakraft").isDecided)
        XCTAssertTrue(item("bygge").isBuilding)
        XCTAssertFalse(item("bygge").isDecided)
        XCTAssertFalse(item("samrad").isDecided)
    }

    func testPartilleShowsGoteborgPlanWork() throws {
        let p = try XCTUnwrap(Kommun.all.first { $0.id == "partille" })
        XCTAssertTrue(p.visarPlanarbete)
        XCTAssertFalse(p.has(.planarbete))
        XCTAssertFalse(try XCTUnwrap(Kommun.fromJSON(["id": "gavle", "namn": "Gävle", "b": 1])).visarPlanarbete)
    }
}

final class ParseTests: XCTestCase {
    func testEnvRow() throws {
        let json = #"[3,5,10,116,3,140,1670,530,null,null,null,[198,500,265,770],"KYRKBYN 144:1",475,1,2,[3,"1998","1952"]]"#
        let r = Parse.envRow(try Parse.json(Data(json.utf8)))
        XCTAssertEqual(r.leq, 3)
        XCTAssertEqual(r.no2, 10)
        XCTAssertEqual(r.pm10x10, 116)
        XCTAssertEqual(r.skyfall, 140)
        XCTAssertNil(r.flyg)
        XCTAssertEqual(r.framtid.count, 2)
        XCTAssertEqual(r.framtid[1].m, 770)
        XCTAssertEqual(r.fastighet, "KYRKBYN 144:1")
        XCTAssertEqual(r.area, 475)
        if case let .covered(c, latest, earliest)? = r.geo {
            XCTAssertEqual(c, 3); XCTAssertEqual(latest, "1998"); XCTAssertEqual(earliest, "1952")
        } else { XCTFail("geo saknas") }
    }

    func testLayers() throws {
        let json = #"""
        {"l":[{"id":"ebh","grupp":"Vatten och mark","titel":"Förorenad mark","satt":"lista","in":"Vid punkten: {n}.","nara":"{n}, ungefär {d} bort","nara_intro":"Närmast:","tom":"Inget.","not":"","kalla":"Länsstyrelserna","o":[["Drivmedelshantering","riskklass 2",""],["Verkstad","",""]]},
              {"id":"strand","grupp":"Natur och kulturmiljö","titel":"Strandskydd","satt":"inom","in":"Inom.","tom":"Utanför.","kalla":"Lst","o":[["strandskydd","",""]]}]}
        """#
        let layers = try Parse.layers(Data(json.utf8))
        XCTAssertEqual(layers.count, 2)
        let row = Parse.envRow(try Parse.json(Data(#"[-1,-1,null,null,-1,null,null,null,null,null,null,[],"A 1:2",900,-1,-1,null,[],[0,0,50,0,1,120]]"#.utf8)))
        XCTAssertEqual(row.lager.count, 2)
        XCTAssertEqual(row.fastighet, "A 1:2")
        let near = LayerFact(layer: layers[0], hits: row.lager.map { (layers[0].objects[$0.o], $0.m) })
        XCTAssertEqual(near.text, "Närmast: Drivmedelshantering (riskklass 2), ungefär 50 m bort. Verkstad, ungefär 120 m bort.")
        let inside = LayerFact(layer: layers[0], hits: [(layers[0].objects[0], 0)])
        XCTAssertEqual(inside.text, "Vid punkten: Drivmedelshantering (riskklass 2).")
        XCTAssertEqual(LayerFact(layer: layers[1], hits: []).text, "Utanför.")
        XCTAssertEqual(LayerFact(layer: layers[1], hits: [(layers[1].objects[0], 0)]).text, "Inom.")
    }

    func testMissingIndexIsNil() throws {
        let r = Parse.envRow(try Parse.json(Data(#"[-1,-1,null,null,-1]"#.utf8)))
        XCTAssertNil(r.leq)
        XCTAssertNil(r.radon)
    }
}

final class PermitTests: XCTestCase {
    private let json = #"""
    {"uppdaterad":"2026-12-28","lankar":{"ansokan":"https://goteborg.se/a","beslut":"https://goteborg.se/b"},
     "kol":["dnr","status","atgard","fastighet","adress","x","y","ungefar","beslut","datum","svar","upp","ner"],"b":[
     ["SBN 1","beslut","Bygglov för nybyggnad av garage","Testet 1:1","Provvägen 1",1060,1080,false,"Bygglov med startbesked, bifall","2026-12-17",null,"2026-12-28","2027-02-01"],
     ["SBN 2","ansokan","Bygglov för tillbyggnad","Testet 2:2","",1000,1300,true,null,null,"2027-01-15","2026-12-23","2027-01-16"],
     ["SBN 3","beslut","Marklov för trädfällning","TESTET 9:9","Provvägen 9",9000,9000,false,null,null,null,"2026-12-01","2027-01-05"],
     ["SBN 4","beslut","Bygglov utan läge","Testet 3:3","",null,null,false,null,null,null,"2026-11-24","2026-12-29"]]}
    """#
    private let address = Address(id: 0, label: "Provvägen 2", street: 0, kommun: 0, local: 0, nr: "2", e: 1000, n: 1000, plans: [])

    func testNearSortsOwnPropertyFirst() throws {
        let d = try Parse.permits(Data(json.utf8))
        XCTAssertEqual(d.items.count, 3)
        XCTAssertEqual(d.decisionsURL?.absoluteString, "https://goteborg.se/b")
        XCTAssertEqual(PermitItem.near(address, fastighet: nil, data: d).map(\.id), ["SBN 1", "SBN 2"])
        let own = PermitItem.near(address, fastighet: "Testet 9:9", data: d)
        XCTAssertEqual(own.map(\.id), ["SBN 3", "SBN 1", "SBN 2"])
        XCTAssertEqual(own[0].distanceText, "På fastigheten")
        XCTAssertEqual(own[1].distanceText, "100 m")
        XCTAssertEqual(own[2].distanceText, "ca 300 m")
        XCTAssertTrue(PermitItem.near(address, fastighet: nil, data: nil).isEmpty)
    }

    func testStatusAndDates() throws {
        let i = PermitItem.near(address, fastighet: "Testet 9:9", data: try Parse.permits(Data(json.utf8)))
        XCTAssertEqual(i[1].statusText, "Beviljat 17 december 2026")
        XCTAssertEqual(i[0].statusText, "Beslut, anslagen 1 december 2026")
        XCTAssertEqual(i[2].statusText, "Ansökan, anslagen 23 december 2026")
        XCTAssertEqual(i[2].place, "Testet 2:2")
        let day = { Txt.ymd($0)! }
        XCTAssertEqual(i[2].openUntil(today: day("20270115")), "15 januari 2027")
        XCTAssertNil(i[2].openUntil(today: day("20270116")))
        XCTAssertNil(i[1].openUntil(today: day("20261228")))
        XCTAssertTrue(i[1].isPosted(today: day("20270131")))
        XCTAssertFalse(i[1].isPosted(today: day("20270201")))
    }

    func testQuestionOnlyForClosePermits() throws {
        let d = try Parse.permits(Data(json.utf8))
        XCTAssertEqual(PermitItem.question(PermitItem.near(address, fastighet: nil, data: d))?.text, "Vet säljaren något om bygglovsärendet vid Provvägen 1?")
        XCTAssertNil(PermitItem.question(PermitItem.near(address, fastighet: nil, data: d).filter { $0.id == "SBN 2" }))
    }
}
