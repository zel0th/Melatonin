import Foundation

/// A running instance, not merely an application bundle or recyclable PID.
/// If the launch date is unavailable the native adapter must not offer it.
public struct AppProcessIdentity: Equatable, Hashable, Identifiable {
    public let bundleID: String
    public let pid: Int32
    public let launchDate: Date
    public var id: Self { self }
    public init(bundleID: String, pid: Int32, launchDate: Date) {
        self.bundleID=bundleID; self.pid=pid; self.launchDate=launchDate
    }
    public var valid: Bool { !bundleID.isEmpty && pid > 0 && launchDate.timeIntervalSinceReferenceDate.isFinite }
    public func isRunning(in candidates: [AppProcessIdentity]) -> Bool {
        valid && candidates.contains(self)
    }
}
