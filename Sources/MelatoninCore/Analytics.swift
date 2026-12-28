import Foundation

public struct DayBucket: Identifiable {
    public var id: Date { date }
    public let date: Date
    public var seconds: Double
}
public struct OriginBucket: Identifiable {
    public var id: String { origin.rawValue }
    public let origin: Session.Origin
    public var count: Int
    public var seconds: Double
}
public struct Analytics {
    public let total: Double
    public let count: Int
    public let longest: Double
    public let days: [DayBucket]
    public let origins: [OriginBucket]
    public let heat: [[Double]]
    public let lengths: [Int]
    public var average: Double { count == 0 ? 0 : total / Double(count) }
    public var activeDays: Int { days.filter { $0.seconds > 0 }.count }
    public init(records:[SessionRecord],range:DateInterval,calendar:Calendar = .current) {
        var totals:[Date:Double]=[:], source:[Session.Origin:(Int,Double)]=[:]
        var heatmap=Array(repeating:Array(repeating:0.0,count:24),count:7)
        var histogram=Array(repeating:0,count:6)
        var sum=0.0, n=0, maximum=0.0
        let edges=[900.0,1800,3600,7200,14400]
        for record in records {
            let begin=max(record.start,range.start),end=min(record.end,range.end)
            guard end>begin else{continue}
            let length=end.timeIntervalSince(begin)
            sum += length;n+=1;maximum=max(maximum,length)
            let bucket=edges.firstIndex(where:{length<$0}) ?? 5;histogram[bucket]+=1
            let previous=source[record.origin] ?? (0,0);source[record.origin]=(previous.0+1,previous.1+length)
            var cursor=begin
            // Calendar boundaries account for repeated/skipped civil hours at DST.
            while cursor<end {
                guard let interval=calendar.dateInterval(of:.hour,for:cursor) else{break}
                let next=min(interval.end,end)
                guard next>cursor else{break}
                let seconds=next.timeIntervalSince(cursor)
                let day=calendar.startOfDay(for:cursor)
                totals[day,default:0]+=seconds
                let weekday=(calendar.component(.weekday,from:cursor)+5)%7
                let hour=calendar.component(.hour,from:cursor)
                heatmap[weekday][hour]+=seconds
                cursor=next
            }
        }
        total=sum;count=n;longest=maximum;heat=heatmap;lengths=histogram
        var rows=[DayBucket](), day=calendar.startOfDay(for:range.start)
        while day<range.end {
            rows.append(DayBucket(date:day,seconds:totals[day] ?? 0))
            guard let next=calendar.date(byAdding:.day,value:1,to:day),next>day else{break}
            day=next
        }
        days=rows
        origins=Session.Origin.allCases.map{let v=source[$0] ?? (0,0);return OriginBucket(origin:$0,count:v.0,seconds:v.1)}
    }
}
