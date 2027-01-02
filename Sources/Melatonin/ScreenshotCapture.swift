#if MELATONIN_SCREENSHOTS
import AppKit
import SwiftUI
import MelatoninCore
import Darwin

// Compiled only for README captures. No real sessions, automation, drives, or user data.
@main @MainActor struct ScreenshotMain {
    static func main() {
        let app=NSApplication.shared
        let delegate=ScreenshotDelegate()
        app.delegate=delegate
        app.setActivationPolicy(.regular)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
@MainActor final class ScreenshotDelegate:NSObject,NSApplicationDelegate {
    private var window:NSWindow?
    func applicationDidFinishLaunching(_ notification:Notification) {
        Task { @MainActor in
            do {
                if let path=ProcessInfo.processInfo.environment["MELATONIN_LIFETIME_FIXTURE_APP"],
                   let dir=ProcessInfo.processInfo.environment["MELATONIN_LIFETIME_FIXTURE_DIR"] {
                    try await verifyAppLifetime(appURL:URL(fileURLWithPath:path),directory:URL(fileURLWithPath:dir,isDirectory:true))
                    print("Native app-lifetime fixture complete.")
                } else {
                    try await captureAll()
                    print("Native documentation captures complete.")
                }
                fflush(stdout); exit(0)
            }
            catch { fputs("Capture failed: \(error)\n",stderr); exit(1) }
        }
    }
    // This path is compiled into the documentation fixture binary only. It
    // exercises the production Model and real macOS awake assertion on a
    // disposable hosted test app, never any app or disk belonging to the owner.
    enum LifetimeError: Error { case timeout(String), invalid(String), pmsetFailed }
    private func waitFor(_ description:String, _ predicate:() throws -> Bool) async throws {
        for _ in 0..<75 {
            if try predicate() { return }
            try await Task.sleep(nanoseconds:200_000_000)
        }
        throw LifetimeError.timeout(description)
    }
    private func ownsAwakeAssertion() throws -> Bool {
        let process=Process(), output=Pipe()
        process.executableURL=URL(fileURLWithPath:"/usr/bin/pmset")
        process.arguments=["-g","assertions"]
        process.standardOutput=output
        process.standardError=FileHandle.nullDevice
        try process.run()
        let data=output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus==0 else {throw LifetimeError.pmsetFailed}
        let pid=ProcessInfo.processInfo.processIdentifier
        return String(decoding:data,as:UTF8.self).split(separator:"\n").contains {
            $0.contains("pid \(pid)(") && $0.contains("Melatonin active session")
        }
    }
    private func verifyAppLifetime(appURL:URL,directory:URL) async throws {
        guard Bundle.main.bundleIdentifier == "com.zel0th.Melatonin.LifetimeHarness",
              Bundle(url:appURL)?.bundleIdentifier == "com.zel0th.Melatonin.DisposableTestApp" else {throw LifetimeError.invalid("fixture bundle IDs")}
        let model=Model()
        guard !model.disks.moduleEnabled, !model.disks.automatic,
              !model.startOnLaunch, !model.startOnWake, model.triggers.isEmpty,
              model.hotkeys.isEmpty, !model.aliveEnabled, !model.allowNotifications else {throw LifetimeError.invalid("fixture isolation")}
        model.pauseTriggers=true
        defer {model.end(suppress:false)}
        let configuration=NSWorkspace.OpenConfiguration()
        configuration.activates=false
        configuration.createsNewApplicationInstance=true
        configuration.addsToRecentItems=false
        configuration.promptsUserIfNeeded=false
        configuration.allowsRunningApplicationSubstitution=false
        configuration.environment=["MELATONIN_DISPOSABLE_DIR":directory.path]
        let helper=try await NSWorkspace.shared.openApplication(at:appURL,configuration:configuration)
        defer {if !helper.isTerminated {_ = helper.terminate()}}
        let fm=FileManager.default
        try await waitFor("helper open window and regular app identity") {
            fm.fileExists(atPath:directory.appendingPathComponent("ready").path) &&
            model.runningAppTargets().contains { $0.application.isEqual(helper) }
        }
        guard let target=model.runningAppTargets().first(where:{$0.application.isEqual(helper)}) else {
            throw LifetimeError.invalid("helper launch not in menu")
        }
        model.startUntilApp(target)
        guard model.session?.origin == .appOrDownload, model.appSessionName == target.name else {
            throw LifetimeError.invalid("app lifetime start: \(model.issue)")
        }
        try await waitFor("own system assertion active") {try ownsAwakeAssertion()}
        try Data().write(to:directory.appendingPathComponent("close"),options:.atomic)
        try await waitFor("helper window closed without quitting") {fm.fileExists(atPath:directory.appendingPathComponent("closed").path)}
        for _ in 0..<6 {
            try await Task.sleep(nanoseconds:250_000_000)
            guard !helper.isTerminated, model.session?.origin == .appOrDownload,
                  try ownsAwakeAssertion() else {throw LifetimeError.invalid("closing a window prematurely ended the session")}
        }
        print("PASS closing a disposable app window retains the selected session and owned assertion")
        try Data().write(to:directory.appendingPathComponent("quit"),options:.atomic)
        try await waitFor("selected app quit; model session and owned assertion released") {
            guard helper.isTerminated, model.session == nil, model.appSessionName == nil else{return false}
            return try !ownsAwakeAssertion()
        }
        print("PASS quitting the exact selected regular app releases Melatonin's own awake assertion")
    }
    private func captureAll() async throws {
        guard let output=ProcessInfo.processInfo.environment["MELATONIN_SCREENSHOT_DIR"] else { throw CaptureError.missingDirectory }
        let dir=URL(fileURLWithPath:output,isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let model=Model(screenshotFixture:true)
        let now=Date()
        model.now=now
        model.session=Session(started:now.addingTimeInterval(-15*60),end:now.addingTimeInterval(75*60),origin:.manual,keepDisplay:true)
        model.keepDisplay=true
        model.duration=60
        let calendar=Calendar.current
        let start=calendar.startOfDay(for:now)
        for day in 1...25 where day % 5 != 0 {
            let time=calendar.date(byAdding:.day,value:-day,to:start)!.addingTimeInterval(Double((day%5+9)*3600))
            let session=Session(started:time,end:nil,origin:day%3==0 ? .trigger:.manual,keepDisplay:false)
            model.history.append(SessionRecord(session,at:time.addingTimeInterval(Double((day%6+1)*1800))))
        }
        try await shot(Panel(model:model).environmentObject(model.disks), name:"menu", size:NSSize(width:310,height:440),title:"Melatonin",directory:dir, menu:true)
        let priorSession=model.session
        model.session=Session(started:now.addingTimeInterval(-15*60),end:nil,origin:.appOrDownload,keepDisplay:true)
        model.setFixtureAppSessionName("Example Editor")
        try await shot(Panel(model:model).environmentObject(model.disks), name:"menu-app-session", size:NSSize(width:310,height:440),title:"Melatonin",directory:dir, menu:true)
        model.setFixtureAppSessionName(nil)
        model.session=priorSession
        try await verifyMenuExpansion(model:model,directory:dir)
        try await shot(SettingsScreen(model:model,initialSection:.session).environmentObject(model.disks).background(SettingsWindowBridge()),name:"settings",size:NSSize(width:1000,height:760),title:L("settings"),directory:dir)
        model.disks.enableModule(true)
        model.disks.setFixtureMountedObservations([
            MountedVolumeObservation(mountPath:"/Volumes/Example NAS",name:"Example NAS",local:false,internalVolume:nil,removable:false,ejectable:false)!,
            MountedVolumeObservation(mountPath:"/Volumes/Example USB",name:"Example USB",local:true,internalVolume:false,removable:true,ejectable:true)!
        ])
        guard model.disks.displayOnlyVolumes.count == 2, model.disks.volumes.isEmpty else {throw CaptureError.menuGeometry("display-only observation fixture")}
        let inventoryDisclosure=PanelDisclosure();inventoryDisclosure.disks=true
        try await shot(Panel(model:model,disclosure:inventoryDisclosure).environmentObject(model.disks), name:"menu-disk-inventory",size:NSSize(width:310,height:440),title:"Melatonin",directory:dir,menu:true)
        try await shot(SettingsScreen(model:model,initialSection:.disks).environmentObject(model.disks).background(SettingsWindowBridge()),name:"disk-inventory-settings",size:NSSize(width:1000,height:760),title:L("settings"),directory:dir)
        model.disks.setFixtureMountedObservations([])
        let exampleUSB=Volume(id:"12345678-1234-1234-1234-123456789abc",name:"Example USB",mountPath:"/Volumes/Example USB",external:true,physical:true,local:true,protected:false)
        let exampleNAS=NetworkMountRecord(policyID:"network:"+String(repeating:"a",count:64),mountPath:"/Volumes/Example NAS",fileSystem:"smbfs",owner:501,fsid0:1,fsid1:2)!
        model.disks.setFixtureLocalVolumes([exampleUSB])
        model.disks.setFixtureNetworkVolumes([exampleNAS])
        model.disks.setPolicy(.systemSleep,for:exampleUSB.id)
        model.disks.setPolicy(.displaySleep,for:exampleNAS.id)
        guard model.disks.shouldShowSeparateIcon,model.disks.policy(exampleUSB.id) == .systemSleep,model.disks.policy(exampleNAS.id) == .displaySleep else {throw CaptureError.menuGeometry("volume policy fixture")}
        try await shot(VStack(alignment:.leading,spacing:10){DiskStatusMenu(disks:model.disks)}.padding(14),name:"disk-status-menu",size:NSSize(width:310,height:260),title:"Melatonin",directory:dir,menu:true)
        try await shot(SettingsScreen(model:model,initialSection:.disks).environmentObject(model.disks).background(SettingsWindowBridge()),name:"disk-policies-settings",size:NSSize(width:1000,height:760),title:L("settings"),directory:dir)
        try await verifyDiskStatusPresentation(model:model,directory:dir)
        // A long synthetic volume identity must not vie for space with
        // policy and eject controls. Exercise actual settings at minimum size
        // and a wider window on both system appearances; no disk action.
        let longName=String(repeating:"Архив данных · Example archive 📚 ",count:5)+"Финал"
        let longUSB=Volume(id:"abcdef12-3456-7890-abcd-ef1234567890",name:longName,mountPath:"/Volumes/Fixture USB",external:true,physical:true,local:true,protected:false)
        let longNAS=NetworkMountRecord(policyID:"network:"+String(repeating:"d",count:64),mountPath:"/Volumes/"+longName,fileSystem:"smbfs",owner:501,fsid0:5,fsid1:6)!
        model.disks.setFixtureLocalVolumes([longUSB])
        model.disks.setFixtureNetworkVolumes([longNAS])
        guard let settingsScreen=NSScreen.main ?? NSScreen.screens.first else {
            throw CaptureError.menuGeometry("no display for disk settings fixture")
        }
        let visible=settingsScreen.visibleFrame
        let chrome=NSWindow.frameRect(forContentRect:NSRect(x:0,y:0,width:100,height:100),
            styleMask:[.titled,.closable,.miniaturizable,.resizable]).size
        // Choose a reachable wide CONTENT size before opening the window.
        // On a small hosted display AppKit clamps oversized titled windows.
        // Never accept the clamped size after capture as the expected size.
        let preferred=NSSize(width:1000,height:760)
        let wide=NSSize(width:min(preferred.width,floor(visible.width-(chrome.width-100)-32)),
                        height:min(preferred.height,floor(visible.height-(chrome.height-100)-32)))
        guard wide.width>=900,wide.height>=550 else {
            throw CaptureError.menuGeometry("display too small for wide settings fixture: visible \(visible.size), reachable \(wide), required at least 900x550")
        }
        print("Disk settings display visible=\(visible.size) chrome=\(chrome.width-100)x\(chrome.height-100) preferred=\(preferred) reachable wide=\(wide)")
        for (name,size,appearance) in [("disk-policies-narrow-light",NSSize(width:680,height:460),NSAppearance.Name.aqua),("disk-policies-wide-dark",wide,NSAppearance.Name.darkAqua)]{
            try await shot(SettingsScreen(model:model,initialSection:.disks).environmentObject(model.disks).background(SettingsWindowBridge()),
                name:name,size:size,title:L("settings"),directory:dir,appearance:appearance,exactContentSize:true)
        }
        guard model.disks.volumes.first?.id==longUSB.id,model.disks.networkVolumes.first?.id==longNAS.id else{throw CaptureError.menuGeometry("disk identity changed during settings layout")}
        print("PASS long synthetic disk settings identity and native minimum/wide geometry")
        model.disks.setFixtureLocalVolumes([])
        model.disks.setFixtureNetworkVolumes([])
        guard !model.disks.shouldShowSeparateIcon else {throw CaptureError.menuGeometry("disk status icon should be hidden when no volumes")}
        try await shot(SettingsScreen(model:model,initialSection:.extensions).environmentObject(model.disks).background(SettingsWindowBridge()),name:"extensions",size:NSSize(width:1000,height:760),title:L("settings"),directory:dir)
        try await shot(SettingsScreen(model:model,initialSection:.statistics).environmentObject(model.disks).background(SettingsWindowBridge()),name:"statistics",size:NSSize(width:1000,height:900),title:L("settings"),directory:dir)
    }
    // Hosted, synthetic data only. Exercise the same production status view
    // and actual NSAlert layout; no real disk operations or acknowledgment.
    private func verifyDiskStatusPresentation(model:Model,directory:URL) async throws {
        let longName=String(repeating:"Архив данных 📚 ",count:8)+"Финал"
        let network=NetworkMountRecord(policyID:"network:"+String(repeating:"c",count:64),
            mountPath:"/Volumes/"+longName,fileSystem:"smbfs",owner:501,fsid0:3,fsid1:4)!
        let local=model.disks.volumes[0]
        model.disks.setFixtureNetworkVolumes([network])
        model.disks.setFixtureIssues(failed:[local.id],unknown:[local.id],networkFailed:true,networkUnknown:[network.id])
        let notice=DiskMenuNotice(failed:true,localUnknown:true,networkUnknown:true)
        let short=fmt("disk.disconnect.one","Data")
        let full=fmt("disk.disconnect.one",network.name)
        let compact=DiskStatusPresentation.compactTitle(full)
        let protectedTitle=longName+" · "+L("disk.protected.observe")
        let protectedCompact=DiskStatusPresentation.compactTitle(protectedTitle)
        let oldWidth=DiskStatusPresentation.titleWidth(L("disk.unknown"))
        let rowWidth=DiskStatusPresentation.titleWidth(L(notice.actionKey))
        guard DiskStatusPresentation.compactTitle(short)==short,
              full != compact, compact.contains("…"), protectedTitle != protectedCompact,
              DiskStatusPresentation.titleWidth(compact)<=DiskStatusPresentation.maximumTitleWidth,
              DiskStatusPresentation.titleWidth(protectedCompact)<=DiskStatusPresentation.maximumTitleWidth,
              rowWidth<=DiskStatusPresentation.maximumTitleWidth,oldWidth>rowWidth+150
        else{throw CaptureError.menuGeometry("unbounded status menu title")}
        // The native menu receives the short strings, including the longest
        // fixture name. Font measurement happens before layout, not by hiding
        // or clipping the system menu's oversize frame afterward.
        let native=NSMenu()
        for title in [short,compact,protectedCompact,L("refresh"),L(notice.actionKey)] {
            native.addItem(withTitle:title,action:nil,keyEquivalent:"")
        }
        native.update()
        let nativeWidth=native.size.width
        if nativeWidth>0 && nativeWidth>350 {
            throw CaptureError.menuGeometry("native AppKit menu title width: \(nativeWidth)")
        }
        print("PASS compact status titles: old unknown \(oldWidth)pt, new details \(rowWidth)pt, native AppKit menu \(nativeWidth)pt")
        try await shot(VStack(alignment:.leading,spacing:10){DiskStatusMenu(disks:model.disks)}.padding(14),
            name:"disk-status-error-menu",size:NSSize(width:310,height:260),title:"Melatonin",directory:directory,menu:true)
        let alert=DiskStatusPresentation.detailAlert(notice)
        guard alert.informativeText==notice.detailKeys.map({L($0)}).joined(separator:"\n\n"),
              alert.buttons.count==1 else{throw CaptureError.menuGeometry("details lost warning or added an operation")}
        window?.close()
        alert.layout()
        let detail=alert.window
        detail.appearance=NSAppearance(named:.aqua)
        detail.center()
        detail.makeKeyAndOrderFront(nil)
        try await Task.sleep(nanoseconds:400_000_000)
        try saveWindow(detail,name:"disk-status-error-details",directory:directory)
        detail.orderOut(nil)
        guard model.disks.unknown==[local.id],model.disks.networkUnknown==[network.id],
              model.disks.failed==[local.id],model.disks.networkFailed
        else{throw CaptureError.menuGeometry("details modified disk safety state")}
        print("PASS native detail alert contains both unknown warnings, keeps all safety state")
        model.disks.setFixtureIssues(failed:[],unknown:[],networkFailed:false,networkUnknown:[])
    }
    enum CaptureError:Error {
        case missingDirectory, emptyImage, missingWindow, wrongWindowStyle, menuGeometry(String)
    }

    /// Exercise actual SwiftUI disclosure state with the production anchor view
    /// hosted in a real NSWindow. No mouse/AX automation or changes to user data.
    /// MenuBarExtra's private host is not introspected.
    private func verifyMenuExpansion(model:Model,directory:URL) async throws {
        window?.close()
        let previousSession=model.session, previousHistory=model.history
        let previousDisks=model.disks.moduleEnabled
        model.session=nil; model.history=[]
        model.disks.enableModule(true)
        defer {
            model.session=previousSession; model.history=previousHistory
            model.disks.enableModule(previousDisks)
        }
        guard let screen=NSScreen.main ?? NSScreen.screens.first else {
            throw CaptureError.menuGeometry("no screen")
        }
        let disclosure=PanelDisclosure()
        let root=Panel(model:model,anchorsWindow:true,disclosure:disclosure)
            .environmentObject(model.disks)
            .background(Color(nsColor:NSColor.windowBackgroundColor))
        let w=NSWindow(contentRect:NSRect(x:screen.visibleFrame.minX+20,y:screen.visibleFrame.minY+20,width:310,height:613),
                       styleMask:[.titled,.closable],backing:.buffered,defer:false)
        w.isReleasedWhenClosed=false; w.title="Melatonin"; w.appearance=NSAppearance(named:.aqua)
        let host=NSHostingView(rootView:root)
        // Simulate the real status host retaining its previous size. No test
        // helper sets content/frame size after opening; production anchor
        // must propagate its measured desired height itself.
        host.sizingOptions=[]
        w.contentView=host; window=w
        let top=screen.visibleFrame.maxY-8
        w.setFrameOrigin(NSPoint(x:screen.visibleFrame.minX+20,y:top-w.frame.height))
        let staleHeight=w.frame.height
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        try await Task.sleep(nanoseconds:500_000_000)
        try await fitMenuWindow(host,w)
        let base=w.frame
        guard abs(base.maxY-top)<2,base.height<staleHeight-8 else {
            throw CaptureError.menuGeometry("sticky host did not shrink itself: \(staleHeight) -> \(base), expected top \(top)")
        }
        print("PASS retained host shrank itself: \(staleHeight) -> \(base.height) points; no fixture frame fitting")
        try saveWindow(w,name:"menu-collapsed",directory:directory)

        disclosure.custom=true
        try await fitMenuWindow(host,w)
        let other=w.frame
        guard abs(other.maxY-base.maxY)<2,other.height>base.height+8,other.minY<base.minY-8 else {
            throw CaptureError.menuGeometry("other disclosure: \(base) -> \(other)")
        }
        try saveWindow(w,name:"menu-other-expanded",directory:directory)

        disclosure.disks=true
        try await fitMenuWindow(host,w)
        let both=w.frame
        // On a short real display this second disclosure can consume the last
        // available height and scroll. It must never move the original top.
        guard abs(both.maxY-base.maxY)<2,both.height>=other.height-1,
              both.minY>=screen.visibleFrame.minY-2 else {
            throw CaptureError.menuGeometry("disk disclosure: \(other) -> \(both)")
        }
        try saveWindow(w,name:"menu-disks-expanded",directory:directory)
        print("PASS native hosted menu kept the top edge: collapsed \(base.height), custom \(other.height), both \(both.height) points; top \(both.maxY)")

        // Collapse in reverse order, then repeat. The original fixture only
        // exercised expansion, missing the previous-size artefact reported
        // after installing 0.1.3. Assert the native frame AND content bounds.
        disclosure.disks=false
        try await fitMenuWindow(host,w)
        try assertRestoredMenu(w,expected:other,label:"disks collapsed")
        try saveWindow(w,name:"menu-disks-collapsed",directory:directory)
        disclosure.custom=false
        try await fitMenuWindow(host,w)
        try assertRestoredMenu(w,expected:base,label:"custom collapsed")
        try saveWindow(w,name:"menu-collapsed-again",directory:directory)
        for _ in 0..<2 {
            disclosure.custom=true;disclosure.disks=true
            try await fitMenuWindow(host,w)
            try assertRestoredMenu(w,expected:both,label:"repeat expanded")
            disclosure.custom=false;disclosure.disks=false
            try await fitMenuWindow(host,w)
            try assertRestoredMenu(w,expected:base,label:"repeat collapsed")
        }
        // The report concerns a manual active session. Exercise the other
        // two disclosures using synthetic session state only.
        model.session=previousSession
        disclosure.timer=true;disclosure.options=true
        try await fitMenuWindow(host,w)
        let active=w.frame
        disclosure.timer=false
        try await fitMenuWindow(host,w)
        let timerCollapsed=w.frame
        guard abs(timerCollapsed.maxY-active.maxY)<2,timerCollapsed.height<active.height-8 else{
            throw CaptureError.menuGeometry("active timer collapse: \(active) -> \(timerCollapsed)")
        }
        disclosure.options=false
        try await fitMenuWindow(host,w)
        let activeCollapsed=w.frame
        guard abs(activeCollapsed.maxY-active.maxY)<2,activeCollapsed.height<timerCollapsed.height-8 else{
            throw CaptureError.menuGeometry("active options collapse: \(timerCollapsed) -> \(activeCollapsed)")
        }
        try saveWindow(w,name:"menu-active-collapsed",directory:directory)
        disclosure.timer=true;disclosure.options=true
        try await fitMenuWindow(host,w)
        try assertRestoredMenu(w,expected:active,label:"active disclosures restored")
        try saveWindow(w,name:"menu-active-restored",directory:directory)
        model.session=nil
        print("PASS repeated expansion/collapse and active session disclosures restore initial native frame and top edge")

        // A deliberately constrained height exercises the same ScrollView path
        // without assuming the hosted runner has a physically small display.
        let smallDisclosure=PanelDisclosure()
        smallDisclosure.custom=true; smallDisclosure.disks=true
        try await shot(Panel(model:model,disclosure:smallDisclosure,fixtureHeightLimit:260)
            .environmentObject(model.disks),name:"menu-small-display",size:NSSize(width:310,height:260),
            title:"Melatonin",directory:directory,menu:true,maximumMenuContentHeight:262)
        print("PASS constrained menu body scrolls within 260-point content height")
    }
    private func assertRestoredMenu(_ w:NSWindow,expected:NSRect,label:String) throws {
        guard abs(w.frame.maxY-expected.maxY)<2,
              abs(w.frame.height-expected.height)<2,
              abs(w.frame.minY-expected.minY)<2,
              let content=w.contentView,
              abs(content.bounds.height-w.contentRect(forFrameRect:w.frame).height)<2 else{
            throw CaptureError.menuGeometry("\(label): expected \(expected), got \(w.frame), content \(String(describing:w.contentView?.bounds))")
        }
    }
    private func fitMenuWindow<V:View>(_ host:NSHostingView<V>,_ w:NSWindow) async throws {
        // Only wait and allow SwiftUI/AppKit layout to settle. Calling
        // setFrame or setContentSize here would mask the exact real-world bug.
        var last=w.frame,stable=0
        for _ in 0..<12 {
            try await Task.sleep(nanoseconds:150_000_000)
            host.layoutSubtreeIfNeeded()
            guard w.frame.height.isFinite,w.frame.height>20 else{throw CaptureError.menuGeometry("invalid native height")}
            if abs(w.frame.height-last.height)<0.2 && abs(w.frame.minY-last.minY)<0.2 {stable+=1}else{stable=0}
            if stable>=4{return}
            last=w.frame
        }
        throw CaptureError.menuGeometry("native menu did not settle")
    }
    private func shot<V:View>(_ root:V,name:String,size:NSSize,title:String,directory:URL,menu:Bool=false,maximumMenuContentHeight:CGFloat?=nil,appearance:NSAppearance.Name = .aqua,exactContentSize:Bool=false) async throws {
        window?.close()
        let w=NSWindow(contentRect:NSRect(origin:.zero,size:size),
                       styleMask:menu ? [.titled,.closable] : [.titled,.closable,.miniaturizable,.resizable],
                       backing:.buffered,defer:false)
        w.isReleasedWhenClosed=false
        w.title=title
        // The app's status window normally supplies its own system material. A
        // standalone hosting view must include a native opaque background.
        let host=NSHostingView(rootView:root.background(Color(nsColor:NSColor.windowBackgroundColor)))
        w.contentView=host
        w.appearance=NSAppearance(named:appearance)
        window=w
        if menu {
            let fitted=host.fittingSize
            if fitted.height>80 && fitted.height<900 { w.setContentSize(NSSize(width:size.width,height:fitted.height)) }
        }
        if exactContentSize {host.sizingOptions=[];w.setContentSize(size)}
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        try await Task.sleep(nanoseconds:800_000_000)
        host.layoutSubtreeIfNeeded()
        if menu {
            // Scroll content adopts its measured natural height after the first
            // layout pass, so use the settled SwiftUI fitting size for captures.
            let fitted=host.fittingSize
            if fitted.height>20 && fitted.height<1200 {
                w.setContentSize(NSSize(width:size.width,height:fitted.height))
                try await Task.sleep(nanoseconds:300_000_000)
                host.layoutSubtreeIfNeeded()
            }
            if let limit=maximumMenuContentHeight,let content=w.contentView,content.bounds.height>limit {
                throw CaptureError.menuGeometry("constrained content: \(content.bounds.height) > \(limit)")
            }
        } else {
            guard w.styleMask.contains(.resizable),w.collectionBehavior.contains(.fullScreenPrimary) else {throw CaptureError.wrongWindowStyle}
            if exactContentSize {
                let observed=host.bounds.size
                let effective=host.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua])
                print("Disk settings geometry \(name): requested=\(size) observed=\(observed) frame=\(w.frame) display=\(String(describing:w.screen?.visibleFrame)) appearance=\(String(describing:effective))")
                guard effective==appearance else {
                    throw CaptureError.menuGeometry("settings host \(name) appearance requested \(appearance), observed \(String(describing:effective))")
                }
                guard abs(observed.width-size.width)<2,abs(observed.height-size.height)<2 else {
                    throw CaptureError.menuGeometry("settings host \(name) requested \(size), observed \(observed), frame \(w.frame), display \(String(describing:w.screen?.visibleFrame))")
                }
            }
        }
        try saveWindow(w,name:name,directory:directory)
    }
    private func saveWindow(_ w:NSWindow,name:String,directory:URL) throws {
        // Render real AppKit/SwiftUI view hierarchy; no screen recording or surrounding desktop pixels.
        guard let content=w.contentView,
              let rep=content.bitmapImageRepForCachingDisplay(in:content.bounds) else {throw CaptureError.missingWindow}
        content.cacheDisplay(in:content.bounds,to:rep)
        var colors=Set<String>()
        for x in stride(from:0,to:rep.pixelsWide,by:max(1,rep.pixelsWide/60)) {
            for y in stride(from:0,to:rep.pixelsHigh,by:max(1,rep.pixelsHigh/60)) {
                if let color=rep.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB) {
                    colors.insert("\(Int(color.redComponent*30)),\(Int(color.greenComponent*30)),\(Int(color.blueComponent*30))")
                }
            }
        }
        guard colors.count>12,let png=rep.representation(using:.png,properties:[:]),png.count>3000 else {throw CaptureError.emptyImage}
        try png.write(to:directory.appendingPathComponent(name+".png"),options:.atomic)
        print("Rendered \(name): \(rep.pixelsWide)x\(rep.pixelsHigh), \(png.count) bytes")
    }
}
#endif
