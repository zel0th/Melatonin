import Darwin
import Foundation
import CryptoKit
import MelatoninCore

/// The only supported network filesystem in the initial release is SMB. This
/// is intentionally not an automatic reconnect implementation.
enum NetworkMountService {
    static func cString<T>(_ value:T) -> String {
        withUnsafeBytes(of: value) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
    }
    static func record(_ state:statfs) -> NetworkMountRecord? {
        guard state.f_flags & UInt32(MNT_LOCAL) == 0, state.f_owner == geteuid() else{return nil}
        let type=cString(state.f_fstypename)
        guard type=="smbfs" else{return nil}
        let path=cString(state.f_mntonname)
        let source=cString(state.f_mntfromname)
        // The mounted-from string is kernel metadata. Reject a password-bearing
        // or malformed source and store/log no server path or user information.
        guard source.hasPrefix("//"),
              let components=URLComponents(string:"smb:"+source),
              let host=components.host,!host.isEmpty,
              !components.path.isEmpty,components.path != "/",
              components.password == nil, components.query == nil,components.fragment == nil else{return nil}
        let input=Data([type,source,path,String(state.f_owner)].joined(separator:"\u{0}").utf8)
        let hash=SHA256.hash(data:input).map{String(format:"%02x",$0)}.joined()
        return NetworkMountRecord(policyID:"network:"+hash,mountPath:path,fileSystem:type,owner:state.f_owner,
                                  fsid0:state.f_fsid.val.0,fsid1:state.f_fsid.val.1)
    }
    /// Owned per-call buffer, not the shared getmntinfo pointer; avoids races
    /// between the observation worker and operation worker. MNT_NOWAIT reads
    /// cached filesystem metadata, never asks the server to enumerate files.
    static func snapshot() -> [NetworkMountRecord]? {
        let estimate=getfsstat(nil,0,MNT_NOWAIT)
        guard estimate>=0,estimate<1024 else{return nil}
        let capacity=min(1024,max(64,Int(estimate)+32))
        let buffer=UnsafeMutablePointer<statfs>.allocate(capacity:capacity)
        buffer.initialize(repeating:statfs(),count:capacity)
        defer {buffer.deinitialize(count:capacity);buffer.deallocate()}
        let count=getfsstat(buffer,Int32(capacity*MemoryLayout<statfs>.stride),MNT_NOWAIT)
        guard count>=0,Int(count)<capacity else{return nil}
        return UnsafeBufferPointer(start:buffer,count:Int(count)).compactMap(record).sorted{$0.mountPath<$1.mountPath}
    }
    /// macOS fd-based unmount binds the action to the opened mount even if a
    /// path is subsequently replaced. Never use force, shell commands, sudo
    /// or URL-based fallback. Separate worker plus deadline/authorization gate
    /// are provided by the caller; only explicitly chosen records may reach it.
    static func disconnect(_ expected:NetworkMountRecord,deadline:Date,
                           mayDispatch:()->Bool) -> NetworkUnmountResult {
        guard #available(macOS 16.0, *) else{return .skipped}
        return NetworkUnmountGate.perform(expected:expected,snapshot:snapshot,apply:{ target in
            guard Date()<deadline,mayDispatch() else{return .notDispatched}
            let fd=target.mountPath.withCString{Darwin.open($0,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_NONBLOCK)}
            guard fd>=0 else{return .notDispatched}
            defer {Darwin.close(fd)}
            var current=statfs()
            guard fstatfs(fd,&current)==0,record(current)==target,
                  NetworkUnmountGate.unique(snapshot(),expected:target),
                  Date()<deadline,mayDispatch() else{return .notDispatched}
            return .returned(success:Darwin.funmount(fd,0)==0)
        })
    }
}
