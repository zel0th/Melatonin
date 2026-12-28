import AppKit
import SwiftUI
import WakeCore
import ServiceManagement
import UserNotifications
import IOKit
import Darwin
import UniformTypeIdentifiers

struct HotKey: Codable, Equatable { var keyCode: UInt32; var modifiers: UInt32; var label: String }
enum ShortcutAction: String, CaseIterable, Identifiable {
    case toggle, start, end, display, displayOff, pause, unmount, mount
    var id: String { rawValue }
}

@MainActor final class Model: ObservableObject {
    @Published var session: Session?
    @Published var now = Date()
    @Published var duration = 0.0 { didSet { persist() } }
    @Published var keepDisplay = false { didSet { persist() } }
    @Published var lowBattery = 15.0 { didSet { persist() } }
    @Published var stopOnBattery = false { didSet { persist() } }
    @Published var endOnSleep = true { didSet { persist() } }
    @Published var pauseTriggers = false { didSet { persist() } }
    @Published var allowNotifications = false { didSet { persist() } }
    @Published var launchAtLogin = false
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
    let disks = DiskController()
    private let assertions = PowerAssertions()
    private let observer = SleepObserver()
    private let keys = GlobalHotKeys()
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var lastRuleCheck = Date.distantPast
    private var lastAlive = Date.distantPast
    private var suppressUntilClear = Set<UUID>()
    private var aliveInFlight = false
    private var sleeping = false
    private var loaded = false
    init() {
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
        loaded = true
        keys.onAction = { [weak self] id in Task { @MainActor in self?.perform(id) } }
        registerHotKeys()
        observer.willSleep = { [weak self] finish in
            DispatchQueue.main.async {
                guard let self = self else { finish(); return }
                self.sleeping = true
                if self.endOnSleep && self.session?.origin == .manual { self.end(suppress: false) }
                self.disks.unmountSelected(whenSleeping:true,finish:finish)
            }
        }
        let nc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.sleeping = false; self?.disks.scheduleRemount(); self?.tick() }
        })
        observers.append(nc.addObserver(forName:NSWorkspace.screensDidSleepNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in if self?.disks.onDisplaySleep == true { self?.disks.unmountSelected(whenSleeping:true) } }
        })
        observers.append(nc.addObserver(forName:NSWorkspace.screensDidWakeNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in if self?.disks.onDisplaySleep == true { self?.disks.scheduleRemount() } }
        })
        for event in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(nc.addObserver(forName:event,object:nil,queue:.main) { [weak self] _ in Task { @MainActor in self?.disks.refresh() } })
        }
        timer = Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        timer?.tolerance = 0.2
        disks.refresh()
    }
    private static func decode<T:Decodable>(_ type:T.Type,_ data:Data?) -> T? {
        guard let data=data else {return nil}; return try? JSONDecoder().decode(type,from:data)
    }
    private func persist() {
        guard loaded else { return }
        let d=UserDefaults.standard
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
        let content = UNMutableNotificationContent(); content.title="WakeGlass"; content.body=L(key)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:UUID().uuidString,content:content,trigger:nil))
    }
    func start(minutes:Double?=nil, origin:Session.Origin = .manual, display:Bool?=nil) {
        if session != nil { end(suppress:false) }
        let isDisplay=display ?? keepDisplay, mins=minutes ?? duration
        guard assertions.start(display:isDisplay) else { issue="assertion.error"; return }
        let date=Date(); session=Session(started:date,end:mins>0 ? date.addingTimeInterval(mins*60) : nil,origin:origin,keepDisplay:isDisplay)
        issue=""; notify("notice.start")
    }
    func end(suppress:Bool=true) {
        if suppress { suppressUntilClear.formUnion(matching().map(\.id)) }
        if let active=session { history.append(SessionRecord(active,at:Date())); history=Array(history.suffix(300)); notify("notice.end") }
        session=nil; assertions.stop()
    }
    func toggle() { if session == nil { start() } else { end() } }
    func setDisplay(_ keep:Bool) {
        guard var s=session else { return }
        if assertions.start(display:keep) { s.keepDisplay=keep; session=s }
        else { end(); issue="assertion.error" }
    }
    func setTimer(_ minutes:Double) { guard var s=session else { start(minutes:minutes); return }; s.end=minutes>0 ? Date().addingTimeInterval(minutes*60) : nil; session=s }
    func addTime(_ minutes:Double) { guard var s=session else {return}; s.extend(by:minutes*60,at:Date()); session=s; tick() }
    func turnDisplayOff() {
        if session?.keepDisplay == true { setDisplay(false) }
        let p=Process(); p.executableURL=URL(fileURLWithPath:"/usr/bin/pmset");p.arguments=["displaysleepnow"];p.standardOutput=FileHandle.nullDevice;p.standardError=FileHandle.nullDevice
        do {try p.run()} catch {issue="display.error"}
    }
    private func matching() -> [Trigger] {
        let ws=NSWorkspace.shared
        let power=powerState()
        let e=WakeCore.Environment(apps:Set(ws.runningApplications.compactMap(\.bundleIdentifier)),frontmost:ws.frontmostApplication?.bundleIdentifier,
            onAC:power.0,displayCount:NSScreen.screens.count,volumes:Set(disks.volumes.map(\.id)),
            idleSeconds:CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:.init(rawValue:UInt32.max) ?? .null),
            hour:Calendar.current.component(.hour,from:Date()))
        return triggers.filter{$0.matches(e)}
    }
    func tick() {
        now=Date()
        if session?.expired(at:now)==true {end()}
        guard !sleeping else {return}
        if now.timeIntervalSince(lastRuleCheck)>=5 {
            lastRuleCheck=now
            let (onAC, battery)=powerState()
            let powerBlocked=(onAC==false && (stopOnBattery || (battery.map{Double($0)<=lowBattery} ?? false)))
            if session != nil && powerBlocked {end(suppress:false);issue="battery.stop"}
            let matches=matching()
            suppressUntilClear.formIntersection(Set(matches.map(\.id)))
            let active=matches.filter{!suppressUntilClear.contains($0.id)}
            if pauseTriggers || powerBlocked || active.isEmpty {
                if session?.origin == .trigger {end(suppress:false)}
            } else if session == nil {start(minutes:0,origin:.trigger,display:active.contains{$0.keepDisplay})}
            else if session?.origin == .trigger { let d=active.contains{$0.keepDisplay}; if d != session?.keepDisplay {setDisplay(d)} }
        }
        if session != nil, aliveEnabled, !alivePath.isEmpty, !aliveInFlight, !disks.busy, now.timeIntervalSince(lastAlive)>=max(30,aliveInterval) {
            lastAlive=now; aliveInFlight=true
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
    func chooseApp(for id:UUID) {
        let panel=NSOpenPanel();panel.canChooseDirectories=false;panel.allowsMultipleSelection=false
        panel.directoryURL=URL(fileURLWithPath:"/Applications");panel.allowedContentTypes=[.application]
        if panel.runModal() == .OK,let url=panel.url,let bundle=Bundle(url:url)?.bundleIdentifier,let index=triggers.firstIndex(where:{$0.id==id}) {triggers[index].value=bundle}
    }
    private func registerHotKeys() {
        guard loaded else {return};issue=keys.replace(hotkeys) ? "" : "hotkey.error"
    }
    func perform(_ action:ShortcutAction) {
        switch action {
        case .toggle:toggle();case .start:start();case .end:end()
        case .display:if let v=session?.keepDisplay{setDisplay(!v)}
        case .displayOff:turnDisplayOff();case .pause:pauseTriggers.toggle()
        case .unmount:disks.unmountSelected();case .mount:disks.mountPending()
        }
    }
}
