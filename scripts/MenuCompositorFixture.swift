#if MELATONIN_SCREENSHOTS
import AppKit
import SwiftUI
import CoreGraphics
import MelatoninCore
import Darwin

// This file replaces ScreenshotCapture.swift in isolated hosted diagnostic
// checkouts only. Panel and MenuWindowAnchor are the exact code under test.
@main @MainActor struct CompositorFixture:App {
    @NSApplicationDelegateAdaptor(CompositorDelegate.self) private var appDelegate
    @StateObject private var model:Model
    @StateObject private var disclosure=PanelDisclosure()
    init(){
        let m=Model(screenshotFixture:true)
        m.session=Session(started:Date().addingTimeInterval(-60),end:nil,origin:.manual,keepDisplay:true)
        m.disks.enableModule(true)
        _model=StateObject(wrappedValue:m)
    }
    var body:some Scene{
        MenuBarExtra{
            Panel(model:model,anchorsWindow:true,disclosure:disclosure)
                .environmentObject(model.disks)
                .background(CompositorWindowProbe{window in
                    CompositorCoordinator.shared.start(window:window,disclosure:disclosure)
                })
        }label:{
            Text("Melatonin Compositor QA").accessibilityLabel("Melatonin Compositor QA")
        }.menuBarExtraStyle(.window)
    }
}
@MainActor final class CompositorDelegate:NSObject,NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification:Notification){CompositorCoordinator.shared.prepare()}
}
private struct CompositorWindowProbe:NSViewRepresentable {
    let found:(NSWindow)->Void
    func makeNSView(context:Context)->Probe{Probe(found)}
    func updateNSView(_ nsView:Probe,context:Context){if let w=nsView.window{found(w)}}
    final class Probe:NSView{
        let found:(NSWindow)->Void
        init(_ found:@escaping(NSWindow)->Void){self.found=found;super.init(frame:.zero)}
        @available(*,unavailable) required init?(coder:NSCoder){fatalError()}
        override func viewDidMoveToWindow(){super.viewDidMoveToWindow();if let window{found(window)}}
    }
}
@MainActor final class CompositorCoordinator{
    static let shared=CompositorCoordinator()
    private var backdrop:NSWindow?,started=false,finished=false
    private weak var pendingWindow:NSWindow?
    private var pendingDisclosure:PanelDisclosure?
    private var report:[String:Any]=["scope":"actual_MenuBarExtra_synthetic_desktop","schema":1]
    private var directory:URL?
    private enum Problem:Error{case unavailable(String)}
    func prepare(){
        let env=ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"]=="true",env["RUNNER_ENVIRONMENT"]=="github-hosted",
              let path=env["MELATONIN_COMPOSITOR_DIR"],
              let id=Bundle.main.bundleIdentifier,id.hasPrefix("com.zel0th.Melatonin.CompositorQA.") else{exit(2)}
        directory=URL(fileURLWithPath:path,isDirectory:true)
        report["screenCapturePreflight"]=CGPreflightScreenCaptureAccess()
        guard CGPreflightScreenCaptureAccess() else{finish("inconclusive_screen_capture_unavailable");return}
        guard let screen=NSScreen.screens.first else{finish("inconclusive_no_display");return}
        let b=NSWindow(contentRect:screen.visibleFrame,styleMask:.borderless,backing:.buffered,defer:false)
        b.isReleasedWhenClosed=false;b.isOpaque=true;b.hasShadow=false
        b.backgroundColor=NSColor(srgbRed:0.22,green:0.62,blue:0.48,alpha:1)
        b.ignoresMouseEvents=true;b.orderFrontRegardless();backdrop=b
        marker("ready")
        if let w=pendingWindow,let disclosure=pendingDisclosure{start(window:w,disclosure:disclosure)}
        DispatchQueue.main.asyncAfter(deadline:.now()+70){[weak self] in self?.finish("inconclusive_fixture_timeout")}
    }
    func start(window:NSWindow,disclosure:PanelDisclosure){
        pendingWindow=window;pendingDisclosure=disclosure
        guard !started,!finished,directory != nil,backdrop != nil else{return};started=true
        report["probeAttached"]=true
        marker("probe-attached")
        Task{@MainActor in
            do{
                try await waitState("actual MenuBarExtra window visible"){window.isVisible}
                try await run(window,disclosure)
            }catch{
                report["problem"]=String(describing:error)
                finish("inconclusive_observation")
            }
        }
    }
    private func marker(_ name:String){if let directory{try? Data().write(to:directory.appendingPathComponent(name),options:.atomic)}}
    private func settled(_ window:NSWindow) async throws->NSRect{
        // Fixed finite stability check for this diagnostic only.
        var last=window.frame,stable=0
        for _ in 0..<18{
            try await Task.sleep(nanoseconds:100_000_000)
            guard window.isVisible else{throw Problem.unavailable("MenuBarExtra closed")}
            let current=window.frame
            if abs(current.minY-last.minY)<0.2 && abs(current.height-last.height)<0.2{stable+=1}else{stable=0}
            if stable>=4{return current}
            last=current
        }
        throw Problem.unavailable("native frame did not settle")
    }
    private func waitState(_ description:String,_ condition:()->Bool) async throws{
        for _ in 0..<150{if condition(){return};try await Task.sleep(nanoseconds:80_000_000)}
        throw Problem.unavailable("AX disclosure not observed: "+description)
    }
    private func quartz(_ frame:NSRect)->CGRect{
        CGRect(x:frame.minX,y:(NSScreen.screens.first?.frame.maxY ?? 0)-frame.maxY,width:frame.width,height:frame.height)
    }
    private func capture(_ name:String,window:NSWindow,crop:NSRect) throws->NSBitmapImageRep{
        guard let directory,let backdrop,crop.width>20,crop.height>20,
              backdrop.frame.contains(crop),window.isVisible else{throw Problem.unavailable("unsafe crop")}
        // Inspect only geometry/ownership. Do not retain or print other windows.
        let rect=quartz(crop)
        let rows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
        let pid=ProcessInfo.processInfo.processIdentifier
        let bandID=backdrop.windowNumber,menuID=window.windowNumber
        guard let cut=rows.firstIndex(where:{($0[kCGWindowNumber as String] as? NSNumber)?.intValue==bandID}),
              rows.prefix(cut).contains(where:{($0[kCGWindowNumber as String] as? NSNumber)?.intValue==menuID}) else{throw Problem.unavailable("synthetic backdrop/menu identity not verified")}
        for row in rows.prefix(cut){
            if (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value==pid{continue}
            guard let bounds=row[kCGWindowBounds as String] as? NSDictionary,
                  let frame=CGRect(dictionaryRepresentation:bounds as CFDictionary) else{continue}
            if frame.intersects(rect),((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0.01{
                throw Problem.unavailable("another process occludes synthetic crop")
            }
        }
        let url=directory.appendingPathComponent(name+".png")
        let p=Process();p.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
        p.arguments=["-x","-t","png","-R\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height))",url.path]
        p.standardError=FileHandle.nullDevice;p.standardOutput=FileHandle.nullDevice
        try p.run();p.waitUntilExit()
        guard p.terminationStatus==0,let data=try? Data(contentsOf:url),let image=NSBitmapImageRep(data:data) else{
            throw Problem.unavailable("screen capture unavailable")
        }
        return image
    }
    private func inspectBand(_ base:NSBitmapImageRep,_ expanded:NSBitmapImageRep,_ final:NSBitmapImageRep,crop:NSRect,collapsed:NSRect,largest:NSRect,flipped:Bool)->[String:Any]?{
        guard base.pixelsWide==expanded.pixelsWide,base.pixelsHigh==expanded.pixelsHigh,
              base.pixelsWide==final.pixelsWide,base.pixelsHigh==final.pixelsHigh else{return nil}
        let x0=max(crop.minX,collapsed.minX+14),x1=min(crop.maxX,collapsed.maxX-14)
        let y0=max(crop.minY,largest.minY-8),y1=min(crop.maxY,collapsed.minY-14)
        guard y1-y0>12,x1-x0>20 else{return nil}
        let sx=CGFloat(base.pixelsWide)/crop.width,sy=CGFloat(base.pixelsHigh)/crop.height
        var n=0,expandedChanged=0,finalChanged=0,maxDelta:CGFloat=0
        func delta(_ a:NSColor,_ b:NSColor)->CGFloat{
            max(abs(a.redComponent-b.redComponent),max(abs(a.greenComponent-b.greenComponent),abs(a.blueComponent-b.blueComponent)))
        }
        for y in stride(from:y0+1,to:y1,by:CGFloat(2)){
            for x in stride(from:x0+1,to:x1,by:CGFloat(2)){
                let px=min(base.pixelsWide-1,max(0,Int((x-crop.minX)*sx)))
                let dy=flipped ? crop.maxY-y:y-crop.minY
                let py=min(base.pixelsHigh-1,max(0,Int(dy*sy)))
                guard let a=base.colorAt(x:px,y:py)?.usingColorSpace(.deviceRGB),
                      let b=expanded.colorAt(x:px,y:py)?.usingColorSpace(.deviceRGB),
                      let c=final.colorAt(x:px,y:py)?.usingColorSpace(.deviceRGB) else{continue}
                let db=delta(a,b),dc=delta(a,c);n+=1
                if db>0.04{expandedChanged+=1}
                if dc>3.0/255{finalChanged+=1}
                maxDelta=max(maxDelta,dc)
            }
        }
        guard n>100 else{return nil}
        return ["samples":n,"positiveControlChangedFraction":Double(expandedChanged)/Double(n),
                "residualChangedFraction":Double(finalChanged)/Double(n),"maxChannelDelta":Double(maxDelta),"topOrigin":flipped]
    }
    private func run(_ window:NSWindow,_ disclosure:PanelDisclosure) async throws{
        guard let screen=window.screen,let b=backdrop,b.screen==screen else{throw Problem.unavailable("different screens")}
        let initial=try await settled(window)
        let x=floor(max(screen.visibleFrame.minX,initial.minX-24))
        let y=ceil(screen.visibleFrame.minY+4)
        let right=floor(min(screen.visibleFrame.maxX,initial.maxX+24))
        let upper=floor(min(screen.visibleFrame.maxY,initial.maxY))
        let crop=NSRect(x:x,y:y,width:right-x,height:upper-y)
        let first=try capture("collapsed-before",window:window,crop:crop)
        marker("initial-done")
        try await waitState("custom expanded"){disclosure.custom}
        let custom=try await settled(window)
        marker("custom-expanded-done")
        try await waitState("disks expanded"){disclosure.disks}
        let largest=try await settled(window)
        let expanded=try capture("expanded",window:window,crop:crop)
        marker("both-expanded-done")
        try await waitState("disks collapsed"){!disclosure.disks}
        let backToCustom=try await settled(window)
        marker("disks-collapsed-done")
        try await waitState("custom collapsed"){!disclosure.custom}
        let last=try await settled(window)
        let final=try capture("collapsed-after",window:window,crop:crop)
        marker("first-collapse-done")
        try await waitState("quick custom expanded"){disclosure.custom}
        marker("quick-expanded-done")
        try await waitState("quick custom collapsed"){!disclosure.custom}
        let repeated=try await settled(window)
        let finalRepeat=try capture("collapsed-after-repeat",window:window,crop:crop)
        let frames=[initial,custom,largest,backToCustom,last,repeated]
        report["frames"]=frames.map{["x":Double($0.minX),"y":Double($0.minY),"w":Double($0.width),"h":Double($0.height),"top":Double($0.maxY)]}
        let tolerance=1/max(1,screen.backingScaleFactor)+0.1
        let topOK=frames.allSatisfy{abs($0.maxY-initial.maxY)<=tolerance}
        let restored=[last,repeated].allSatisfy{abs($0.height-initial.height)<=tolerance && abs($0.minY-initial.minY)<=tolerance}
        report["topAnchored"]=topOK;report["originalFrameRestored"]=restored;report["backingScale"]=screen.backingScaleFactor
        let options=[true,false].compactMap{inspectBand(first,expanded,final,crop:crop,collapsed:initial,largest:largest,flipped:$0)}
        guard let band=options.max(by:{($0["positiveControlChangedFraction"] as? Double ?? 0)<($1["positiveControlChangedFraction"] as? Double ?? 0)}),
              (band["positiveControlChangedFraction"] as? Double ?? 0)>0.20 else{finish("inconclusive_expanded_band_not_observed");return}
        report["oldExpandedOnlyBand"]=band
        guard let repeatedBand=inspectBand(first,expanded,finalRepeat,crop:crop,collapsed:initial,largest:largest,flipped:(band["topOrigin"] as? Bool ?? true)) else{
            finish("inconclusive_repeat_band_unavailable");return
        }
        report["repeatedCollapsedBand"]=repeatedBand
        if !topOK || !restored{finish("native_frame_mismatch");return}
        let residual=max(band["residualChangedFraction"] as? Double ?? 1,repeatedBand["residualChangedFraction"] as? Double ?? 1)
        finish(residual>0.005 ? "residual_pixels_detected":"no_residual_pixels_in_verified_band")
    }
    private func finish(_ outcome:String){
        guard !finished else{return};finished=true
        report["outcome"]=outcome
        if let directory,let data=try? JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]){
            try? data.write(to:directory.appendingPathComponent("report.json"),options:.atomic)
        }
        backdrop?.orderOut(nil)
        print("Menu compositor QA: \(outcome)");fflush(stdout);exit(0)
    }
}
#endif
