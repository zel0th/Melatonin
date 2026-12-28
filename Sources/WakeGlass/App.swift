import SwiftUI
import AppKit
import WakeCore

func L(_ key:String)->String { Bundle.main.localizedString(forKey:key,value:key,table:nil) }
func T(_ key:String)->Text { Text(verbatim:L(key)) }
func fmt(_ key:String,_ args:CVarArg...)->String { String(format:L(key),arguments:args) }

@main @MainActor struct WakeGlassApp:App {
    @StateObject private var model=Model()
    var body:some Scene {
        MenuBarExtra {
            Panel(model:model)
                .environmentObject(model.disks)
        } label: {
            HStack(spacing:4) {
                Image(systemName:model.session == nil ? model.icon : "sun.max.fill")
                if model.showTime,let left=model.session?.remaining(at:model.now) { Text(time(left)).monospacedDigit() }
            }.accessibilityLabel(model.session==nil ? L("idle") : L("active"))
        }.menuBarExtraStyle(.window)
        Window(L("settings"),id:"settings") {
            SettingsScreen(model:model).environmentObject(model.disks)
                .frame(minWidth:760,minHeight:520)
        }.defaultSize(width:930,height:680)
    }
}
func time(_ seconds:TimeInterval)->String {
    let n=max(0,Int(seconds.rounded(.up)))
    return String(format:"%02d:%02d:%02d",n/3600,(n%3600)/60,n%60)
}

struct Panel:View {
    @ObservedObject var model:Model
    @EnvironmentObject var disks:DiskController
    @Environment(\.openWindow) private var openWindow
    @State private var length=30.0
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Image(systemName:model.session == nil ? "moon.zzz" : "sun.max.fill")
                    .foregroundStyle(model.session == nil ? Color.secondary : Color.orange)
                    .font(.title2)
                VStack(alignment:.leading,spacing:3) {
                    T(model.session == nil ? "idle":"active").font(.headline)
                    if let s=model.session { T(s.origin == .manual ? "manual":"trigger").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Button(L(model.session == nil ? "start":"end")){ model.toggle() }.buttonStyle(.borderedProminent)
            }
            if let s=model.session {
                VStack(alignment:.leading,spacing:9) {
                    HStack {T("remaining").foregroundStyle(.secondary);Spacer();Text(s.remaining(at:model.now).map(time) ?? L("indefinite")).font(.system(.title3,design:.monospaced)).monospacedDigit()}
                    HStack {
                        Button(L("min.minus")){model.addTime(-15)}.disabled(s.end==nil)
                        Button(L("min.plus")){model.addTime(15)}.disabled(s.end==nil)
                        Button(L("indefinite")){model.setTimer(0)}
                    }.controlSize(.small)
                    Toggle(L("keep.display"),isOn:Binding(get:{model.session?.keepDisplay ?? false},set:{model.setDisplay($0)}))
                }
            }
            Divider()
            T("new.session").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(L("indefinite")){model.start(minutes:0)}
                Menu(L("minutes")){ForEach([5,15,30,45],id:\.self){m in Button("\(m) "+L("min")){model.start(minutes:Double(m))}}}
                Menu(L("hours")){ForEach([1,2,3,4,8,12],id:\.self){h in Button("\(h) "+L("hr")){model.start(minutes:Double(h*60))}}}
            }
            HStack {
                Slider(value:$length,in:5...360,step:5)
                    .accessibilityLabel(L("duration"))
                Text("\(Int(length)) "+L("min")).monospacedDigit().frame(minWidth:54)
                Button(L("set.timer")){model.setTimer(length)}
            }
            Divider()
            HStack {Label(L("disks"),systemImage:"externaldrive");Spacer();Text("\(disks.volumes.count)").foregroundStyle(.secondary).monospacedDigit()}
            HStack {
                Button(L("disk.unmount")){disks.unmountSelected()}.disabled(disks.busy || disks.selected.isEmpty)
                Button(L("disk.mount")){disks.mountPending()}.disabled(disks.busy || disks.pending.isEmpty)
            }
            if disks.busy {ProgressView().controlSize(.small)}
            if !disks.unknown.isEmpty {T("disk.unknown").foregroundStyle(.orange).font(.caption)}
            if !disks.failed.isEmpty {T("disk.error").foregroundStyle(.orange).font(.caption)}
            if !model.issue.isEmpty {T(model.issue).foregroundStyle(.orange).font(.caption)}
            Divider()
            Toggle(L("pause"),isOn:$model.pauseTriggers)
            Button(L("display.off")){model.turnDisplayOff()}
            HStack{
                Button(L("settings")+"…"){openWindow(id:"settings");NSApp.activate(ignoringOtherApps:true)}.keyboardShortcut(",")
                Spacer()
                Button(L("quit")){model.end(suppress:false); NSApp.terminate(nil)}.keyboardShortcut("q")
            }
        }.padding(16).frame(width:350)
    }
}
enum SectionID:String,CaseIterable,Identifiable {
    case general,session,triggers,disks,alive,system,hotkeys,appearance,notifications,extensions,statistics,about
    var id:String{rawValue}
    var icon:String {
        switch self{case .general:"gear";case .session:"timer";case .triggers:"bolt";case .disks:"externaldrive";case .alive:"waveform";case .system:"desktopcomputer";case .hotkeys:"command.square";case .appearance:"paintbrush";case .notifications:"bell";case .extensions:"puzzlepiece";case .statistics:"chart.bar";case .about:"info.circle"}
    }
}
struct SettingsScreen:View {
    @ObservedObject var model:Model
    @EnvironmentObject var disks:DiskController
    @State private var section:SectionID? = .general
    @State private var search=""
    @State private var confirmDelete=false
    @State private var confirmUnmount=false
    @State private var until=Date().addingTimeInterval(3600)
    var visible:[SectionID] { SectionID.allCases.filter{search.isEmpty || L("section."+$0.rawValue).localizedCaseInsensitiveContains(search)} }
    var body:some View {
        NavigationSplitView {
            List(selection:$section) {
                ForEach(visible){s in Label(L("section."+s.rawValue),systemImage:s.icon).tag(s)}
            }.listStyle(.sidebar).navigationSplitViewColumnWidth(min:185,ideal:215,max:255)
                .searchable(text:$search,placement:.sidebar,prompt:L("search"))
        } detail: {
            Form {
                content(section ?? .general)
            }.formStyle(.grouped)
                .navigationTitle(L("section."+(section ?? .general).rawValue))
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.onAppear {disks.refresh()}
    }
    @ViewBuilder func content(_ s:SectionID)->some View {
        switch s {
        case .general:
            Section {
                Toggle(L("login"),isOn:Binding(get:{model.launchAtLogin},set:{model.login($0)}))
                T("login.help").foregroundStyle(.secondary).font(.caption)
                Toggle(L("sleep.end"),isOn:$model.endOnSleep)
                Button(L("settings.power")) { if let url=URL(string:"x-apple.systempreferences:com.apple.Battery-Settings.extension"){NSWorkspace.shared.open(url)} }
            } header:{T("general.start")}
            if !model.issue.isEmpty { T(model.issue).foregroundStyle(.orange) }
        case .session:
            Section {
                Picker(L("duration"),selection:$model.duration){
                    Text(L("indefinite")).tag(0.0)
                    ForEach([5,15,30,60,120,240,480],id:\.self){n in Text("\(n) "+L("min")).tag(Double(n))}
                }
                Toggle(L("keep.display"),isOn:$model.keepDisplay)
                T("sleep.limit").foregroundStyle(.secondary).font(.caption)
                DatePicker(L("until"),selection:$until,displayedComponents:[.date,.hourAndMinute])
                Button(L("start.until")){model.start(minutes:max(0.1,until.timeIntervalSinceNow/60))}.disabled(until<=Date())
            } header:{T("section.session")}
            Section {
                Toggle(L("battery.stop"),isOn:$model.stopOnBattery)
                HStack {T("battery.threshold");Spacer();Slider(value:$model.lowBattery,in:5...50,step:5);Text("\(Int(model.lowBattery))%").monospacedDigit()}
            } header:{T("power")}
        case .triggers:
            Toggle(L("pause"),isOn:$model.pauseTriggers)
            T("triggers.help").font(.caption).foregroundStyle(.secondary)
            ForEach($model.triggers){$rule in
                Section {
                    Toggle(L("enabled"),isOn:$rule.enabled)
                    TextField(L("name"),text:$rule.name)
                    Picker(L("condition"),selection:$rule.kind){ForEach(Trigger.Kind.allCases,id:\.self){k in T("rule."+k.rawValue).tag(k)}}
                    if [.runningApp,.frontmostApp,.mountedVolume,.idle,.schedule].contains(rule.kind) {
                        TextField(L(rule.kind == .schedule ? "rule.hours" : rule.kind == .idle ? "min" : "value"),text:$rule.value)
                    }
                    if rule.kind == .runningApp || rule.kind == .frontmostApp {Button(L("choose.app")){model.chooseApp(for:rule.id)}}
                    if rule.kind == .mountedVolume {
                        Menu(L("disk.choose")) {ForEach(disks.volumes){v in Button(v.name){rule.value=v.id}}}
                    }
                    Toggle(L("keep.display"),isOn:$rule.keepDisplay)
                    Button(role:.destructive){model.triggers.removeAll{$0.id==rule.id}}label:{T("delete")}
                } header:{Text(rule.name.isEmpty ? L("condition"):rule.name)}
            }
            Button {var r=Trigger();r.name=L("new.trigger");model.triggers.append(r)} label:{Label(L("new.trigger"),systemImage:"plus")}
        case .disks:
            Section {
                Toggle(L("disk.auto"),isOn:$disks.automatic)
                Toggle(L("disk.display"),isOn:$disks.onDisplaySleep).disabled(!disks.automatic)
                Toggle(L("disk.remount"),isOn:$disks.remount)
                HStack{T("disk.delay");Spacer();Stepper("\(Int(disks.delay)) "+L("sec"),value:$disks.delay,in:1...60)}
                T("disk.safety").foregroundStyle(.secondary).font(.caption)
            } header:{T("disk.policy")}
            Section {
                if disks.volumes.isEmpty {T("disk.none").foregroundStyle(.secondary)}
                ForEach(disks.volumes) {v in Toggle(v.name,isOn:Binding(get:{disks.selected.contains(v.id)},set:{ if $0 {disks.selected.insert(v.id)} else {disks.selected.remove(v.id)} })).help(v.id)}
                Button(L("refresh")){disks.refresh()}.disabled(disks.busy)
                if !disks.unknown.isEmpty {
                    T("disk.unknown").foregroundStyle(.orange).font(.caption)
                    ForEach(disks.unknown.sorted(),id:\.self) {id in HStack {Text(id).font(.caption).textSelection(.enabled); Spacer(); Button(L("disk.acknowledge")) {disks.forgetPending(id)}.disabled(disks.busy)}}
                }
                if !disks.pending.isEmpty {
                    T("disk.pending").font(.caption).foregroundStyle(.secondary)
                    ForEach(disks.pending.sorted(),id:\.self){id in HStack {Text(id).font(.caption).textSelection(.enabled); Spacer();Button(L("forget")){disks.forgetPending(id)}}}
                }
                if disks.busy {ProgressView().controlSize(.small)}
                ForEach(disks.failed,id:\.self){name in Text(fmt("disk.failure",name)).foregroundStyle(.orange)}
                HStack{
                    Button(L("disk.unmount")){confirmUnmount=true}.disabled(disks.busy || disks.selected.isEmpty)
                    Button(L("disk.mount")){disks.mountPending()}.disabled(disks.busy || disks.pending.isEmpty)
                }
                .confirmationDialog(L("disk.confirm"),isPresented:$confirmUnmount,titleVisibility:.visible){Button(L("disk.unmount"),role:.none){disks.unmountSelected()}}message:{T("disk.safety")}
            } header:{T("disks")}
        case .alive:
            Toggle(L("alive.enable"),isOn:$model.aliveEnabled)
            Button(L("choose.file")){model.chooseAliveFile()}
            if !model.alivePath.isEmpty {Text(model.alivePath).font(.caption).textSelection(.enabled)}
            Stepper(fmt("alive.interval",Int(model.aliveInterval)),value:$model.aliveInterval,in:30...600,step:30)
            T("alive.help").font(.caption).foregroundStyle(.secondary)
            if model.aliveIssue{T("alive.error").foregroundStyle(.orange)}
        case .system:
            T("system.help").font(.caption).foregroundStyle(.secondary)
            Button(L("display.off")){model.turnDisplayOff()}
            Button(L("settings.power")){if let u=URL(string:"x-apple.systempreferences:com.apple.Battery-Settings.extension"){NSWorkspace.shared.open(u)}}
        case .hotkeys:
            T("hotkey.help").font(.caption).foregroundStyle(.secondary)
            ForEach(ShortcutAction.allCases){a in HStack {T("shortcut."+a.rawValue);Spacer();Recorder(value:model.hotkeys[a.rawValue]){v in if let v=v{model.hotkeys[a.rawValue]=v}else{model.hotkeys.removeValue(forKey:a.rawValue)}}.frame(width:165)}}
            if !model.issue.isEmpty {T(model.issue).foregroundStyle(.orange)}
        case .appearance:
            Toggle(L("show.time"),isOn:$model.showTime)
            Picker(L("menu.icon"),selection:$model.icon){ForEach(["moon.zzz","moon","cup.and.saucer","power","bolt.horizontal"],id:\.self){i in Label(L("icon."+i),systemImage:i).tag(i)}}
            T("appearance.help").font(.caption).foregroundStyle(.secondary)
        case .notifications:
            Toggle(L("notification.session"),isOn:Binding(get:{model.allowNotifications},set:{model.notifications($0)}))
        case .extensions:
            T("extensions.help")
            Button(L("source")){if let u=URL(string:"https://github.com/zel0th/WakeGlass"){NSWorkspace.shared.open(u)}}
        case .statistics:
            let total=model.history.reduce(0){$0+$1.duration}
            LabeledContent(L("statistics.sessions"),value:"\(model.history.count)")
            LabeledContent(L("statistics.total"),value:time(total))
            ForEach(Array(model.history.suffix(30).reversed())){r in LabeledContent(r.start.formatted(date:.abbreviated,time:.shortened),value:time(r.duration))}
            Button(L("statistics.clear"),role:.destructive){confirmDelete=true}
            .confirmationDialog(L("statistics.clear"),isPresented:$confirmDelete,titleVisibility:.visible){Button(L("delete"),role:.destructive){model.history=[]}}
        case .about:
            HStack{Image(systemName:"moon.zzz.fill").font(.system(size:44));VStack(alignment:.leading){Text("WakeGlass").font(.title);Text("0.1.0 · MIT").foregroundStyle(.secondary)}}
            T("about.text")
            Link(L("source"),destination:URL(string:"https://github.com/zel0th/WakeGlass")!)
        }
    }
}
