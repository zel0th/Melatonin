import XCTest
@testable import MelatoninCore
final class CoreTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1000)
    let id = "550e8400-e29b-41d4-a716-446655440000"
    func testTimerAndExtension() {
        var s = Session(started: now, end: now.addingTimeInterval(60), origin: .manual, keepDisplay: false)
        XCTAssertEqual(s.remaining(at: now), 60)
        XCTAssertFalse(s.expired(at: now)); XCTAssertTrue(s.expired(at: now.addingTimeInterval(60)))
        s.extend(by: 120, at: now); XCTAssertEqual(s.remaining(at: now), 180)
    }
    func testClockWorkMatchesDisplayedCountdownAndMenuVisibility() {
        let t=Date(timeIntervalSinceReferenceDate:1000)
        let indefinite=Session(started:t,end:nil,origin:.manual,keepDisplay:false)
        let timed=Session(started:t,end:t.addingTimeInterval(125),origin:.manual,keepDisplay:false)
        func publishes(_ visible:Bool,_ show:Bool,_ short:Bool,_ session:Session?,_ previous:Double,_ current:Double)->Bool {
            TickWork.publishesClock(menuVisible:visible,showTime:show,shortTime:short,session:session,previous:t.addingTimeInterval(previous),current:t.addingTimeInterval(current))
        }
        XCTAssertFalse(publishes(false,true,false,nil,0,1))
        XCTAssertFalse(publishes(false,true,false,indefinite,0,1))
        XCTAssertFalse(publishes(false,false,false,timed,0,1))
        XCTAssertTrue(publishes(true,false,true,nil,0,1))
        XCTAssertTrue(publishes(false,true,false,timed,0,1))
        XCTAssertFalse(publishes(false,true,true,timed,0,1))
        XCTAssertTrue(publishes(false,true,true,timed,5,6))
        XCTAssertTrue(publishes(false,true,true,timed,65,66))
        XCTAssertTrue(publishes(false,true,true,timed,124,125))
    }
    func testIdleWorkNeverSkipsActiveSessionOrEnabledRule() {
        let t=Date(timeIntervalSinceReferenceDate:1000)
        let session=Session(started:t,end:nil,origin:.manual,keepDisplay:false)
        var disabled=Trigger();disabled.enabled=false
        XCTAssertFalse(TickWork.needsRuleEnvironment([]))
        XCTAssertFalse(TickWork.needsRuleEnvironment([disabled]))
        XCTAssertTrue(TickWork.needsRuleEnvironment([disabled,Trigger()]))
        XCTAssertFalse(TickWork.needsPowerCheck(session:nil,hasEnabledRules:false))
        XCTAssertTrue(TickWork.needsPowerCheck(session:session,hasEnabledRules:false))
        XCTAssertTrue(TickWork.needsPowerCheck(session:nil,hasEnabledRules:true))
    }
    func testIndefinite() { let s = Session(started: now, end: nil, origin: .manual, keepDisplay: true); XCTAssertNil(s.remaining(at: now)); XCTAssertFalse(s.expired(at: now)) }
    func testTrigger() {
        var t = Trigger(); t.value = "com.example.app"
        XCTAssertTrue(t.matches(Environment(apps: ["com.example.app"])))
        t.enabled = false; XCTAssertFalse(t.matches(Environment(apps: ["com.example.app"])))
        t.enabled = true; t.kind = .schedule; t.value = "23-6"
        XCTAssertTrue(t.matches(Environment(hour: 1))); XCTAssertFalse(t.matches(Environment(hour: 15)))
    }
    func volume(_ mount: String? = "/Volumes/Test", external: Bool = true, physical: Bool = true, local: Bool = true, protected: Bool = false) -> Volume {
        Volume(id: id, name: "Test", mountPath: mount, external: external, physical: physical, local: local, protected: protected)
    }
    func testExplicitSelectionAndNoInternal() {
        XCTAssertEqual(DiskPolicy.unmountCandidates([volume()],selected:[id]).count,1)
        XCTAssertTrue(DiskPolicy.unmountCandidates([volume()],selected:[]).isEmpty)
        for v in [volume(external:false),volume(physical:false),volume(local:false),volume(protected:true),volume("/"),volume("/Volumes/A/b")] {
            XCTAssertTrue(DiskPolicy.unmountCandidates([v],selected:[id]).isEmpty)
        }
    }
    func testIdentityDuplicateFailsClosed() { XCTAssertTrue(DiskPolicy.unmountCandidates([volume(),volume()],selected:[id]).isEmpty) }
    func testRemountOnlyOwnUnmounters() {
        XCTAssertEqual(DiskPolicy.remountCandidates([volume(nil)],pending:[id],selected:[id]).count,1)
        XCTAssertTrue(DiskPolicy.remountCandidates([volume(nil)],pending:[],selected:[id]).isEmpty)
        XCTAssertTrue(DiskPolicy.remountCandidates([volume(nil)],pending:[id],selected:[]).isEmpty)
        XCTAssertTrue(DiskPolicy.remountCandidates([volume()],pending:[id],selected:[id]).isEmpty)
    }
}

extension CoreTests {
    func candidate(_ v: Volume, bsd: String = "disk6s1", registry: UInt64 = 42) -> IdentifiedVolume {
        IdentifiedVolume(identity:MediaIdentity(uuid:v.id,bsd:bsd,registryID:registry),volume:v)
    }
    func testLiveGateRefusesDuplicateIncludingUnmounted() {
        let a=candidate(volume()), clone=candidate(volume(nil),bsd:"disk7s1",registry:51)
        var calls=0
        let result=DiskChangeGate.perform(uuid:id,operation:.unmount,snapshot:{[a,clone]},apply:{_,_ in calls+=1;return true})
        XCTAssertEqual(result,.skipped);XCTAssertEqual(calls,0)
        let remount=DiskChangeGate.perform(uuid:id,operation:.mount,expected:clone.identity,snapshot:{[a,clone]},apply:{_,_ in calls+=1;return true})
        XCTAssertEqual(remount,.skipped);XCTAssertEqual(calls,0)
    }
    func testLiveGateRefusesStaleRegistryAndFailedInventory() {
        let a=candidate(volume()), replacement=candidate(volume(),registry:77)
        var i=0,calls=0
        let res=DiskChangeGate.perform(uuid:id,operation:.unmount,snapshot:{i+=1;return [i==1 ? a:replacement]},apply:{_,_ in calls+=1;return true})
        XCTAssertEqual(res,.skipped);XCTAssertEqual(calls,0)
        XCTAssertEqual(DiskChangeGate.perform(uuid:id,operation:.unmount,snapshot:{nil},apply:{_,_ in calls+=1;return true}),.skipped)
        XCTAssertEqual(calls,0)
    }
    func testLiveGateVerifiesAfterStateAndUnknownTimeout() {
        let before=candidate(volume()), after=candidate(volume(nil))
        var count=0,calls=0
        let res=DiskChangeGate.perform(uuid:id,operation:.unmount,snapshot:{count+=1;return [count<3 ? before:after]},apply:{identity,operation in XCTAssertEqual(identity,before.identity);XCTAssertEqual(operation,.unmount);calls+=1;return true})
        XCTAssertEqual(res,.verified(before.identity));XCTAssertEqual(calls,1)
        XCTAssertEqual(DiskChangeGate.perform(uuid:id,operation:.unmount,snapshot:{[before]},apply:{_,_ in nil}),.unknown)
        XCTAssertEqual(DiskChangeGate.perform(uuid:id,operation:.unmount,snapshot:{[before]},apply:{_,_ in true}),.unknown)
        XCTAssertEqual(DiskChangeGate.perform(uuid:id,operation:.mount,expected:after.identity,snapshot:{[candidate(volume(nil),registry:99)]},apply:{_,_ in calls+=1;return true}),.skipped)
        XCTAssertEqual(calls,1)
    }
}

extension CoreTests {
    func testAnalyticsClipsRangeAndCrossesDayBoundary() {
        var calendar=Calendar(identifier:.gregorian);calendar.timeZone=TimeZone(secondsFromGMT:0)!
        let start=Date(timeIntervalSince1970:0)
        let s=Session(started:start.addingTimeInterval(-3600),end:nil,origin:.manual,keepDisplay:false)
        let r=SessionRecord(s,at:start.addingTimeInterval(3600))
        let second=Session(started:start.addingTimeInterval(23*3600),end:nil,origin:.trigger,keepDisplay:false)
        let r2=SessionRecord(second,at:start.addingTimeInterval(25*3600))
        let stats=Analytics(records:[r,r2],range:DateInterval(start:start,end:start.addingTimeInterval(48*3600)),calendar:calendar)
        XCTAssertEqual(stats.total,10800);XCTAssertEqual(stats.count,2);XCTAssertEqual(stats.activeDays,2)
        XCTAssertEqual(stats.days.map(\.seconds),[7200,3600])
        XCTAssertEqual(stats.heat.flatMap{$0}.reduce(0,+),10800)
        XCTAssertEqual(stats.origins.first{$0.origin == .trigger}?.seconds,7200)
    }
    func testNoDataAnalytics() {
        let stats=Analytics(records:[],range:DateInterval(start:now,end:now.addingTimeInterval(60)))
        XCTAssertEqual(stats.total,0);XCTAssertEqual(stats.average,0);XCTAssertEqual(stats.count,0)
        XCTAssertTrue(stats.heat.flatMap{$0}.allSatisfy{$0==0})
    }
}

extension CoreTests {
    func testCombinedDisplayAndSystemSleepInvalidatesStaleRemount() throws {
        let gate = DiskWakeGate()
        gate.setDisplayPolicy(true)
        let old = try XCTUnwrap(gate.ticket())
        var calls = 0
        gate.displaySleep(true) // display-triggered unmount has begun
        gate.systemSleep(true)  // system sleeps while it is in flight
        gate.displaySleep(false) // possible out-of-order screen wake
        XCTAssertNil(gate.ticket())
        XCTAssertFalse(gate.dispatchIfCurrent(old) { calls += 1 })
        gate.systemSleep(false)
        let wake = try XCTUnwrap(gate.ticket())
        gate.systemSleep(true) // new sleep interrupts delayed remount
        XCTAssertFalse(gate.dispatchIfCurrent(wake) { calls += 1 })
        gate.systemSleep(false)
        let current = try XCTUnwrap(gate.ticket())
        XCTAssertFalse(gate.dispatchIfCurrent(wake) { calls += 1 })
        XCTAssertTrue(gate.dispatchIfCurrent(current) { calls += 1 })
        XCTAssertEqual(calls, 1)
        gate.displaySleep(true) // stop dispatching additional volumes
        XCTAssertFalse(gate.dispatchIfCurrent(current) { calls += 1 })
        XCTAssertEqual(calls, 1)
    }
    func testDisplayOnlyWakeIsIgnoredWhenPolicyIsOff() throws {
        let gate = DiskWakeGate()
        let ticket = try XCTUnwrap(gate.ticket())
        gate.displaySleep(true)
        XCTAssertEqual(gate.ticket(), ticket)
        gate.systemSleep(true)
        XCTAssertNil(gate.ticket())
        gate.systemSleep(false)
        let next = try XCTUnwrap(gate.ticket())
        XCTAssertNotEqual(next, ticket)
        gate.invalidate()
        XCTAssertFalse(gate.dispatchIfCurrent(next) { XCTFail("stale dispatch") })
    }
}

extension CoreTests {
    func testMountedInventorySeparatesDisplayFromOperationIdentity() throws {
        let usb = try XCTUnwrap(MountedVolumeObservation(mountPath:"/Volumes/USB", name:"USB", local:true, internalVolume:false, removable:true, ejectable:true))
        let nas = try XCTUnwrap(MountedVolumeObservation(mountPath:"/Volumes/NAS", name:"NAS", local:false, internalVolume:nil, removable:false, ejectable:false))
        XCTAssertNil(MountedVolumeObservation(mountPath:"/",name:"Startup",local:true,internalVolume:true,removable:false,ejectable:false))
        XCTAssertNil(MountedVolumeObservation(mountPath:"/System/Volumes/Data",name:"Data",local:true,internalVolume:true,removable:false,ejectable:false))
        XCTAssertTrue(nas.network); XCTAssertFalse(usb.network)
        let id = UUID().uuidString
        let protected = Volume(id:id,name:"USB",mountPath:usb.mountPath,external:true,physical:true,local:true,protected:true)
        XCTAssertFalse(protected.safe)
        XCTAssertEqual(Set(MountedVolumeObservation.displayOnly([usb,nas,nas],actionable:[protected]).map(\.id)),Set([usb.id,nas.id]))
        XCTAssertTrue(DiskPolicy.unmountCandidates([protected],selected:[protected.id]).isEmpty)
        let safe = Volume(id:id,name:"USB",mountPath:usb.mountPath,external:true,physical:true,local:true,protected:false)
        XCTAssertEqual(MountedVolumeObservation.displayOnly([usb,nas],actionable:[safe]),[nas])
        XCTAssertTrue(DiskPolicy.unmountCandidates([safe],selected:[usb.id,nas.id]).isEmpty)
    }
}
