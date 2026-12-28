import AppKit
import IOKit
import IOKit.pwr_mgt
import IOKit.ps

final class PowerAssertions {
    private var system: IOPMAssertionID = 0
    private var display: IOPMAssertionID = 0
    func start(display keep: Bool) -> Bool {
        if system == 0 {
            let code = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn), "WakeGlass active session" as CFString, &system)
            if code != kIOReturnSuccess { system = 0; return false }
        }
        if keep && display == 0 {
            let code = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn), "WakeGlass display" as CFString, &display)
            if code != kIOReturnSuccess { display = 0; stop(); return false }
        } else if !keep && display != 0 { IOPMAssertionRelease(display); display = 0 }
        return true
    }
    func stop() {
        if display != 0 { IOPMAssertionRelease(display); display = 0 }
        if system != 0 { IOPMAssertionRelease(system); system = 0 }
    }
    deinit { stop() }
}

func powerState() -> (Bool?, Int?) {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return (nil,nil) }
    for source in list {
        guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String:Any],
              let state = description[kIOPSPowerSourceStateKey as String] as? String else { continue }
        let max = description[kIOPSMaxCapacityKey as String] as? Int ?? 0
        let current = description[kIOPSCurrentCapacityKey as String] as? Int ?? 0
        return (state == kIOPSACPowerValue as String, max > 0 ? current * 100 / max : nil)
    }
    return (nil,nil)
}

final class SleepObserver {
    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private var root: io_connect_t = 0
    var willSleep: ((@escaping () -> Void) -> Void)?
    init() {
        root = IORegisterForSystemPower(Unmanaged.passUnretained(self).toOpaque(), &port, { context, _, message, argument in
            guard let context = context else { return }
            let selfRef = Unmanaged<SleepObserver>.fromOpaque(context).takeUnretainedValue()
            let token = Int(bitPattern: argument)
            switch message {
            case UInt32(truncatingIfNeeded: kIOMessageCanSystemSleep):
                IOAllowPowerChange(selfRef.root, token)
            case UInt32(truncatingIfNeeded: kIOMessageSystemWillSleep):
                let lock = NSLock()
                var allowed = false
                let acknowledge = {
                    lock.lock(); defer { lock.unlock() }
                    guard !allowed else { return }
                    allowed = true
                    IOAllowPowerChange(selfRef.root, token)
                }
                // Forced sleep has a finite system deadline. Never hold it indefinitely.
                DispatchQueue.global().asyncAfter(deadline: .now() + 22, execute: acknowledge)
                if let handler = selfRef.willSleep { handler(acknowledge) } else { acknowledge() }
            default: break
            }
        }, &notifier)
        if let port = port, let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }
    deinit {
        if let port = port, let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if notifier != 0 { IODeregisterForSystemPower(&notifier) }
        if root != 0 { IOServiceClose(root) }
        if let port = port { IONotificationPortDestroy(port) }
    }
}
