import XCTest
@testable import MelatoninCore

final class VolumePolicyTests:XCTestCase {
    let a=NetworkMountRecord(policyID:"network:"+String(repeating:"a",count:64),mountPath:"/Volumes/NAS",fileSystem:"smbfs",owner:501,fsid0:1,fsid1:2)!
    let replacement=NetworkMountRecord(policyID:"network:"+String(repeating:"a",count:64),mountPath:"/Volumes/NAS",fileSystem:"smbfs",owner:501,fsid0:1,fsid1:3)!
    let other=NetworkMountRecord(policyID:"network:"+String(repeating:"b",count:64),mountPath:"/Volumes/Other",fileSystem:"smbfs",owner:501,fsid0:3,fsid1:4)!

    func testPolicyOnlyAppliesToRequestedSleepEvent() {
        XCTAssertFalse(VolumeDisconnectPolicy.manual.applies(system:true))
        XCTAssertFalse(VolumeDisconnectPolicy.manual.applies(system:false))
        XCTAssertTrue(VolumeDisconnectPolicy.systemSleep.applies(system:true))
        XCTAssertFalse(VolumeDisconnectPolicy.systemSleep.applies(system:false))
        XCTAssertTrue(VolumeDisconnectPolicy.displaySleep.applies(system:false))
        XCTAssertFalse(VolumeDisconnectPolicy.displaySleep.applies(system:true))
        XCTAssertTrue(VolumeDisconnectPolicy.systemOrDisplaySleep.applies(system:true))
        XCTAssertTrue(VolumeDisconnectPolicy.systemOrDisplaySleep.applies(system:false))
    }
    func testNetworkRecordsRejectSystemAndNestedMounts() {
        XCTAssertNil(NetworkMountRecord(policyID:a.policyID,mountPath:"/System/Volumes/Data",fileSystem:"smbfs",owner:501,fsid0:1,fsid1:2))
        XCTAssertNil(NetworkMountRecord(policyID:a.policyID,mountPath:"/Volumes/NAS/folder",fileSystem:"smbfs",owner:501,fsid0:1,fsid1:2))
        XCTAssertNil(NetworkMountRecord(policyID:a.policyID,mountPath:"/Volumes/NAS",fileSystem:"autofs",owner:501,fsid0:1,fsid1:2))
        XCTAssertNil(NetworkMountRecord(policyID:a.policyID,mountPath:"/Volumes/NAS",fileSystem:"smbfs",owner:501,fsid0:0,fsid1:0))
    }
    func testStaleAttachmentOrAmbiguousSnapshotNeverDispatches() {
        for snapshot in [nil,[],[replacement],[a,a],[a,replacement]] as [[NetworkMountRecord]?] {
            XCTAssertEqual(NetworkUnmountGate.perform(expected:a,snapshot:{snapshot},apply:{_ in XCTFail("unsafe dispatch");return .returned(success:true)}),.skipped)
        }
    }
    func testVerifiedOnlyWhenExactMountGoneAndOtherRetained() {
        var current=[a,other]
        XCTAssertEqual(NetworkUnmountGate.perform(expected:a,snapshot:{current},apply:{record in
            XCTAssertEqual(record,self.a);current=[self.other];return .returned(success:true)
        }),.verified)
        XCTAssertEqual(current,[other])
    }
    func testBusyUnchangedIsSkippedAndReplacementIsUnknown() {
        var current=[a]
        XCTAssertEqual(NetworkUnmountGate.perform(expected:a,snapshot:{current},apply:{_ in .returned(success:false)}),.skipped)
        XCTAssertEqual(NetworkUnmountGate.perform(expected:a,snapshot:{current},apply:{_ in current=[self.replacement];return .returned(success:true)}),.unknown)
        XCTAssertEqual(NetworkUnmountGate.perform(expected:replacement,snapshot:{current},apply:{_ in .notDispatched}),.skipped)
    }
}

extension VolumePolicyTests {
    func testBootableExfatRequiresSeparateProvenInternalStartup() {
        func allowed(_ fs:String?="exfat",_ parent:String?="disk7",_ external:Bool=true,
                     _ verified:Bool=true,_ startup:Bool=true,_ stores:[String]?=["disk0"])->Bool {
            BootableDataVolumePolicy.permits(fileSystem:fs,targetParent:parent,
                targetIsExternalPhysicalPartition:external,parentIsVerifiedExternalPhysical:verified,
                startupIsInternal:startup,startupPhysicalStoreParents:stores)
        }
        XCTAssertTrue(allowed())
        XCTAssertFalse(allowed("apfs"))
        XCTAssertFalse(allowed("msdos"))
        XCTAssertFalse(allowed("exfat",nil))
        XCTAssertFalse(allowed("exfat","disk7",false))
        XCTAssertFalse(allowed("exfat","disk7",true,false))
        XCTAssertFalse(allowed("exfat","disk7",true,true,false))
        XCTAssertFalse(allowed("exfat","disk7",true,true,true,nil))
        XCTAssertFalse(allowed("exfat","disk7",true,true,true,[]))
        XCTAssertFalse(allowed("exfat","disk7",true,true,true,["disk0","disk7"]))
    }
}

extension VolumePolicyTests {
    func testWakeOrPolicyChangeInvalidatesPendingDisconnect() {
        let epoch=DisconnectEpoch()
        let old=epoch.ticket()
        XCTAssertTrue(epoch.isCurrent(old))
        _=epoch.advance()
        XCTAssertFalse(epoch.isCurrent(old))
        XCTAssertTrue(epoch.isCurrent(epoch.ticket()))
    }
}


extension VolumePolicyTests {
    func testDiskMenuNoticePreservesEveryIssueWithoutExpandingMenu() {
        let clean=DiskMenuNotice(failed:false,localUnknown:false,networkUnknown:false)
        XCTAssertFalse(clean.hasIssue);XCTAssertTrue(clean.detailKeys.isEmpty)
        let failure=DiskMenuNotice(failed:true,localUnknown:false,networkUnknown:false)
        XCTAssertTrue(failure.hasIssue)
        XCTAssertEqual(failure.actionKey,"disk.status.error.details")
        XCTAssertEqual(failure.detailKeys,["disk.error"])
        let network=DiskMenuNotice(failed:false,localUnknown:false,networkUnknown:true)
        XCTAssertTrue(network.hasIssue)
        XCTAssertEqual(network.actionKey,"disk.status.unknown.details")
        XCTAssertEqual(network.detailKeys,["disk.network.unknown"])
        let combined=DiskMenuNotice(failed:true,localUnknown:true,networkUnknown:true)
        XCTAssertEqual(combined.summaryKey,"disk.status.unknown")
        XCTAssertEqual(combined.actionKey,"disk.status.unknown.details")
        XCTAssertEqual(combined.detailKeys,["disk.error","disk.unknown","disk.network.unknown"])
    }
}
