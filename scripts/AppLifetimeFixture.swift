import AppKit
import Darwin

// Disposable local app used only in the hosted integration test. It owns
// exactly one plain window and takes commands from its isolated temp directory.
@main @MainActor struct FixtureMain {
    static func main() {
        guard let path=ProcessInfo.processInfo.environment["MELATONIN_DISPOSABLE_DIR"] else {exit(2)}
        let app=NSApplication.shared
        let delegate=FixtureDelegate(directory:URL(fileURLWithPath:path,isDirectory:true))
        app.delegate=delegate
        app.setActivationPolicy(.regular)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}

@MainActor final class FixtureDelegate:NSObject,NSApplicationDelegate {
    private let directory:URL
    private var window:NSWindow?
    private var timer:Timer?
    init(directory:URL){self.directory=directory}
    func applicationDidFinishLaunching(_ notification:Notification) {
        let w=NSWindow(contentRect:NSRect(x:0,y:0,width:240,height:120),
                       styleMask:[.titled,.closable],backing:.buffered,defer:false)
        w.isReleasedWhenClosed=false
        w.title="Disposable test window"
        w.center();w.orderFront(nil);window=w
        do {try Data().write(to:directory.appendingPathComponent("ready"),options:.atomic)}
        catch {exit(3)}
        timer=Timer.scheduledTimer(withTimeInterval:0.1,repeats:true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {false}
    private func poll() {
        let fm=FileManager.default
        if let window, fm.fileExists(atPath:directory.appendingPathComponent("close").path) {
            window.close();self.window=nil
            do {try Data().write(to:directory.appendingPathComponent("closed"),options:.atomic)}
            catch {exit(4)}
        }
        if fm.fileExists(atPath:directory.appendingPathComponent("quit").path) {NSApp.terminate(nil)}
    }
}
