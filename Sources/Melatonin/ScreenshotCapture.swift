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
            do { try await captureAll(); print("Native documentation captures complete."); fflush(stdout); exit(0) }
            catch { fputs("Capture failed: \(error)\n",stderr); exit(1) }
        }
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
        try await shot(SettingsScreen(model:model,initialSection:.session).environmentObject(model.disks).background(SettingsWindowBridge()),name:"settings",size:NSSize(width:1000,height:760),title:L("settings"),directory:dir)
        model.disks.enableModule(true)
        try await shot(SettingsScreen(model:model,initialSection:.extensions).environmentObject(model.disks).background(SettingsWindowBridge()),name:"extensions",size:NSSize(width:1000,height:760),title:L("settings"),directory:dir)
        try await shot(SettingsScreen(model:model,initialSection:.statistics).environmentObject(model.disks).background(SettingsWindowBridge()),name:"statistics",size:NSSize(width:1000,height:900),title:L("settings"),directory:dir)
    }
    enum CaptureError:Error { case missingDirectory, emptyImage, missingWindow, wrongWindowStyle }
    private func shot<V:View>(_ root:V,name:String,size:NSSize,title:String,directory:URL,menu:Bool=false) async throws {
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
        w.appearance=NSAppearance(named:.aqua)
        window=w
        if menu {
            let fitted=host.fittingSize
            if fitted.height>80 && fitted.height<900 { w.setContentSize(NSSize(width:size.width,height:fitted.height)) }
        }
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        try await Task.sleep(nanoseconds:800_000_000)
        host.layoutSubtreeIfNeeded()
        if !menu {
            guard w.styleMask.contains(.resizable),w.collectionBehavior.contains(.fullScreenPrimary) else {throw CaptureError.wrongWindowStyle}
        }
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
