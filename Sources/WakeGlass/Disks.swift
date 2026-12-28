import AppKit
import DiskArbitration
import Foundation
import WakeCore

/// Use the system Disk Arbitration mount/unmount service via diskutil. Never use force.
final class DiskService {
    enum Failure: Error { case command, timedOut, identity, unsafe, notMounted }
    private func run(_ arguments: [String], timeout: TimeInterval = 5) throws -> Data {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        p.arguments = arguments
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("WakeGlass-" + UUID().uuidString)
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw Failure.command }
        defer { try? FileManager.default.removeItem(at: temporary) }
        let file = try FileHandle(forWritingTo: temporary)
        defer { try? file.close() }
        p.standardOutput = file; p.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in finished.signal() }
        try p.run()
        guard finished.wait(timeout: .now() + timeout) == .success else {
            if p.isRunning { p.terminate() }
            throw Failure.timedOut
        }
        guard p.terminationStatus == 0 else { throw Failure.command }
        return try Data(contentsOf: temporary)
    }
    private func info(_ key: String, timeout: TimeInterval = 4) -> [String: Any]? {
        guard let data = try? run(["info", "-plist", key], timeout: timeout),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return plist
    }
    private func volume(_ d: [String: Any]) -> Volume? {
        guard let id = (d["VolumeUUID"] as? String), UUID(uuidString: id) != nil else { return nil }
        let bus = (d["BusProtocol"] as? String ?? "").lowercased()
        let physicalBus = ["usb","thunderbolt","firewire","secure digital","sd","pci-express","pci"].contains(bus)
        let location = (d["DeviceLocation"] as? String ?? "").lowercased()
        let external = (d["Internal"] as? Bool == false) && location != "internal"
        let path = d["MountPoint"] as? String
        let role = (d["APFSVolumeRole"] as? String ?? "").lowercased()
        let roles = (d["APFSVolumeRoles"] as? [String] ?? []).map { $0.lowercased() }
        let excluded = ["system","data","preboot","recovery","vm","update","backup"]
        let protected = path == "/" || excluded.contains(role) || roles.contains(where: { excluded.contains($0) }) || d["Bootable"] as? Bool == true
        // Explicit physical bus prevents disk images, RAM disks and virtual/network volumes.
        return Volume(id: id, name: d["VolumeName"] as? String ?? id, mountPath: path,
                      external: external, physical: physicalBus, local: true, protected: protected)
    }
    func lookup(_ id: String) -> Volume? {
        guard UUID(uuidString: id) != nil, let dict = info(id), let v = volume(dict), v.id == id.lowercased() else { return nil }
        return v
    }
    func discover() -> [Volume] {
        let session = DASessionCreate(kCFAllocatorDefault)
        guard let session = session else { return [] }
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsLocalKey, .volumeIsInternalKey], options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url -> Volume? in
            guard url.path.hasPrefix("/Volumes/"), let props = try? url.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsInternalKey]),
                  props.volumeIsLocal == true, props.volumeIsInternal == false,
                  let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
                  let ptr = DADiskGetBSDName(disk) else { return nil }
            let name = String(cString: ptr)
            guard let d = info(name), let v = volume(d), v.safe else { return nil }
            return v
        }
    }
    func unmount(_ id: String, deadline: Date) throws {
        guard deadline.timeIntervalSinceNow > 2, let current = lookup(id), current.safe, current.mountPath != nil else { throw Failure.unsafe }
        guard deadline.timeIntervalSinceNow > 1 else { throw Failure.timedOut }
        _ = try run(["unmount", id], timeout: max(1, min(8, deadline.timeIntervalSinceNow)))
        guard let v = lookup(id), v.safe, v.mountPath == nil else { throw Failure.identity }
    }
    func mount(_ id: String) throws {
        guard let current = lookup(id), current.safe, current.mountPath == nil else { throw Failure.unsafe }
        _ = try run(["mount", id], timeout: 15)
        guard let v = lookup(id), v.safe, v.mountPath != nil else { throw Failure.identity }
    }
}
@MainActor final class DiskController: ObservableObject {
    @Published private(set) var volumes: [Volume] = []
    @Published private(set) var pending: Set<String> = []
    @Published private(set) var busy = false
    @Published private(set) var failed: [String] = []
    @Published var automatic = false { didSet { save() } }
    @Published var remount = true { didSet { save() } }
    @Published var onDisplaySleep = false { didSet { save() } }
    @Published var delay = 5.0 { didSet { save() } }
    @Published var selected: Set<String> = [] { didSet { save() } }
    private let worker = DispatchQueue(label: "com.zel0th.WakeGlass.disks", qos: .userInitiated)
    private let service = DiskService()
    private var wakeTask: Task<Void,Never>?
    private var refreshRunning = false
    init() {
        let d = UserDefaults.standard
        automatic = d.bool(forKey:"disk.auto")
        remount = d.object(forKey:"disk.remount") as? Bool ?? true
        onDisplaySleep = d.bool(forKey:"disk.onDisplaySleep")
        delay = min(60,max(1,d.object(forKey:"disk.delay") as? Double ?? 5))
        selected = Set(d.stringArray(forKey:"disk.selected") ?? [])
        pending = Set(d.stringArray(forKey:"disk.pending") ?? [])
    }
    private func save() {
        let d = UserDefaults.standard
        d.set(automatic,forKey:"disk.auto"); d.set(remount,forKey:"disk.remount")
        d.set(onDisplaySleep,forKey:"disk.onDisplaySleep"); d.set(delay,forKey:"disk.delay")
        d.set(Array(selected),forKey:"disk.selected"); d.set(Array(pending),forKey:"disk.pending")
    }
    func refresh() {
        guard !refreshRunning, !busy else { return }
        refreshRunning = true
        let service = service
        worker.async { [weak self] in
            let result = service.discover()
            DispatchQueue.main.async { self?.volumes = result; self?.refreshRunning = false }
        }
    }
    func unmountSelected(whenSleeping: Bool = false, finish: @escaping () -> Void = {}) {
        wakeTask?.cancel()
        if (whenSleeping && !automatic) || busy || selected.isEmpty { finish(); return }
        busy = true; failed = []
        let ids = selected, service = service, deadline = Date().addingTimeInterval(18)
        worker.async { [weak self] in
            var successes = Set<String>(), failures = [String]()
            for id in ids.sorted() {
                if Date() >= deadline { failures.append(id); continue }
                if let v = service.lookup(id), v.safe, v.mountPath != nil {
                    do { try service.unmount(id, deadline: deadline); successes.insert(id) }
                    catch { failures.append(v.name) }
                }
            }
            DispatchQueue.main.async {
                guard let self = self else { finish(); return }
                self.pending.formUnion(successes); self.failed = failures; self.busy = false; self.save()
                self.refresh(); finish()
            }
        }
    }
    func scheduleRemount() {
        wakeTask?.cancel()
        guard remount else { return }
        let ns = UInt64(min(60,max(1,delay))*1_000_000_000)
        wakeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: ns)
            guard !Task.isCancelled else { return }
            self?.mountPending()
        }
    }
    func mountPending() {
        guard !busy else { scheduleRemount(); return }
        busy = true; failed = []
        let ids = pending.intersection(selected), service = service
        worker.async { [weak self] in
            var successes = Set<String>(), failures = [String]()
            for id in ids.sorted() {
                guard let v = service.lookup(id), v.safe else { continue } // unplugged: leave pending
                if v.mountPath != nil { successes.insert(id); continue }
                do { try service.mount(id); successes.insert(id) } catch { failures.append(v.name) }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.pending.subtract(successes); self.failed = failures; self.busy = false; self.save(); self.refresh()
            }
        }
    }
    func forgetPending(_ id: String) { pending.remove(id); save() }
}
