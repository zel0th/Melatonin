import AppKit
import SwiftUI
import MelatoninCore
import MelatoninDisks
import ServiceManagement
import UserNotifications
import IOKit
import Darwin
import UniformTypeIdentifiers

struct LiveAppTarget: Identifiable {
    let identity: AppProcessIdentity
    let application: NSRunningApplication
    let name: String
    var id: AppProcessIdentity { identity }
}

struct HotKey: Codable, Equatable { var keyCode: UInt32; var modifiers: UInt32; var label: String }
enum ShortcutAction: String, CaseIterable, Identifiable {
    case toggle, start, end, display, displayOff, pause, unmount, mount
    var id: String { rawValue }
}

@MainActor final class Model: ObservableObject {
    @Published var session: Session?
    @Published private(set) var appSessionName: String?
    private var appSessionTarget: LiveAppTarget?
    private let isScreenshotFixture: Bool
    @Published var now = Date()
    private var menuVisible = false
    @Published var duration = 0.0 { didSet { persist() } }
    @Published var keepDisplay = false { didSet { persist() } }
    @Published var lowBattery = 15.0 { didSet { persist() } }
    @Published var stopOnBattery = false { didSet { persist() } }
    @Published var endOnSleep = true { didSet { persist() } }
    @Published var pauseTriggers = false { didSet { persist() } }
    @Published var allowNotifications = false { didSet { persist() } }
    @Published var launchAtLogin = false
    @Published var startOnLaunch = false { didSet { persist() } }
    @Published var startOnWake = false { didSet { persist() } }
    @Published var allowLinks = false { didSet { if !allowLinks {signals.clear()};persist() } }
    @Published var allowLinkStart = false { didSet {persist()} }
    private var signals=SignalStore()
    @Published var endOnUserSwitch = false { didSet { persist() } }
    @Published var pauseLowPower = true { didSet { persist() } }
    @Published var thermalGuard = true { didSet { persist() } }
    @Published var pauseUntil: Date? { didSet { persist() } }
    @Published var dimInactiveIcon = false { didSet { persist() } }
    @Published var shortTime = false { didSet { persist() } }
    private var activeTriggerID: UUID?
    @Published var showTime = true { didSet { persist() } }
    @Published var icon = "moon.zzz" { didSet { persist() } }
    @Published var alivePath = "" { didSet { persist() } }
    @Published var aliveInterval = 60.0 { didSet { persist() } }
    @Published var aliveEnabled = false { didSet { persist() } }
    @Published var aliveIssue = false
    @Published var issue = ""
    @Published var triggers: [Trigger] = [] { didSet { persist() } }
    @Published var history: [SessionRecord] = [] { didSet { persist() } }
    @Published var hotkeys: [String:HotKey] = [:] { didSet { persist(); registerHotKeys() } }
    let disks:DiskController
    private let assertions = PowerAssertions()
    private lazy var observer = SleepObserver()
    private lazy var keys = GlobalHotKeys()
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var lastRuleCheck = Date.distantPast
    private var lastAlive = Date.distantPast
    private var suppressUntilClear = Set<UUID>()
    private var aliveInFlight = false
    private var sleeping = false
    private var loaded = false
    init(screenshotFixture:Bool = false) {
        isScreenshotFixture=screenshotFixture
        disks=DiskController(screenshotFixture:screenshotFixture)
        // Documentation rendering uses in-memory examples only, no global hooks or power assertions.
        if screenshotFixture { return }
        let d = UserDefaults.standard
        duration = d.double(forKey:"duration"); keepDisplay = d.bool(forKey:"display")
        lowBattery = d.object(forKey:"lowBattery") as? Double ?? 15
        stopOnBattery = d.bool(forKey:"stopOnBattery"); endOnSleep = d.object(forKey:"endOnSleep") as? Bool ?? true
        pauseTriggers = d.bool(forKey:"pauseTriggers"); allowNotifications = d.bool(forKey:"notifications")
        showTime = d.object(forKey:"showTime") as? Bool ?? true; icon = d.string(forKey:"icon") ?? "moon.zzz"
        alivePath = d.string(forKey:"alivePath") ?? ""; aliveInterval = d.object(forKey:"aliveInterval") as? Double ?? 60
        aliveEnabled = d.bool(forKey:"aliveEnabled")
        triggers = Self.decode([Trigger].self, d.data(forKey:"triggers")) ?? []
        history = Self.decode([SessionRecord].self, d.data(forKey:"history")) ?? []
        hotkeys = Self.decode([String:HotKey].self, d.data(forKey:"hotkeys")) ?? [:]
        launchAtLogin = SMAppService.mainApp.status == .enabled
        startOnLaunch = d.bool(forKey:"startOnLaunch"); startOnWake = d.bool(forKey:"startOnWake")
        allowLinks=d.bool(forKey:"allowLinks");allowLinkStart=d.bool(forKey:"allowLinkStart")
        endOnUserSwitch = d.bool(forKey:"endOnUserSwitch")
        pauseLowPower = d.object(forKey:"pauseLowPower") as? Bool ?? true
        thermalGuard = d.object(forKey:"thermalGuard") as? Bool ?? true
        pauseUntil = d.object(forKey:"pauseUntil") as? Date
        dimInactiveIcon = d.bool(forKey:"dimInactiveIcon"); shortTime = d.bool(forKey:"shortTime")
        loaded = true
        keys.onAction = { [weak self] id in Task { @MainActor in self?.perform(id) } }
        registerHotKeys()
        observer.willSleep = { [weak self] finish in
            DispatchQueue.main.async {
                guard let self = self else { finish(); return }
                self.sleeping = true
                if self.endOnSleep && self.session?.origin != .trigger { self.end(suppress: false) }
                self.disks.systemWillSleep(finish:finish)
            }
        }
        let nc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                self.sleeping = false; self.disks.systemDidWake()
                if self.startOnWake && self.session == nil { self.start(origin: .launchWake) }
                self.tick()
            }
        })
        observers.append(nc.addObserver(forName:NSWorkspace.screensDidSleepNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.disks.displayDidSleep() }
        })
        observers.append(nc.addObserver(forName:NSWorkspace.screensDidWakeNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.disks.displayDidWake() }
        })
        observers.append(nc.addObserver(forName:NSWorkspace.sessionDidResignActiveNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in if self?.endOnUserSwitch == true, self?.session?.origin != .trigger { self?.end(suppress:false) } }
        })
        for event in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(nc.addObserver(forName:event,object:nil,queue:.main) { [weak self] _ in Task { @MainActor in self?.disks.refresh() } })
        }
        timer = Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        timer?.tolerance = 0.2
        disks.refresh()
        if startOnLaunch { DispatchQueue.main.async { [weak self] in if self?.session == nil { self?.start(origin:.launchWake) } } }
    }
    private static func decode<T:Decodable>(_ type:T.Type,_ data:Data?) -> T? {
        guard let data=data else {return nil}; return try? JSONDecoder().decode(type,from:data)
    }
    private func persist() {
        guard loaded else { return }
        let d=UserDefaults.standard
        d.set(allowLinks,forKey:"allowLinks");d.set(allowLinkStart,forKey:"allowLinkStart");d.set(startOnLaunch,forKey:"startOnLaunch"); d.set(startOnWake,forKey:"startOnWake"); d.set(endOnUserSwitch,forKey:"endOnUserSwitch"); d.set(pauseLowPower,forKey:"pauseLowPower"); d.set(thermalGuard,forKey:"thermalGuard"); d.set(pauseUntil,forKey:"pauseUntil"); d.set(dimInactiveIcon,forKey:"dimInactiveIcon"); d.set(shortTime,forKey:"shortTime")
        d.set(duration,forKey:"duration"); d.set(keepDisplay,forKey:"display"); d.set(lowBattery,forKey:"lowBattery"); d.set(stopOnBattery,forKey:"stopOnBattery")
        d.set(endOnSleep,forKey:"endOnSleep"); d.set(pauseTriggers,forKey:"pauseTriggers"); d.set(allowNotifications,forKey:"notifications")
        d.set(showTime,forKey:"showTime"); d.set(icon,forKey:"icon"); d.set(alivePath,forKey:"alivePath");d.set(aliveInterval,forKey:"aliveInterval")
        d.set(aliveEnabled,forKey:"aliveEnabled")
        d.set(try? JSONEncoder().encode(triggers),forKey:"triggers"); d.set(try? JSONEncoder().encode(history),forKey:"history");d.set(try? JSONEncoder().encode(hotkeys),forKey:"hotkeys")
    }
    func login(_ enabled:Bool) {
        do { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { issue = "login.error" }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
    func notifications(_ enabled:Bool) {
        allowNotifications = enabled
        if enabled { UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound]) { _,_ in } }
    }
    private func notify(_ key:String) {
        guard allowNotifications else { return }
        let content = UNMutableNotificationContent(); content.title="Melatonin"; content.body=L(key)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:UUID().uuidString,content:content,trigger:nil))
    }
    private func liveIdentity(_ app: NSRunningApplication) -> AppProcessIdentity? {
        guard !app.isTerminated, let bundle=app.bundleIdentifier, let launched=app.launchDate else { return nil }
        let value=AppProcessIdentity(bundleID:bundle,pid:app.processIdentifier,launchDate:launched)
        return value.valid ? value:nil
    }
    func runningAppTargets() -> [LiveAppTarget] {
        guard !isScreenshotFixture else {return []}
        let targets=NSWorkspace.shared.runningApplications.compactMap { app -> LiveAppTarget? in
            guard app.activationPolicy == .regular, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  let identity=liveIdentity(app) else {return nil}
            return LiveAppTarget(identity:identity,application:app,name:app.localizedName ?? identity.bundleID)
        }
        let counts=Dictionary(grouping:targets,by:\.name).mapValues { $0.count }
        return targets.map { target in
            counts[target.name,default:0] > 1 ? LiveAppTarget(identity:target.identity,application:target.application,name:"\(target.name) (\(target.identity.pid))"):target
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private func isTargetRunning(_ target:LiveAppTarget) -> Bool {
        guard !isScreenshotFixture, !target.application.isTerminated else{return false}
        // Apple recommends NSRunningApplication identity equality over PID.
        // Match both that object and the exact launch identity.
        let current=NSWorkspace.shared.runningApplications.filter { $0.isEqual(target.application) }.compactMap { liveIdentity($0) }
        return target.identity.isRunning(in:current)
    }
    #if MELATONIN_SCREENSHOTS
    func setFixtureAppSessionName(_ name:String?) {
        guard isScreenshotFixture else{return}
        appSessionName=name
    }
    #endif
    func startUntilApp(_ app:LiveAppTarget) {
        start(minutes:0,origin:.appOrDownload,app:app)
    }
    func start(minutes:Double?=nil, origin:Session.Origin = .manual, display:Bool?=nil, triggerID:UUID?=nil, app:LiveAppTarget?=nil) {
        if let app, !isTargetRunning(app) { issue="app.not.running"; return }
        if let stop=guardReason() { issue=stop; return }
        if session != nil { end(suppress:false) }
        let isDisplay=display ?? keepDisplay, mins=minutes ?? duration
        guard assertions.start(display:isDisplay) else { issue="assertion.error"; return }
        let date=Date(); now=date; session=Session(started:date,end:mins>0 ? date.addingTimeInterval(mins*60) : nil,origin:origin,keepDisplay:isDisplay)
        appSessionTarget=app;appSessionName=app?.name
        activeTriggerID=triggerID; issue=""; notify("notice.start")
    }
    func end(suppress:Bool=true) {
        if suppress, let id=activeTriggerID { suppressUntilClear.insert(id) }
        activeTriggerID=nil; appSessionTarget=nil; appSessionName=nil
        if let active=session { history.append(SessionRecord(active,at:Date())); history=Array(history.suffix(300)); notify("notice.end") }
        session=nil; assertions.stop()
    }
    func toggle() { if session == nil { start() } else { end() } }
    func setDisplay(_ keep:Bool) {
        guard var s=session else { return }
        if assertions.start(display:keep) { s.keepDisplay=keep; session=s }
        else { end(); issue="assertion.error" }
    }
    func setTimer(_ minutes:Double) { guard var s=session else { start(minutes:minutes); return }; let date=Date();s.end=minutes>0 ? date.addingTimeInterval(minutes*60) : nil; now=date;session=s }
    func addTime(_ minutes:Double) { guard var s=session else {return}; s.extend(by:minutes*60,at:Date()); session=s; tick() }
    func turnDisplayOff() {
        if session?.keepDisplay == true { setDisplay(false) }
        let p=Process(); p.executableURL=URL(fileURLWithPath:"/usr/bin/pmset");p.arguments=["displaysleepnow"];p.standardOutput=FileHandle.nullDevice;p.standardError=FileHandle.nullDevice
        do {try p.run()} catch {issue="display.error"}
    }
    private func matching(at date:Date) -> [Trigger] {
        let ws=NSWorkspace.shared
        let power=powerState()
        let e=MelatoninCore.Environment(apps:Set(ws.runningApplications.compactMap(\.bundleIdentifier)),frontmost:ws.frontmostApplication?.bundleIdentifier,
            onAC:power.0,displayCount:NSScreen.screens.count,volumes:Set(disks.volumes.map(\.id)),
            idleSeconds:CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:.init(rawValue:UInt32.max) ?? .null),
            hour:Calendar.current.component(.hour,from:date),signals:signals.active(at:date))
        return triggers.filter{$0.matches(e)}
    }
    private func guardReason() -> String? {
        let (onAC,battery)=powerState()
        if onAC==false && (stopOnBattery || (battery.map{Double($0)<=lowBattery} ?? false)) { return "battery.stop" }
        if pauseLowPower && ProcessInfo.processInfo.isLowPowerModeEnabled { return "power.low" }
        let thermal=ProcessInfo.processInfo.thermalState
        if thermal == .critical || (thermalGuard && thermal == .serious) { return "power.heat" }
        return nil
    }
    func pause(forMinutes minutes:Double?) { pauseTriggers=true; pauseUntil=minutes.map{Date().addingTimeInterval(max(1,$0)*60)} }
    func resumeTriggers() {pauseTriggers=false;pauseUntil=nil}
    func setMenuVisible(_ visible:Bool) {
        guard !isScreenshotFixture,menuVisible != visible else{return}
        menuVisible=visible
        if visible {now=Date()}
    }
    func tick() {
        let timestamp=Date()
        // A closed idle menu has no running clock to redraw. Internal time
        // always uses the fresh timestamp even if the published UI clock is
        // unchanged. Existing 1s expiry/lifetime and 5s safety cadence remain.
        if TickWork.publishesClock(menuVisible:menuVisible,showTime:showTime,shortTime:shortTime,session:session,previous:now,current:timestamp) {now=timestamp}
        if let until=pauseUntil, timestamp>=until { resumeTriggers() }
        if session?.expired(at:timestamp)==true {end()}
        guard !sleeping else {return}
        if let target=appSessionTarget, !isTargetRunning(target) {end()}
        if timestamp.timeIntervalSince(lastRuleCheck)>=5 {
            lastRuleCheck=timestamp
            let hasRules=TickWork.needsRuleEnvironment(triggers)
            let reason=TickWork.needsPowerCheck(session:session,hasEnabledRules:hasRules) ? guardReason():nil
            let powerBlocked=reason != nil
            if session != nil, let reason=reason {end(suppress:false);issue=reason}
            // Environment collection enumerates apps/displays and reads power
            // and input idle state. Disabled/empty rules cannot match.
            // Intersect below even with [] so old suppression is still cleared.
            let matches=hasRules ? matching(at:timestamp):[]
            suppressUntilClear.formIntersection(Set(matches.map(\.id)))
            let active=matches.filter{!suppressUntilClear.contains($0.id)}
            if pauseTriggers || powerBlocked || active.isEmpty {
                if session?.origin == .trigger {end(suppress:false)}
            } else if let chosen=active.first {
                if session == nil || (session?.origin == .trigger && activeTriggerID != chosen.id) {start(minutes:0,origin:.trigger,display:chosen.keepDisplay,triggerID:chosen.id)}
                else if session?.origin == .trigger, chosen.keepDisplay != session?.keepDisplay {setDisplay(chosen.keepDisplay)}
            }
        }
        if session != nil, aliveEnabled, !alivePath.isEmpty, !aliveInFlight, !disks.busy, timestamp.timeIntervalSince(lastAlive)>=max(30,aliveInterval) {
            lastAlive=timestamp; aliveInFlight=true
            let path=alivePath
            DispatchQueue.global(qos:.utility).async { [weak self] in
                // Open a selected ordinary file read-only, without following a symlink.
                let fd=open(path,O_RDONLY|O_NOFOLLOW|O_NONBLOCK)
                var failed=true
                if fd>=0 {
                    var st=stat()
                    if fstat(fd,&st)==0 && (st.st_mode&S_IFMT)==S_IFREG {
                        _=fcntl(fd,F_NOCACHE,1)
                        var byte:UInt8=0; failed=read(fd,&byte,1)<0
                    }
                    close(fd)
                }
                DispatchQueue.main.async { self?.aliveIssue=failed;self?.aliveInFlight=false }
            }
        }
    }
    func chooseAliveFile() {
        let panel=NSOpenPanel();panel.canChooseDirectories=false;panel.allowsMultipleSelection=false
        if panel.runModal() == .OK,let url=panel.url {alivePath=url.path}
    }
    func chooseApp(for id:UUID, conditionID:UUID?=nil) {
        let panel=NSOpenPanel();panel.canChooseDirectories=false;panel.allowsMultipleSelection=false
        panel.directoryURL=URL(fileURLWithPath:"/Applications");panel.allowedContentTypes=[.application]
        if panel.runModal() == .OK,let url=panel.url,let bundle=Bundle(url:url)?.bundleIdentifier,let index=triggers.firstIndex(where:{$0.id==id}) {
            if let conditionID,let j=triggers[index].additionalConditions.firstIndex(where:{$0.id==conditionID}){triggers[index].additionalConditions[j].value=bundle}
            else if conditionID==nil {triggers[index].value=bundle}
        }
    }
    func handleAutomation(_ url:URL) {
        guard allowLinks,let command=AutomationCommand.parse(url) else{return}
        switch command {
        case .start(let minutes):guard allowLinkStart else{return};start(minutes:Double(minutes),origin:.script)
        case .end:end()
        case .pause(let minutes):pause(forMinutes:minutes.map(Double.init))
        case .resume:resumeTriggers()
        case .signal(let name,let ttl):
            let configured=triggers.reduce(into:Set<String>()){$0.formUnion($1.configuredSignals)}
            guard signals.receive(name:name,ttl:ttl,allowed:configured,at:Date()) else{return}
        }
        lastRuleCheck=Date.distantPast;tick()
    }
    func registerHotKeys() {
        guard loaded else {return}
        var enabled=hotkeys
        if !disks.moduleEnabled { enabled.removeValue(forKey:ShortcutAction.unmount.rawValue);enabled.removeValue(forKey:ShortcutAction.mount.rawValue) }
        issue=keys.replace(enabled) ? "" : "hotkey.error"
    }
    func perform(_ action:ShortcutAction) {
        switch action {
        case .toggle:toggle();case .start:start();case .end:end()
        case .display:if let v=session?.keepDisplay{setDisplay(!v)}
        case .displayOff:turnDisplayOff();case .pause:if pauseTriggers {resumeTriggers()} else {pause(forMinutes:nil)}
        case .unmount:disks.unmountSelected();case .mount:disks.mountPending()
        }
    }
}
