import Foundation

/// Local URL commands are strictly bounded and cannot address disk operations,
/// files, shell commands, or network destinations.
public enum AutomationCommand:Equatable {
    case start(minutes:Int),end,pause(minutes:Int?),resume,signal(name:String,ttl:Int)
    public static func validSignal(_ s:String)->Bool {
        guard (1...64).contains(s.utf8.count) else{return false}
        return s.utf8.allSatisfy{(65...90).contains($0)||(97...122).contains($0)||(48...57).contains($0)||[45,46,95].contains($0)}
    }
    public static func parse(_ url:URL)->AutomationCommand? {
        guard url.absoluteString.utf8.count<=1024,let c=URLComponents(url:url,resolvingAgainstBaseURL:false),
              c.scheme?.lowercased()=="melatonin",let host=c.host?.lowercased(),c.user==nil,c.password==nil,c.port==nil,c.fragment==nil,
              c.path.isEmpty || c.path=="/" else{return nil}
        var fields:[String:String]=[:]
        for item in c.queryItems ?? [] {
            guard let val=item.value,fields[item.name]==nil else{return nil}
            fields[item.name]=val
        }
        func integer(_ s:String?,range:ClosedRange<Int>)->Int? {
            guard let s,!s.isEmpty,s.utf8.allSatisfy({(48...57).contains($0)}),let n=Int(s),range.contains(n) else{return nil}
            return n
        }
        switch host {
        case "start":
            guard Set(fields.keys)==["minutes"],let n=integer(fields["minutes"],range:0...1440) else{return nil}
            return .start(minutes:n)
        case "end":return fields.isEmpty ? .end:nil
        case "resume":return fields.isEmpty ? .resume:nil
        case "pause":
            if fields.isEmpty{return .pause(minutes:nil)}
            guard Set(fields.keys)==["minutes"],let n=integer(fields["minutes"],range:1...1440) else{return nil}
            return .pause(minutes:n)
        case "signal":
            guard Set(fields.keys)==["name","ttl"],let name=fields["name"],validSignal(name),let ttl=integer(fields["ttl"],range:1...3600) else{return nil}
            return .signal(name:name,ttl:ttl)
        default:return nil
        }
    }
}
public struct SignalStore {
    private var expiry:[String:Date]=[:]
    public init(){}
    @discardableResult public mutating func receive(name:String,ttl:Int,allowed:Set<String>,at now:Date)->Bool {
        discardExpired(at:now)
        guard allowed.contains(name),AutomationCommand.validSignal(name),(1...3600).contains(ttl),expiry[name] != nil || expiry.count<64 else{return false}
        expiry[name]=now.addingTimeInterval(Double(ttl));return true
    }
    public mutating func discardExpired(at now:Date){expiry=expiry.filter{$0.value>now}}
    public mutating func clear(){expiry.removeAll()}
    public func active(at date:Date)->Set<String>{Set(expiry.filter{$0.value>date}.keys)}
}
