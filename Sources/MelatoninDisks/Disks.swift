import AppKit
import Combine
import DiskArbitration
import Foundation
import IOKit
import MelatoninCore

/// Disk Arbitration default, per-volume operations only. Never force or eject the whole device.
// All requests run on the controller's serial worker; callback state is local and synchronized by a semaphore.
final class DiskService: @unchecked Sendable {
    enum Failure: Error { case command, timedOut }
    private let callbacks = DispatchQueue(label: "com.zel0th.Melatonin.arbitration")
    private final class Completion {
        let session: DASession
        let disk: DADisk
        let finished = DispatchSemaphore(value: 0)
        var accepted = false
        init(session: DASession, disk: DADisk) { self.session = session; self.disk = disk }
    }
    private static let completed: DADiskUnmountCallback = { _, dissenter, context in
        guard let context = context else { return }
        let completion = Unmanaged<Completion>.fromOpaque(context).takeRetainedValue()
        completion.accepted = dissenter == nil
        completion.finished.signal()
    }
    // Read-only system metadata, never a shell or a disk-changing command.
    private func info(_ key: String, timeout: TimeInterval = 2) -> [String: Any]? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        p.arguments = ["info", "-plist", key]
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("Melatonin-" + UUID().uuidString)
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return nil }
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let file = try? FileHandle(forWritingTo: temporary) else { return nil }
        defer { try? file.close() }
        p.standardOutput = file; p.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in finished.signal() }
        do { try p.run() } catch { return nil }
        guard finished.wait(timeout: .now() + timeout) == .success else {
            if p.isRunning { p.terminate() }
            return nil
        }
        guard p.terminationStatus == 0, let data = try? Data(contentsOf: temporary),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return plist
    }
    private func uuid(_ dict: [String: Any]) -> String? {
        guard let raw = dict[kDADiskDescriptionVolumeUUIDKey as String] else { return nil }
        let ref = raw as CFTypeRef
        guard CFGetTypeID(ref) == CFUUIDGetTypeID() else { return nil }
        // DiskArbitration documents this value as CFUUID; type checked above.
        let cf = unsafeBitCast(ref, to: CFUUID.self)
        guard let s = CFUUIDCreateString(kCFAllocatorDefault, cf) else { return nil }
        return (s as String).lowercased()
    }
    private func mediaID(_ disk: DADisk) -> UInt64? {
        let media = DADiskCopyIOMedia(disk)
        guard media != 0 else { return nil }
        defer { IOObjectRelease(media) }
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(media, &id) == KERN_SUCCESS, id != 0 else { return nil }
        return id
    }
    private func description(_ disk: DADisk) -> [String: Any]? { DADiskCopyDescription(disk) as? [String: Any] }
    private func path(_ dict: [String: Any]) -> String? { (dict[kDADiskDescriptionVolumePathKey as String] as? URL)?.path }
    private func identity(_ disk: DADisk, _ dict: [String: Any]) -> MediaIdentity? {
        guard let id = uuid(dict), let bsd = DADiskGetBSDName(disk), let media = mediaID(disk) else { return nil }
        return MediaIdentity(uuid: id, bsd: String(cString: bsd), registryID: media)
    }
    private func bootableDataVolumeIsSeparate(_ target:[String:Any],externalPhysical:Bool,deadline:Date) -> Bool {
        guard externalPhysical, (target["FilesystemType"] as? String)?.lowercased()=="exfat",
              target["WholeDisk"] as? Bool == false,
              let targetParent=target["ParentWholeDisk"] as? String,!targetParent.isEmpty else{return false}
        func boundedInfo(_ id:String)->[String:Any]? {
            let time=deadline.timeIntervalSinceNow
            guard time>0.15 else{return nil}
            return info(id,timeout:min(2,time))
        }
        guard let parent=boundedInfo(targetParent),
              parent["DeviceIdentifier"] as? String == targetParent,
              parent["WholeDisk"] as? Bool == true,
              parent["Internal"] as? Bool == false,
              ["usb","thunderbolt","firewire","secure digital","sd"].contains((parent["BusProtocol"] as? String ?? "").lowercased()),
              let root=boundedInfo("/"),root["Internal"] as? Bool == true,
              let stores=root["APFSPhysicalStores"] as? [[String:Any]],!stores.isEmpty,stores.count<=8 else{return false}
        var storeParents:[String]=[]
        for store in stores {
            guard let storeID=store["APFSPhysicalStore"] as? String,
                  let physical=boundedInfo(storeID),physical["DeviceIdentifier"] as? String==storeID,
                  physical["Internal"] as? Bool==true,
                  let whole=physical["ParentWholeDisk"] as? String,!whole.isEmpty else{return false}
            storeParents.append(whole)
        }
        return BootableDataVolumePolicy.permits(fileSystem:target["FilesystemType"] as? String,targetParent:targetParent,
            targetIsExternalPhysicalPartition:externalPhysical,parentIsVerifiedExternalPhysical:true,
            startupIsInternal:true,startupPhysicalStoreParents:storeParents)
    }
    private func volume(_ d: [String: Any], da: [String: Any], id: MediaIdentity,
                        deadline:Date = Date().addingTimeInterval(6)) -> Volume {
        let name = da[kDADiskDescriptionVolumeNameKey as String] as? String ?? id.uuid
        let mount = path(da)
        let bad = Volume(id:id.uuid,name:name,mountPath:mount,external:false,physical:false,local:false,protected:true)
        guard let diskUUID = (d["VolumeUUID"] as? String)?.lowercased(), diskUUID == id.uuid,
              d["DeviceIdentifier"] as? String == id.bsd,
              d["MountPoint"] as? String == mount else { return bad }
        let bus = (d["BusProtocol"] as? String ?? "").lowercased()
        let physicalBus = ["usb","thunderbolt","firewire","secure digital","sd","pci-express","pci"].contains(bus)
        let location = (d["DeviceLocation"] as? String ?? "").lowercased()
        let external = d["Internal"] as? Bool == false && location != "internal"
        let role = (d["APFSVolumeRole"] as? String ?? "").lowercased()
        let roles = (d["APFSVolumeRoles"] as? [String] ?? []).map { $0.lowercased() }
        let excluded = ["system","data","preboot","recovery","vm","update","backup"]
        let local = da[kDADiskDescriptionVolumeNetworkKey as String] as? Bool == false
        let explicitBootable = d["Bootable"] as? Bool == true
        let intrinsicProtection = mount == "/" || excluded.contains(role) || roles.contains(where: { excluded.contains($0) })
        let separateDataPartition = !intrinsicProtection && explicitBootable &&
            bootableDataVolumeIsSeparate(d,externalPhysical:external && physicalBus && local,deadline:deadline)
        let protected = intrinsicProtection || (explicitBootable && !separateDataPartition)
        return Volume(id: id.uuid, name:name,mountPath:mount,external:external,physical:physicalBus,local:local,protected:protected)
    }
    private struct Attached {
        let disk: DADisk
        let da: [String: Any]
        let identity: MediaIdentity
    }
    /// Enumerate IOMedia, not just mounted Finder volumes. A clone with the same UUID must be counted
    /// even if unmounted or itself an unsafe target. Registry IDs detect media replacement.
    private func attached(_ session: DASession) -> [Attached]? {
        guard let match = IOServiceMatching("IOMedia") else { return nil }
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &iter) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iter) }
        var found: [Attached] = []
        while true {
            let item = IOIteratorNext(iter)
            if item == 0 { break }
            defer { IOObjectRelease(item) }
            guard let disk = DADiskCreateFromIOMedia(kCFAllocatorDefault, session, item),
                  let dict = description(disk) else {
                // Incomplete enumeration is not evidence that a clone is absent.
                return nil
            }
            if dict[kDADiskDescriptionVolumeUUIDKey as String] == nil {
                if dict[kDADiskDescriptionVolumeMountableKey as String] as? Bool == true { return nil }
                continue // A container/whole disk without a filesystem UUID.
            }
            guard let id = identity(disk, dict) else { return nil }
            found.append(Attached(disk:disk,da:dict,identity:id))
        }
        // Deduplicate repeated IOKit references without deduplicating *different* media with the same UUID.
        var seen = Set<MediaIdentity>()
        return found.filter { seen.insert($0.identity).inserted }
    }
    private func snapshot(_ session: DASession, uuid: String, deadline: Date) -> [IdentifiedVolume]? {
        guard deadline.timeIntervalSinceNow > 0, let all = attached(session) else { return nil }
        let matches = all.filter { $0.identity.uuid == uuid.lowercased() }
        // A missing UUID or duplicate means no operation, including an unmounted clone.
        guard matches.count == 1, let one = matches.first else { return [] }
        let time = deadline.timeIntervalSinceNow
        guard time > 0, let d = info(one.identity.bsd, timeout: min(2,time)),
              let again = description(one.disk), identity(one.disk,again) == one.identity else { return nil }
        return [IdentifiedVolume(identity:one.identity,volume:volume(d,da:again,id:one.identity,deadline:deadline))]
    }
    func discover() -> [Volume] { discoverIdentified().map(\.volume) }
    func discoverIdentified() -> [IdentifiedVolume] {
        guard let session = DASessionCreate(kCFAllocatorDefault), let all = attached(session) else { return [] }
        let byUUID = Dictionary(grouping: all, by: { $0.identity.uuid })
        return all.compactMap { one in
            guard byUUID[one.identity.uuid]?.count == 1, path(one.da) != nil,
                  let d = info(one.identity.bsd), let again = description(one.disk),
                  identity(one.disk,again) == one.identity else { return nil }
            let v = volume(d, da:again, id:one.identity)
            return v.safe ? IdentifiedVolume(identity:one.identity,volume:v) : nil
        }
    }
    func change(_ uuid: String, operation: DiskChange, expected: MediaIdentity? = nil, deadline: Date, mountGate: DiskWakeGate? = nil, ticket: UInt64? = nil, unmountAllowed:(()->Bool)? = nil) -> DiskChangeResult {
        guard let session = DASessionCreate(kCFAllocatorDefault) else { return .skipped }
        DASessionSetDispatchQueue(session, callbacks)
        // The callback retains the session until it arrives, even if the bounded wait expires.
        var neverDispatched = false
        let result = DiskChangeGate.perform(uuid: uuid, operation: operation, expected: expected,
            snapshot: { self.snapshot(session, uuid:uuid, deadline:deadline) },
            apply: { target, change in
                guard deadline.timeIntervalSinceNow > 1, let all = self.attached(session) else { return nil }
                let matches = all.filter { $0.identity.uuid == target.uuid }
                guard matches.count == 1, let item = matches.first, item.identity == target,
                      (self.path(item.da) != nil) == (change == .unmount) else { return nil }
                let completion = Completion(session:session,disk:item.disk)
                if change == .unmount {
                    guard unmountAllowed?() ?? true else { neverDispatched=true;return nil }
                    let ctx = Unmanaged.passRetained(completion).toOpaque()
                    DADiskUnmount(item.disk,DADiskUnmountOptions(kDADiskUnmountOptionDefault),Self.completed,ctx)
                } else {
                    guard let gate = mountGate, let ticket = ticket,
                          gate.dispatchIfCurrent(ticket, {
                        let ctx = Unmanaged.passRetained(completion).toOpaque()
                        DADiskMount(item.disk,nil,DADiskMountOptions(kDADiskMountOptionDefault),Self.completed,ctx)
                    }) else {
                        // This path proves that no mount was submitted.
                        neverDispatched = true
                        return nil
                    }
                }
                let remaining = max(0,deadline.timeIntervalSinceNow - 0.5)
                guard completion.finished.wait(timeout: .now()+remaining) == .success else { return nil }
                return completion.accepted
            })
        return neverDispatched ? .skipped : result
    }
}
/// Independent inventory: a slow/unavailable NAS must never delay the serial
/// disk-operation worker. Only mounted-volume metadata; never enumerate files,
/// request credentials, mount, unmount or write to a volume here.
enum MountedVolumeInventory {
    static func discover() -> [MountedVolumeObservation] {
        let keys: [URLResourceKey] = [.volumeIsLocalKey, .volumeIsInternalKey, .volumeIsRemovableKey, .volumeIsEjectableKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: []) ?? []
        let requested = Set(keys)
        return urls.compactMap { url -> MountedVolumeObservation? in
            guard let values = try? url.resourceValues(forKeys: requested) else { return nil }
            return MountedVolumeObservation(mountPath: url.path, name: url.lastPathComponent,
                local: values.volumeIsLocal, internalVolume: values.volumeIsInternal,
                removable: values.volumeIsRemovable, ejectable: values.volumeIsEjectable)
        }.sorted { $0.mountPath < $1.mountPath }
    }
}
@MainActor public final class DiskController: ObservableObject {
    @Published public private(set) var volumes: [Volume] = []
    private var visibleIdentities:[String:MediaIdentity]=[:]
    @Published public private(set) var mountedObservations: [MountedVolumeObservation] = []
    @Published public private(set) var networkVolumes: [NetworkMountRecord] = []
    @Published public private(set) var networkBusy = false
    @Published public private(set) var networkUnknown: Set<String> = []
    @Published public private(set) var networkFailed = false
    @Published public private(set) var policies: [String:VolumeDisconnectPolicy] = [:]
    @Published public var showSeparateIcon = true {didSet{save()}}
    public var displayOnlyVolumes: [MountedVolumeObservation] {
        let networkPaths=Set(networkVolumes.map(\.mountPath))
        return MountedVolumeObservation.displayOnly(mountedObservations, actionable: volumes)
            .filter{ !($0.network && networkPaths.contains($0.mountPath)) }
    }
    public var hasMountedVolumes:Bool { !volumes.isEmpty || !networkVolumes.isEmpty || !mountedObservations.isEmpty }
    public var shouldShowSeparateIcon:Bool { moduleEnabled && showSeparateIcon && hasMountedVolumes }
    public func policy(_ id:String)->VolumeDisconnectPolicy { policies[id] ?? .manual }
    public func setPolicy(_ policy:VolumeDisconnectPolicy,for id:String) {
        guard volumes.contains(where:{$0.id==id}) || networkVolumes.contains(where:{$0.id==id}) else{return}
        policies[id]=policy
        _=disconnectEpoch.advance()
        refreshDisplayPolicy()
        save()
    }
    private func refreshDisplayPolicy() {
        wakeGate.setDisplayPolicy(policies.values.contains{$0.applies(system:false)})
    }
    @Published public private(set) var pending: Set<String> = []
    @Published public private(set) var unknown: Set<String> = []
    @Published public private(set) var busy = false
    @Published public private(set) var failed: [String] = []
    @Published public private(set) var moduleEnabled = false
    public var canDisable: Bool { !busy && !networkBusy && pending.isEmpty && unknown.isEmpty && networkUnknown.isEmpty }
    public func enableModule(_ enabled: Bool) {
        guard enabled || canDisable else { return }
        moduleEnabled = enabled
        if !enabled {
            automatic = false; cancelRemount(); mountedObservations = []; networkVolumes=[]; inventoryRequestedAgain = false
            _=disconnectEpoch.advance()
        }
        save()
        if enabled { refresh() }
    }
    @Published public var automatic = false { didSet { save() } }
    @Published public var remount = true { didSet { if !remount { cancelRemount() }; save() } }
    @Published public var onDisplaySleep = false { didSet { wakeGate.setDisplayPolicy(onDisplaySleep); cancelRemount(); save() } }
    @Published public var delay = 5.0 { didSet { save() } }
    @Published public var selected: Set<String> = [] { didSet { save() } }
    private let screenshotFixture:Bool
    private let worker = DispatchQueue(label: "com.zel0th.Melatonin.disks", qos: .userInitiated)
    private let inventoryWorker = DispatchQueue(label: "com.zel0th.Melatonin.volume-inventory", qos: .utility)
    private let networkWorker = DispatchQueue(label:"com.zel0th.Melatonin.network-disconnect",qos:.utility)
    private let disconnectEpoch=DisconnectEpoch()
    private var networkSleepAcknowledgments:[()->Void]=[]
    private var autoRemountIDs:Set<String>=[]
    private var inventoryRunning = false
    private var inventoryRequestedAgain = false
    private let service = DiskService()
    private var wakeTask: Task<Void,Never>?
    private let wakeGate = DiskWakeGate()
    private var remountDeferred = false
    private var sleepAcknowledgments: [() -> Void] = []
    private var refreshRunning = false
    // Registry IDs are valid for the attached media/current boot only.
    // Receipts never survive app restart; an interrupted cycle must be reconciled manually.
    private var receipts: [String: MediaIdentity] = [:]
    public init(screenshotFixture:Bool = false) {
        self.screenshotFixture=screenshotFixture
        if screenshotFixture { return }
        let d = UserDefaults.standard
        moduleEnabled = d.bool(forKey:"disk.module")
        automatic = d.bool(forKey:"disk.auto")
        remount = d.object(forKey:"disk.remount") as? Bool ?? true
        onDisplaySleep = d.bool(forKey:"disk.onDisplaySleep")
        delay = min(60,max(1,d.object(forKey:"disk.delay") as? Double ?? 5))
        selected = Set(d.stringArray(forKey:"disk.selected") ?? [])
        unknown = Set(d.stringArray(forKey:"disk.unknown") ?? []).union(d.stringArray(forKey:"disk.pending") ?? [])
        pending = []
        networkUnknown=Set(d.stringArray(forKey:"disk.networkUnknown") ?? [])
        showSeparateIcon=d.object(forKey:"disk.separateIcon") as? Bool ?? true
        if let stored=d.dictionary(forKey:"disk.perVolumePolicies") as? [String:String] {
            policies=stored.compactMapValues(VolumeDisconnectPolicy.init(rawValue:))
        } else if automatic {
            for id in selected {policies[id]=onDisplaySleep ? .systemOrDisplaySleep : .systemSleep}
        }
        if !unknown.isEmpty || !networkUnknown.isEmpty { moduleEnabled = true }
        refreshDisplayPolicy()
        save()
    }
    private func save() {
        guard !screenshotFixture else { return }
        let d = UserDefaults.standard
        d.set(moduleEnabled,forKey:"disk.module");d.set(automatic,forKey:"disk.auto"); d.set(remount,forKey:"disk.remount")
        d.set(onDisplaySleep,forKey:"disk.onDisplaySleep"); d.set(delay,forKey:"disk.delay")
        d.set(Array(selected),forKey:"disk.selected");d.set(Array(pending),forKey:"disk.pending");d.set(Array(unknown),forKey:"disk.unknown")
        d.set(Array(networkUnknown),forKey:"disk.networkUnknown");d.set(showSeparateIcon,forKey:"disk.separateIcon")
        d.set(policies.mapValues(\.rawValue),forKey:"disk.perVolumePolicies")
    }
    private func refreshInventory() {
        guard !screenshotFixture, moduleEnabled else { return }
        if inventoryRunning { inventoryRequestedAgain = true; return }
        inventoryRunning = true
        inventoryWorker.async { [weak self] in
            let snapshot:[NetworkMountRecord]?
            if #available(macOS 16.0, *) {snapshot=NetworkMountService.snapshot()} else{snapshot=nil}
            let network=(snapshot ?? []).filter{NetworkUnmountGate.unique(snapshot,expected:$0)}
            DispatchQueue.main.async { [weak self] in
                guard let self,self.moduleEnabled else{return}
                if self.networkVolumes != network {self.networkVolumes=network}
            }
            let result = MountedVolumeInventory.discover()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.inventoryRunning = false
                if self.moduleEnabled && self.mountedObservations != result {
                    self.mountedObservations = result
                }
                if self.inventoryRequestedAgain {
                    self.inventoryRequestedAgain = false
                    self.refreshInventory()
                }
            }
        }
    }
    // Only the disposable documentation harness may seed synthetic data.
    public func setFixtureMountedObservations(_ items: [MountedVolumeObservation]) {
        guard screenshotFixture else { return }
        mountedObservations = items
    }
    public func setFixtureLocalVolumes(_ items:[Volume]) {
        guard screenshotFixture else{return}
        volumes=items
    }
    public func setFixtureNetworkVolumes(_ items:[NetworkMountRecord]) {
        guard screenshotFixture else{return}
        networkVolumes=items
    }
    public func setFixtureIssues(failed:[String],unknown:Set<String>,networkFailed:Bool,networkUnknown:Set<String>) {
        guard screenshotFixture else{return}
        self.failed=failed;self.unknown=unknown
        self.networkFailed=networkFailed;self.networkUnknown=networkUnknown
    }
    public func refresh() {
        refreshInventory()
        guard !screenshotFixture, !refreshRunning, !busy else { return }
        refreshRunning = true
        let service = service
        worker.async { [weak self] in
            let result = service.discoverIdentified()
            DispatchQueue.main.async { [weak self] in
                guard let self else{return}
                self.visibleIdentities=Dictionary(uniqueKeysWithValues:result.map{($0.volume.id,$0.identity)})
                let values=result.map(\.volume)
                if self.volumes != values {self.volumes=values}
                self.refreshRunning=false
            }
        }
    }
    private func cancelRemount() {
        wakeTask?.cancel(); wakeTask = nil; remountDeferred = false
        wakeGate.invalidate()
    }
    private func disconnectForSleep(system:Bool,finish:@escaping ()->Void = {}) {
        guard moduleEnabled,!screenshotFixture else{finish();return}
        let localIDs=Set(volumes.filter{policy($0.id).applies(system:system)}.map(\.id))
        let remote=networkVolumes.filter{policy($0.id).applies(system:system)}
        let epoch=disconnectEpoch
        let ticket=epoch.ticket()
        let current={epoch.isCurrent(ticket)}
        let group=DispatchGroup()
        group.enter();group.enter()
        if busy {sleepAcknowledgments.append{group.leave()}}
        else {unmountLocal(localIDs,automaticEvent:true,allowed:current){group.leave()}}
        if networkBusy {networkSleepAcknowledgments.append{group.leave()}}
        else {disconnectNetwork(remote,allowed:current){group.leave()}}
        group.notify(queue:.main){finish()}
    }
    public func systemWillSleep(finish: @escaping () -> Void) {
        wakeGate.systemSleep(true)
        cancelRemount()
        disconnectForSleep(system:true,finish:finish)
    }
    public func systemDidWake() {
        _=disconnectEpoch.advance()
        wakeGate.systemSleep(false)
        scheduleRemount()
    }
    public func displayDidSleep() {
        wakeGate.displaySleep(true)
        guard policies.values.contains(where:{$0.applies(system:false)}) else{return}
        cancelRemount()
        disconnectForSleep(system:false)
    }
    public func displayDidWake() {
        _=disconnectEpoch.advance()
        wakeGate.displaySleep(false)
        if policies.values.contains(where:{$0.applies(system:false)}) {scheduleRemount()}
    }
    public func disconnectLocal(_ id:String) {
        guard volumes.contains(where:{$0.id==id}) else{return}
        unmountLocal([id],automaticEvent:false)
    }
    public func disconnectNetwork(_ record:NetworkMountRecord) {
        guard networkVolumes.contains(record) else{return}
        disconnectNetwork([record])
    }
    private func disconnectNetwork(_ records:[NetworkMountRecord],allowed:@escaping ()->Bool={true},finish:@escaping ()->Void={}) {
        guard moduleEnabled,!screenshotFixture,!networkBusy else{finish();return}
        let targets=records.filter{networkVolumes.contains($0) && !networkUnknown.contains($0.policyID)}
        guard !targets.isEmpty else{finish();return}
        networkBusy=true;networkFailed=false
        networkUnknown.formUnion(targets.map(\.policyID));save()
        let deadline=Date().addingTimeInterval(18)
        networkWorker.async{[weak self] in
            for record in targets {
                let result = Date()<deadline && allowed() ? NetworkMountService.disconnect(record,deadline:deadline,mayDispatch:allowed) : .skipped
                DispatchQueue.main.async{[weak self] in
                    guard let self else{return}
                    if result != .unknown {self.networkUnknown.remove(record.policyID)}
                    if result != .verified {self.networkFailed=true}
                    self.save()
                }
            }
            DispatchQueue.main.async{[weak self] in
                guard let self else{finish();return}
                self.networkBusy=false;self.refreshInventory()
                let acknowledgments=self.networkSleepAcknowledgments
                self.networkSleepAcknowledgments.removeAll()
                acknowledgments.forEach{$0()}
                finish()
            }
        }
    }
    public func acknowledgeNetwork(_ id:String) {
        guard !networkBusy else{return}
        networkUnknown.remove(id);save()
    }
    private func operationFinished() {
        busy = false
        let acknowledgments = sleepAcknowledgments; sleepAcknowledgments.removeAll()
        acknowledgments.forEach { $0() }
        refresh()
        if remountDeferred { scheduleRemount() }
    }
    public func unmountSelected(whenSleeping: Bool = false, finish: @escaping () -> Void = {}) {
        if whenSleeping {disconnectForSleep(system:true,finish:finish);return}
        unmountLocal(selected,automaticEvent:false,finish:finish)
    }
    private func unmountLocal(_ candidates:Set<String>,automaticEvent:Bool,
                              allowed:@escaping ()->Bool={true},finish:@escaping ()->Void={}) {
        cancelRemount()
        if screenshotFixture || !moduleEnabled || busy || candidates.isEmpty {finish();return}
        let ids = candidates.intersection(Set(volumes.map(\.id))).subtracting(unknown).subtracting(pending)
        guard !ids.isEmpty else { finish(); return }
        busy = true; failed = []
        let service = service, deadline = Date().addingTimeInterval(18), identities=visibleIdentities
        // Journal every attempted UUID before dispatch, so a crash/forced sleep cannot falsely imply no change.
        unknown.formUnion(ids);save()
        worker.async { [weak self] in
            for id in ids.sorted() {
                let result:DiskChangeResult
                if Date()>=deadline || !allowed() {result = .skipped}
                else if let identity=identities[id] {
                    result=service.change(id,operation:.unmount,expected:identity,deadline:deadline,unmountAllowed:allowed)
                }else{result = .skipped}
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    switch result {
                    case .verified(let receipt):
                        self.receipts[id]=receipt;self.pending.insert(id);self.unknown.remove(id)
                        if automaticEvent {self.autoRemountIDs.insert(id)}
                    case .skipped:self.unknown.remove(id);self.failed.append(id)
                    case .unknown:self.failed.append(id)
                    }
                    self.save()
                }
            }
            DispatchQueue.main.async {
                guard let self = self else { finish(); return }
                self.operationFinished(); finish()
            }
        }
    }
    public func scheduleRemount() {
        wakeTask?.cancel(); wakeTask = nil; remountDeferred = false
        guard moduleEnabled, remount, let ticket = wakeGate.ticket() else { return }
        if busy { remountDeferred = true; return }
        guard !pending.intersection(autoRemountIDs).subtracting(unknown).isEmpty else { return }
        let ns = UInt64(min(60,max(1,delay))*1_000_000_000)
        wakeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: ns)
            guard !Task.isCancelled, let self = self, self.remount, self.wakeGate.ticket() == ticket else { return }
            if self.busy { self.remountDeferred = true; return }
            self.mountPending(ids:self.autoRemountIDs)
        }
    }
    public func mountPending(){mountPending(ids:pending)}
    private func mountPending(ids requested:Set<String>) {
        guard !screenshotFixture, moduleEnabled, !busy, let ticket = wakeGate.ticket() else{return}
        let ids=pending.intersection(requested).subtracting(unknown)
        guard !ids.isEmpty else { return }
        wakeTask?.cancel(); wakeTask = nil; remountDeferred = false
        busy = true; failed = []
        let service = service, receipts = receipts, gate = wakeGate
        unknown.formUnion(ids);save()
        worker.async { [weak self] in
            for id in ids.sorted() {
                let result: DiskChangeResult
                if gate.ticket() != ticket { result = .skipped }
                else {
                    result = receipts[id].map { service.change(id,operation:.mount,expected:$0,deadline:Date().addingTimeInterval(18),mountGate:gate,ticket:ticket) } ?? .skipped
                }
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    switch result {
                    case .verified: self.receipts.removeValue(forKey:id);self.pending.remove(id);self.unknown.remove(id);self.autoRemountIDs.remove(id)
                    case .skipped: self.unknown.remove(id);self.failed.append(id)
                    case .unknown: self.failed.append(id)
                    }
                    self.save()
                }
            }
            DispatchQueue.main.async { self?.operationFinished() }
        }
    }
    public func forgetPending(_ id: String) { guard !busy else {return}; pending.remove(id);unknown.remove(id);receipts.removeValue(forKey:id);autoRemountIDs.remove(id); save() }
}
