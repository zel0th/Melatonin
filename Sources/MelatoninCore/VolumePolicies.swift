import Foundation

/// Manual is the default even when a new volume matches an existing name/path.
public enum VolumeDisconnectPolicy: String, CaseIterable, Codable, Sendable {
    case manual, systemSleep, displaySleep, systemOrDisplaySleep
    public func applies(system: Bool) -> Bool {
        switch self {
        case .manual: return false
        case .systemSleep: return system
        case .displaySleep: return !system
        case .systemOrDisplaySleep: return true
        }
    }
}

/// A network volume's stable policy key is distinct from its current attachment.
/// Paths alone never authorize an operation. The source is represented only by a hash.
public struct NetworkMountRecord: Identifiable, Equatable, Sendable {
    public let policyID: String
    public let mountPath: String
    public let fileSystem: String
    public let owner: UInt32
    public let fsid0: Int32
    public let fsid1: Int32
    public var id: String { policyID }
    public var name: String { (mountPath as NSString).lastPathComponent }

    public init?(policyID:String,mountPath:String,fileSystem:String,owner:UInt32,fsid0:Int32,fsid1:Int32) {
        let prefix="/Volumes/"
        guard policyID.hasPrefix("network:"), policyID.count == 72,
              policyID.dropFirst(8).allSatisfy({ "0123456789abcdef".contains($0) }),
              mountPath.hasPrefix(prefix), !mountPath.dropFirst(prefix.count).isEmpty,
              !mountPath.dropFirst(prefix.count).contains("/"),
              fileSystem == "smbfs", fsid0 != 0 || fsid1 != 0 else { return nil }
        self.policyID=policyID; self.mountPath=mountPath; self.fileSystem=fileSystem
        self.owner=owner; self.fsid0=fsid0; self.fsid1=fsid1
    }
}
public enum NetworkUnmountDispatch: Equatable, Sendable {
    case notDispatched
    case returned(success: Bool)
}
public enum NetworkUnmountResult: Equatable, Sendable {
    case verified, skipped, unknown
}
public enum NetworkUnmountGate {
    public static func unique(_ snapshot:[NetworkMountRecord]?,expected:NetworkMountRecord) -> Bool {
        guard let snapshot else {return false}
        let atPath=snapshot.filter{$0.mountPath==expected.mountPath}
        let identity=snapshot.filter{$0.policyID==expected.policyID}
        return atPath==[expected] && identity==[expected]
    }
    public static func perform(expected:NetworkMountRecord,
                               snapshot:()->[NetworkMountRecord]?,
                               apply:(NetworkMountRecord)->NetworkUnmountDispatch) -> NetworkUnmountResult {
        guard unique(snapshot(),expected:expected) else{return .skipped}
        switch apply(expected) {
        case .notDispatched:return .skipped
        case .returned(let success):
            guard let after=snapshot() else{return .unknown}
            // If another mount appears at the same path or the original is
            // present at a different path, treat the result as uncertain.
            let related=after.filter{$0.mountPath==expected.mountPath || $0.policyID==expected.policyID}
            if success && related.isEmpty{return .verified}
            if !success && related==[expected]{return .skipped}
            return .unknown
        }
    }
}

/// diskutil's Bootable flag alone also occurs on external ExFAT data sticks.
/// Relax it only when the target is proven to be a separate external physical
/// ExFAT partition and every current startup physical store is proven internal.
public enum BootableDataVolumePolicy {
    public static func permits(fileSystem:String?, targetParent:String?, targetIsExternalPhysicalPartition:Bool,
                               parentIsVerifiedExternalPhysical:Bool, startupIsInternal:Bool,
                               startupPhysicalStoreParents:[String]?) -> Bool {
        guard fileSystem?.lowercased()=="exfat",let targetParent,!targetParent.isEmpty,
              targetIsExternalPhysicalPartition,parentIsVerifiedExternalPhysical,startupIsInternal,
              let startupPhysicalStoreParents,!startupPhysicalStoreParents.isEmpty,
              startupPhysicalStoreParents.allSatisfy({!$0.isEmpty && $0 != targetParent}) else{return false}
        return true
    }
}

public final class DisconnectEpoch: @unchecked Sendable {
    private let lock=NSLock()
    private var generation:UInt64=0
    public init(){}
    public func advance()->UInt64 {lock.lock();defer{lock.unlock()};generation &+= 1;return generation}
    public func ticket()->UInt64 {lock.lock();defer{lock.unlock()};return generation}
    public func isCurrent(_ ticket:UInt64)->Bool {lock.lock();defer{lock.unlock()};return generation==ticket}
}


/// Presentation only: make a single compact, actionable menu row while
/// preserving the distinction between a failure and an uncertain outcome.
/// These keys are displayed in an explicit detail alert, never as menu titles.
public struct DiskMenuNotice: Equatable, Sendable {
    public let failed:Bool
    public let localUnknown:Bool
    public let networkUnknown:Bool
    public init(failed:Bool,localUnknown:Bool,networkUnknown:Bool) {
        self.failed=failed;self.localUnknown=localUnknown;self.networkUnknown=networkUnknown
    }
    public var hasIssue:Bool { failed || localUnknown || networkUnknown }
    public var summaryKey:String { localUnknown || networkUnknown ? "disk.status.unknown" : "disk.status.error" }
    public var actionKey:String { localUnknown || networkUnknown ? "disk.status.unknown.details" : "disk.status.error.details" }
    public var detailKeys:[String] {
        var result:[String]=[]
        if failed {result.append("disk.error")}
        if localUnknown {result.append("disk.unknown")}
        if networkUnknown {result.append("disk.network.unknown")}
        return result
    }
}
