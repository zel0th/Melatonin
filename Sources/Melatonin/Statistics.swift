import SwiftUI
import Charts
import MelatoninCore

struct StatisticsView: View {
    @ObservedObject var model: Model
    @State private var days = 30
    private var statistics: Analytics {
        let c=Calendar.current
        let today=c.startOfDay(for:Date())
        let beginning=c.date(byAdding:.day,value:1-days,to:today) ?? today
        return Analytics(records:model.history,range:DateInterval(start:beginning,end:Date()),calendar:c)
    }
    struct LengthBin: Identifiable { let id: Int; let count: Int }
    var body: some View {
        let stats=statistics
        Section {
            Picker(L("stats.range"),selection:$days){
                ForEach([7,30,90,365],id:\.self) {n in Text(fmt("stats.days",n)).tag(n)}
            }
            LazyVGrid(columns:[GridItem(.adaptive(minimum:150),spacing:12)],spacing:12) {
                metric("statistics.total",time(stats.total),"clock")
                metric("statistics.sessions",String(stats.count),"number")
                metric("stats.average",time(stats.average),"timer")
                metric("stats.longest",time(stats.longest),"hourglass")
                metric("stats.activeDays","\(stats.activeDays) / \(days)","calendar")
                let triggerSecs=stats.origins.first{$0.origin == .trigger}?.seconds ?? 0
                metric("stats.triggerShare",stats.total > 0 ? String(format:"%.0f%%",triggerSecs/stats.total*100) : "—","bolt")
            }
        } header:{T("stats.overview")}
        Section {
            if stats.count==0 {T("stats.empty").foregroundStyle(.secondary)}
            else {
                Chart(stats.days) { entry in
                    BarMark(x:.value(L("stats.day"),entry.date,unit:.day),y:.value(L("stats.hours"),entry.seconds/3600))
                        .foregroundStyle(Color.accentColor.gradient)
                }.frame(height:180).chartYAxisLabel(L("stats.hours"))
            }
        } header:{T("stats.awake")}
        Section {
            ForEach(stats.origins){origin in
                HStack {T("origin."+origin.origin.rawValue);Spacer();Text(String(origin.count)).monospacedDigit();Text(time(origin.seconds)).monospacedDigit();Text(stats.total>0 ? String(format:"%.0f%%",origin.seconds/stats.total*100):"—").monospacedDigit().foregroundStyle(.secondary)}
            }
        } header:{T("stats.origins")}
        Section {
            let maximum=stats.heat.flatMap{$0}.max() ?? 0
            let weekdayNames=Calendar.current.shortStandaloneWeekdaySymbols
            let mondayFirst=Array(weekdayNames.dropFirst())+Array(weekdayNames.prefix(1))
            Grid(alignment:.leading,horizontalSpacing:3,verticalSpacing:3) {
                ForEach(0..<7,id:\.self){row in
                    GridRow {
                        Text(mondayFirst[row]).font(.caption2).foregroundStyle(.secondary).frame(width:34,alignment:.leading)
                        ForEach(0..<24,id:\.self){column in
                            let value=stats.heat[row][column]
                            RoundedRectangle(cornerRadius:3).fill(value==0 ? Color.secondary.opacity(0.12) : Color.accentColor.opacity(0.25+0.75*(maximum>0 ? value/maximum:0)))
                                .frame(minWidth:5,minHeight:13).help("\(mondayFirst[row]) \(column):00 — "+time(value))
                                .accessibilityLabel("\(mondayFirst[row]) \(column):00 "+time(value))
                        }
                    }
                }
            }.frame(maxWidth:.infinity)
        } header:{T("stats.heat")}
        Section {
            Chart(stats.lengths.enumerated().map{LengthBin(id:$0.offset,count:$0.element)}){entry in BarMark(x:.value(L("duration"),L("stats.bin."+String(entry.id))),y:.value(L("statistics.sessions"),entry.count)).foregroundStyle(Color.accentColor)}
                .frame(height:160)
        } header:{T("stats.lengths")}
    }
    private func metric(_ label:String,_ value:String,_ symbol:String)->some View {
        VStack(alignment:.leading,spacing:6){
            HStack{T(label).font(.caption).foregroundStyle(.secondary);Spacer();Image(systemName:symbol).foregroundStyle(.secondary)}
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }.padding(12).frame(maxWidth:.infinity,minHeight:74,alignment:.leading)
            .background(.secondary.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
    }
}
