import Foundation

public struct Session: Equatable, Codable {
    public enum Origin: String, Codable, CaseIterable { case manual, trigger, launchWake, script, appOrDownload }
    public let started: Date
    public var end: Date?
    public var origin: Origin
    public var keepDisplay: Bool
    public init(started: Date, end: Date?, origin: Origin, keepDisplay: Bool) {
        self.started = started; self.end = end; self.origin = origin; self.keepDisplay = keepDisplay
    }
    public func remaining(at time: Date) -> TimeInterval? { end.map { max(0, $0.timeIntervalSince(time)) } }
    public func expired(at time: Date) -> Bool { end.map { $0 <= time } ?? false }
    public mutating func extend(by seconds: TimeInterval, at time: Date) {
        if let end = end { self.end = max(time, end).addingTimeInterval(seconds) }
    }
}

/// Decide which periodic UI/environment work is needed without changing the
/// frequency or timing of session expiry, app lifetime or the safety watchdog.
public enum TickWork {
    public static func publishesClock(menuVisible:Bool,showTime:Bool,shortTime:Bool,session:Session?,previous:Date,current:Date)->Bool {
        if menuVisible {return true}
        guard showTime,let session,let before=session.remaining(at:previous),let after=session.remaining(at:current) else{return false}
        // Keep the status-item update cadence equal to the displayed clock.
        // Short clock has the distinct '<0:01' bucket at 1...59 seconds.
        func bucket(_ seconds:TimeInterval)->Double {
            let rounded=max(0,seconds.rounded(.up))
            return shortTime ? (rounded>0 && rounded<60 ? -1 : floor(rounded/60)):rounded
        }
        return bucket(before) != bucket(after)
    }
    public static func needsRuleEnvironment(_ triggers:[Trigger])->Bool { triggers.contains(where:\.enabled) }
    public static func needsPowerCheck(session:Session?,hasEnabledRules:Bool)->Bool {session != nil || hasEnabledRules}
}

public struct TriggerCondition: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var kind: Trigger.Kind
    public var value: String
    public init(kind:Trigger.Kind = .runningApp, value:String = "") {self.kind=kind;self.value=value}
    public func matches(_ s: Environment) -> Bool {
        switch kind {
        case .runningApp: return !value.isEmpty && s.apps.contains(value)
        case .frontmostApp: return !value.isEmpty && s.frontmost == value
        case .powerAdapter: return s.onAC == true
        case .battery: return s.onAC == false
        case .externalDisplay: return s.displayCount > 1
        case .mountedVolume: return !value.isEmpty && s.volumes.contains(value.lowercased())
        case .idle: guard let minutes=Double(value),minutes.isFinite,minutes>0 else{return false};return s.idleSeconds>=60*minutes
        case .schedule:
            let parts=value.split(separator:"-",omittingEmptySubsequences:false)
            guard parts.count==2,let first=Int(parts[0]),let last=Int(parts[1]),(0..<24).contains(first),(0..<24).contains(last),first != last else{return false}
            return first<last ? (first..<last).contains(s.hour):s.hour>=first || s.hour<last
        case .signal: return AutomationCommand.validSignal(value) && s.signals.contains(value)
        }
    }
}
public struct Trigger: Codable, Identifiable, Equatable {
    public enum Kind: String, CaseIterable, Codable {
        case runningApp, frontmostApp, powerAdapter, battery, externalDisplay, mountedVolume, idle, schedule, signal
    }
    public enum MatchMode:String,CaseIterable,Codable {case all,any}
    public var id=UUID()
    public var name=""
    public var kind:Kind = .runningApp
    public var value=""
    public var enabled=true
    public var keepDisplay=false
    public var matchMode:MatchMode = .all
    public var additionalConditions:[TriggerCondition] = []
    public init(){}
    enum CodingKeys:String,CodingKey{case id,name,kind,value,enabled,keepDisplay,matchMode,additionalConditions}
    public init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        id=try c.decodeIfPresent(UUID.self,forKey:.id) ?? UUID()
        name=try c.decodeIfPresent(String.self,forKey:.name) ?? ""
        kind=try c.decode(Kind.self,forKey:.kind)
        value=try c.decodeIfPresent(String.self,forKey:.value) ?? ""
        enabled=try c.decodeIfPresent(Bool.self,forKey:.enabled) ?? true
        keepDisplay=try c.decodeIfPresent(Bool.self,forKey:.keepDisplay) ?? false
        matchMode=try c.decodeIfPresent(MatchMode.self,forKey:.matchMode) ?? .all
        additionalConditions=try c.decodeIfPresent([TriggerCondition].self,forKey:.additionalConditions) ?? []
    }
    public func matches(_ s:Environment)->Bool {
        guard enabled,additionalConditions.count<=15 else{return false}
        let first=TriggerCondition(kind:kind,value:value).matches(s)
        switch matchMode{
        case .all:return first && additionalConditions.allSatisfy{$0.matches(s)}
        case .any:return first || additionalConditions.contains{$0.matches(s)}
        }
    }
    public var configuredSignals:Set<String>{
        guard enabled else{return []}
        let first=kind == .signal ? [value]:[]
        return Set((first+additionalConditions.filter{$0.kind == .signal}.map(\.value)).filter(AutomationCommand.validSignal))
    }
}
public struct Environment {
    public var apps: Set<String>; public var frontmost: String?; public var onAC: Bool?
    public var displayCount: Int; public var volumes: Set<String>; public var idleSeconds: Double; public var hour: Int
    public var signals:Set<String>
    public init(apps: Set<String> = [], frontmost: String? = nil, onAC: Bool? = nil, displayCount: Int = 1, volumes: Set<String> = [], idleSeconds: Double = 0, hour: Int = 0, signals:Set<String> = []) {
        self.apps = apps; self.frontmost = frontmost; self.onAC = onAC; self.displayCount = displayCount
        self.volumes = volumes; self.idleSeconds = idleSeconds; self.hour = hour; self.signals=signals
    }
}
public struct Volume: Codable, Identifiable, Equatable {
    public var id: String; public var name: String; public var mountPath: String?
    public var external: Bool; public var physical: Bool; public var local: Bool; public var protected: Bool
    public init(id: String, name: String, mountPath: String?, external: Bool, physical: Bool, local: Bool, protected: Bool) {
        self.id = id.lowercased(); self.name = name; self.mountPath = mountPath; self.external = external; self.physical = physical; self.local = local; self.protected = protected
    }
    public var safe: Bool {
        guard UUID(uuidString: id) != nil, external, physical, local, !protected else { return false }
        guard let path = mountPath else { return true }
        return path.hasPrefix("/Volumes/") && !path.dropFirst("/Volumes/".count).contains("/")
    }
}
/// Read-only inventory of a currently mounted external or network volume.
/// Its path is a presentation identity, never an operation UUID.
public struct MountedVolumeObservation: Identifiable, Equatable, Sendable {
    public let mountPath: String
    public let name: String
    public let network: Bool
    public var id: String { mountPath }
    public init?(mountPath: String, name: String, local: Bool?, internalVolume: Bool?, removable: Bool?, ejectable: Bool?) {
        let prefix="/Volumes/"
        guard mountPath.hasPrefix(prefix), !mountPath.dropFirst(prefix.count).isEmpty,
              !mountPath.dropFirst(prefix.count).contains("/"),
              local == false || internalVolume == false || removable == true || ejectable == true else { return nil }
        self.mountPath = mountPath
        self.name = name.isEmpty ? (mountPath as NSString).lastPathComponent : name
        self.network = local == false
    }
    public static func displayOnly(_ observations: [Self], actionable: [Volume]) -> [Self] {
        let eligiblePaths = Set(actionable.filter { $0.safe }.compactMap(\.mountPath))
        var seen = Set<String>()
        return observations.filter { item in
            (item.network || !eligiblePaths.contains(item.mountPath)) && seen.insert(item.mountPath).inserted
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
public enum DiskPolicy {
    public static func unmountCandidates(_ volumes: [Volume], selected: Set<String>) -> [Volume] {
        let counts = Dictionary(grouping: volumes, by: \.id)
        return volumes.filter { $0.safe && $0.mountPath != nil && selected.contains($0.id) && counts[$0.id]?.count == 1 }
    }
    public static func remountCandidates(_ volumes: [Volume], pending: Set<String>, selected: Set<String>) -> [Volume] {
        let counts = Dictionary(grouping: volumes, by: \.id)
        return volumes.filter { $0.safe && $0.mountPath == nil && pending.contains($0.id) && selected.contains($0.id) && counts[$0.id]?.count == 1 }
    }
}
public struct SessionRecord: Codable, Identifiable {
    public var id = UUID(); public let start: Date; public let end: Date; public let origin: Session.Origin
    public init(_ s: Session, at date: Date) { start = s.started; end = max(s.started,date); origin = s.origin }
    public var duration: TimeInterval { end.timeIntervalSince(start) }
}

// MARK: - Production-facing storage change gate
public struct MediaIdentity: Codable, Equatable, Hashable, Sendable {
    public let uuid: String
    public let bsd: String
    public let registryID: UInt64
    public init(uuid: String, bsd: String, registryID: UInt64) {
        self.uuid = uuid.lowercased(); self.bsd = bsd; self.registryID = registryID
    }
}
public struct IdentifiedVolume: Equatable {
    public let identity: MediaIdentity
    public let volume: Volume
    public init(identity: MediaIdentity, volume: Volume) { self.identity = identity; self.volume = volume }
}
public enum DiskChange: Equatable { case mount, unmount }
public enum DiskChangeResult: Equatable { case verified(MediaIdentity), skipped, unknown }

public enum DiskChangeGate {
    // All attached candidates (even unmounted/unsafe ones) must be supplied.
    public static func unique(_ all: [IdentifiedVolume]?, uuid: String) -> IdentifiedVolume? {
        guard UUID(uuidString: uuid) != nil, let all = all else { return nil }
        let matches = all.filter { $0.identity.uuid == uuid.lowercased() }
        guard matches.count == 1, let match = matches.first, match.identity.registryID != 0,
              match.volume.id == match.identity.uuid, match.volume.safe else { return nil }
        return match
    }
    public static func perform(uuid: String, operation: DiskChange, expected: MediaIdentity? = nil,
                               snapshot: () -> [IdentifiedVolume]?,
                               apply: (MediaIdentity, DiskChange) -> Bool?) -> DiskChangeResult {
        guard let before = unique(snapshot(), uuid: uuid),
              expected.map({ $0 == before.identity }) ?? true,
              (before.volume.mountPath != nil) == (operation == .unmount),
              let rechecked = unique(snapshot(), uuid: uuid), rechecked == before else { return .skipped }
        // nil means no callback/deadline; false is a reported refusal. Neither proves post-state.
        guard apply(before.identity, operation) == true else { return .unknown }
        guard let after = unique(snapshot(), uuid: uuid), after.identity == before.identity,
              (after.volume.mountPath != nil) == (operation == .mount) else { return .unknown }
        return .verified(before.identity)
    }
}

// A ticket is valid only for the current awake phase. The lock protects the tiny
// native dispatch, not completion of disk arbitration, which may take seconds.
public final class DiskWakeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var systemAsleep = false
    private var displayAsleep = false
    private var requireDisplayAwake = false
    public init() {}
    public func setDisplayPolicy(_ enabled: Bool) {
        lock.lock(); defer { lock.unlock() }
        if requireDisplayAwake != enabled { requireDisplayAwake = enabled; generation &+= 1 }
    }
    public func systemSleep(_ sleeping: Bool) {
        lock.lock(); defer { lock.unlock() }
        if systemAsleep != sleeping { systemAsleep = sleeping; generation &+= 1 }
    }
    public func displaySleep(_ sleeping: Bool) {
        lock.lock(); defer { lock.unlock() }
        if displayAsleep != sleeping {
            displayAsleep = sleeping
            if requireDisplayAwake { generation &+= 1 }
        }
    }
    public func invalidate() {
        lock.lock(); defer { lock.unlock() }; generation &+= 1
    }
    private var awake: Bool { !systemAsleep && (!requireDisplayAwake || !displayAsleep) }
    public func ticket() -> UInt64? {
        lock.lock(); defer { lock.unlock() }; return awake ? generation : nil
    }
    @discardableResult public func dispatchIfCurrent(_ ticket: UInt64, _ dispatch: () -> Void) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard awake, ticket == generation else { return false }
        dispatch()
        return true
    }
}
