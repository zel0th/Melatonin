import XCTest
@testable import MelatoninCore
final class AutomationTests:XCTestCase {
    func testLegacyTriggerDecodesAndMatches()throws {
        let data=Data("""
        {"id":"550e8400-e29b-41d4-a716-446655440000","name":"Old","kind":"runningApp","value":"com.example.app","enabled":true,"keepDisplay":false}
        """.utf8)
        let r=try JSONDecoder().decode(Trigger.self,from:data)
        XCTAssertEqual(r.matchMode,.all);XCTAssertTrue(r.additionalConditions.isEmpty)
        XCTAssertTrue(r.matches(Environment(apps:["com.example.app"])))
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self,from:JSONEncoder().encode(r)),r)
    }
    func testAllAnyAndDisabled(){
        var r=Trigger();r.kind = .runningApp;r.value="com.example.app"
        r.additionalConditions=[TriggerCondition(kind:.powerAdapter)]
        XCTAssertTrue(r.matches(Environment(apps:["com.example.app"],onAC:true)))
        XCTAssertFalse(r.matches(Environment(apps:["com.example.app"],onAC:false)))
        r.matchMode = .any
        XCTAssertTrue(r.matches(Environment(onAC:true)))
        XCTAssertFalse(r.matches(Environment(onAC:false)))
        r.enabled=false;XCTAssertFalse(r.matches(Environment(apps:["com.example.app"],onAC:true)))
    }
    func testSignalExpiryAndAuthorization(){
        var store=SignalStore();let date=Date(timeIntervalSince1970:100)
        XCTAssertFalse(store.receive(name:"work",ttl:30,allowed:[],at:date))
        XCTAssertFalse(store.receive(name:"work",ttl:3601,allowed:["work"],at:date))
        XCTAssertTrue(store.receive(name:"work",ttl:30,allowed:["work"],at:date))
        var r=Trigger();r.kind = .signal;r.value="work";XCTAssertEqual(r.configuredSignals,["work"])
        XCTAssertTrue(r.matches(Environment(signals:store.active(at:date))))
        XCTAssertFalse(r.matches(Environment(signals:store.active(at:date.addingTimeInterval(30)))))
        store.clear();XCTAssertTrue(store.active(at:date).isEmpty)
    }
    func testStrictCommands(){
        func parse(_ s:String)->AutomationCommand?{URL(string:s).flatMap(AutomationCommand.parse)}
        XCTAssertEqual(parse("melatonin://start?minutes=60"),.start(minutes:60))
        XCTAssertEqual(parse("melatonin://start?minutes=0"),.start(minutes:0))
        XCTAssertEqual(parse("melatonin://end"),.end)
        XCTAssertEqual(parse("melatonin://pause?minutes=15"),.pause(minutes:15))
        XCTAssertEqual(parse("melatonin://resume"),.resume)
        XCTAssertEqual(parse("melatonin://signal?name=work&ttl=30"),.signal(name:"work",ttl:30))
        for bad in ["melatonin://start","melatonin://start?minutes=-1","melatonin://start?minutes=1441","melatonin://start?minutes=inf","melatonin://start?minutes=10&minutes=20","melatonin://unmount","melatonin://start?minutes=1&command=ls","melatonin://user@end","melatonin://end/path","melatonin://end#fragment","https://end","melatonin://signal?name=a%20b&ttl=1","melatonin://signal?name=work&ttl=0","melatonin://signal?name=work&ttl=3601"]{XCTAssertNil(parse(bad),bad)}
    }
}
