import SwiftUI
import AppKit
import MelatoninCore
import MelatoninDisks

func L(_ key:String)->String { Bundle.main.localizedString(forKey:key,value:key,table:nil) }
func T(_ key:String)->Text { Text(verbatim:L(key)) }
func fmt(_ key:String,_ args:CVarArg...)->String { String(format:L(key),arguments:args) }
private func displayOnlyVolumeRow(_ volume:MountedVolumeObservation) -> some View {
    HStack(alignment:.firstTextBaseline,spacing:6) {
        Image(systemName:volume.network ? "network" : "externaldrive")
        VStack(alignment:.leading,spacing:2) {
            Text(verbatim:volume.name).fixedSize(horizontal:false,vertical:true).help(volume.name)
            Text(verbatim:L(volume.network ? "disk.network.observe" : "disk.protected.observe"))
                .font(.caption).foregroundStyle(.secondary)
        }
        Spacer(minLength:0)
    }.font(.caption)
}

@MainActor private struct DiskStatusScene:Scene {
    @ObservedObject var disks:DiskController
    var body:some Scene {
        MenuBarExtra(L("disks"),systemImage:"externaldrive",isInserted:Binding(
            get:{disks.shouldShowSeparateIcon},
            set:{if !$0 && disks.shouldShowSeparateIcon {disks.showSeparateIcon=false}})) {
            DiskStatusMenu(disks:disks)
        }.menuBarExtraStyle(.menu)
    }
}
// The system's native .menu style sizes itself from NSMenuItem titles, not
// SwiftUI frame limits. Bound actual title strings before handing them to it.
// Keep the unabridged text for accessibility and explicit confirmation.
@MainActor enum DiskStatusPresentation {
    static let maximumTitleWidth:CGFloat=250

    static func titleWidth(_ title:String)->CGFloat {
        (title as NSString).size(withAttributes:[.font:NSFont.menuFont(ofSize:0)]).width
    }
    static func compactTitle(_ full:String)->String {
        let singleLine=full.split(whereSeparator:{ $0.isNewline }).joined(separator:" ")
        guard titleWidth(singleLine)>maximumTitleWidth else{return singleLine}
        let chars=Array(singleLine)
        var low=0, high=chars.count, best="…"
        while low<=high {
            let n=(low+high)/2
            let leading=(n+1)/2, trailing=n/2
            let candidate=String(chars.prefix(leading))+"…"+String(chars.suffix(trailing))
            if titleWidth(candidate)<=maximumTitleWidth {
                best=candidate;low=n+1
            } else {high=n-1}
        }
        return best
    }
    static func detailAlert(_ notice:DiskMenuNotice)->NSAlert {
        let alert=NSAlert()
        alert.alertStyle = .warning
        alert.messageText=L(notice.summaryKey)
        alert.informativeText=notice.detailKeys.map{L($0)}.joined(separator:"\n\n")
        alert.addButton(withTitle:L("disk.status.close"))
        return alert
    }
    static func showDetails(_ notice:DiskMenuNotice) {
        // This action only presents information. In particular it never
        // acknowledges unknown operations, refreshes or retries a disconnect.
        NSApp.activate(ignoringOtherApps:true)
        _=detailAlert(notice).runModal()
    }
    static func confirmIfAbbreviated(_ full:String,compact:String)->Bool {
        guard full != compact else{return true}
        let alert=NSAlert()
        alert.alertStyle = .warning
        alert.messageText=L("disk.disconnect")
        alert.informativeText=full
        // Default to cancellation when the menu could not show the full name.
        alert.addButton(withTitle:L("disk.status.cancel"))
        alert.addButton(withTitle:L("disk.disconnect"))
        NSApp.activate(ignoringOtherApps:true)
        return alert.runModal() == .alertSecondButtonReturn
    }
}
@MainActor struct DiskStatusMenu:View {
    @ObservedObject var disks:DiskController
    private var notice:DiskMenuNotice {
        DiskMenuNotice(failed:disks.networkFailed || !disks.failed.isEmpty,
                       localUnknown: !disks.unknown.isEmpty,networkUnknown: !disks.networkUnknown.isEmpty)
    }
    var body:some View {
        ForEach(disks.volumes){volume in
            let full=fmt("disk.disconnect.one",volume.name)
            let title=DiskStatusPresentation.compactTitle(full)
            Button {
                if DiskStatusPresentation.confirmIfAbbreviated(full,compact:title),disks.volumes.contains(volume) {
                    disks.disconnectLocal(volume.id)
                }
            } label:{Label(title,systemImage:"eject")}
                .help(full).accessibilityHint(Text(verbatim:full))
                .disabled(disks.busy || disks.unknown.contains(volume.id))
        }
        ForEach(disks.networkVolumes){volume in
            let full=fmt("disk.disconnect.one",volume.name)
            let title=DiskStatusPresentation.compactTitle(full)
            Button {
                if DiskStatusPresentation.confirmIfAbbreviated(full,compact:title) {
                    disks.disconnectNetwork(volume)
                }
            } label:{Label(title,systemImage:"network")}
                .help(full).accessibilityHint(Text(verbatim:full))
                .disabled(disks.networkBusy || disks.networkUnknown.contains(volume.id))
        }
        ForEach(disks.displayOnlyVolumes){volume in
            let full=volume.name+" · "+L(volume.network ? "disk.network.observe" : "disk.protected.observe")
            Button {} label:{Text(verbatim:DiskStatusPresentation.compactTitle(full))}
                .help(full).accessibilityHint(Text(verbatim:full)).disabled(true)
        }
        if disks.volumes.isEmpty && disks.networkVolumes.isEmpty && disks.displayOnlyVolumes.isEmpty {T("disk.status.none")}
        Divider()
        Button(L("refresh")){disks.refresh()}
        if !disks.pending.isEmpty {Button(L("disk.mount")){disks.mountPending()}.disabled(disks.busy)}
        if notice.hasIssue {
            let n=notice
            Button {DiskStatusPresentation.showDetails(n)} label:{
                Label(L(n.actionKey),systemImage:"exclamationmark.triangle")
            }.help(L(n.summaryKey))
        }
    }
}
@MainActor private func diskPolicyPicker(_ id:String,name:String,disks:DiskController) -> some View {
    Picker(L("disk.disconnect.policy"),selection:Binding(get:{disks.policy(id)},set:{disks.setPolicy($0,for:id)})){
        T("disk.policy.manual").tag(VolumeDisconnectPolicy.manual)
        T("disk.policy.system").tag(VolumeDisconnectPolicy.systemSleep)
        T("disk.policy.display").tag(VolumeDisconnectPolicy.displaySleep)
        T("disk.policy.both").tag(VolumeDisconnectPolicy.systemOrDisplaySleep)
    }.labelsHidden().frame(maxWidth:220)
        .accessibilityLabel(Text(verbatim:fmt("disk.policy.for",name)))
}
/// A volume's identity has its own full-width line. Never let a long
/// mount name compete horizontally with its policy/eject control.
@MainActor private struct DiskSettingsRow<Identity:View,Policy:View>:View {
    let name:String
    let busy:Bool
    let disconnect:()->Void
    let identity:Identity
    let policy:Policy
    init(name:String,busy:Bool,disconnect:@escaping()->Void,@ViewBuilder identity:()->Identity,@ViewBuilder policy:()->Policy){
        self.name=name;self.busy=busy;self.disconnect=disconnect
        self.identity=identity();self.policy=policy()
    }
    var body:some View {
        VStack(alignment:.leading,spacing:6){
            identity
                .fixedSize(horizontal:false,vertical:true)
                .frame(maxWidth:.infinity,alignment:.leading)
                .help(name)
            ViewThatFits(in:.horizontal){
                HStack(spacing:8){
                    policy
                    Spacer(minLength:4)
                    eject
                }
                VStack(alignment:.leading,spacing:6){
                    policy
                    eject
                }
            }
        }
        .padding(.vertical,3)
    }
    private var eject:some View {
        Button(action:disconnect){Label(L("disk.disconnect"),systemImage:"eject")}
            .disabled(busy)
            .help(fmt("disk.disconnect.one",name))
            .accessibilityLabel(Text(verbatim:fmt("disk.disconnect.one",name)))
    }
}
#if !MELATONIN_SCREENSHOTS
@MainActor final class AutomationDelegate:NSObject,NSApplicationDelegate {
    static weak var model:Model?
    func application(_ application:NSApplication,open urls:[URL]) {
        for url in urls.prefix(8) {Self.model?.handleAutomation(url)}
    }
}
@main @MainActor struct MelatoninApp:App {
    @NSApplicationDelegateAdaptor(AutomationDelegate.self) private var automationDelegate
    @StateObject private var model:Model
    init(){let m=Model();_model=StateObject(wrappedValue:m);AutomationDelegate.model=m}
    var body:some Scene {
        MenuBarExtra {
            Panel(model:model, anchorsWindow:true)
                .environmentObject(model.disks)
        } label: {
            HStack(spacing:4) {
                Image(systemName:model.session == nil ? model.icon : "sun.max.fill")
                    .opacity(model.session == nil && model.dimInactiveIcon ? 0.5 : 1)
                if model.showTime,let left=model.session?.remaining(at:model.now) { Text(model.shortTime ? compactTime(left) : time(left)).monospacedDigit() }
            }.accessibilityLabel(model.session==nil ? L("idle") : L("active"))
        }.menuBarExtraStyle(.window)
        DiskStatusScene(disks:model.disks)
        Window(L("settings"),id:"settings") {
            SettingsScreen(model:model).environmentObject(model.disks)
                .frame(minWidth:680,minHeight:460)
                .background(SettingsWindowBridge())
        }.defaultSize(width:960,height:700)
         .windowResizability(.automatic)
    }
}
#endif
struct SettingsWindowBridge:NSViewRepresentable {
    func makeNSView(context:Context)->NSView { ConfiguringView() }
    func updateNSView(_ nsView:NSView,context:Context) {}
    final class ConfiguringView:NSView {
        override func viewDidMoveToWindow(){super.viewDidMoveToWindow();guard let w=window else{return};w.styleMask.insert(.resizable);w.collectionBehavior.remove(.fullScreenAuxiliary);w.collectionBehavior.insert(.fullScreenPrimary);w.setFrameAutosaveName("Melatonin.Settings")}
    }
}
func compactTime(_ seconds:TimeInterval)->String { let n=max(0,Int(seconds.rounded(.up))); if n>0 && n<60 {return "<0:01"};return String(format:"%02d:%02d",n/3600,(n%3600)/60) }
func time(_ seconds:TimeInterval)->String {
    let n=max(0,Int(seconds.rounded(.up)))
    return String(format:"%02d:%02d:%02d",n/3600,(n%3600)/60,n%60)
}

@MainActor final class PanelDisclosure:ObservableObject {
    @Published var custom=false
    @Published var disks=false
    @Published var timer=true
    @Published var options=true
}
private struct MenuBodyHeight:PreferenceKey {
    static let defaultValue:CGFloat=0
    static func reduce(value:inout CGFloat,nextValue:()->CGFloat) { value=max(value,nextValue()) }
}
private struct MenuHeaderHeight:PreferenceKey {
    static let defaultValue:CGFloat=0
    static func reduce(value:inout CGFloat,nextValue:()->CGFloat) { value=max(value,nextValue()) }
}
@MainActor struct Panel:View {
    @ObservedObject var model:Model
    @EnvironmentObject var disks:DiskController
    @SwiftUI.Environment(\.openWindow) private var openWindow
    @State private var length=30.0
    @State private var until=Date().addingTimeInterval(3600)
    @StateObject private var disclosure:PanelDisclosure
    @State private var confirmUnmount=false
    @State private var availableHeight:CGFloat=640
    @State private var naturalBodyHeight:CGFloat=360
    @State private var headerHeight:CGFloat=26
    private let anchorsWindow:Bool
    private let fixtureHeightLimit:CGFloat?

    init(model:Model, anchorsWindow:Bool=false, disclosure:PanelDisclosure?=nil, fixtureHeightLimit:CGFloat?=nil) {
        self.model=model
        self.anchorsWindow=anchorsWindow
        self.fixtureHeightLimit=fixtureHeightLimit
        _disclosure=StateObject(wrappedValue:disclosure ?? PanelDisclosure())
    }
    private var viewportHeight:CGFloat {
        let limit=fixtureHeightLimit.map{min($0,availableHeight)} ?? availableHeight
        return CGFloat(MenuPanelGeometry.viewportHeight(naturalHeight:Double(naturalBodyHeight),
                           maximumContentHeight:Double(limit),headerHeight:Double(headerHeight)))
    }

    // The full height is an explicit value, not just a width/scroll view
    // ideal size. MenuBarExtra can retain the previously expanded host
    // frame even though its SwiftUI body has already collapsed.
    private var desiredContentHeight:CGFloat {
        CGFloat(MenuPanelGeometry.panelContentHeight(viewportHeight:Double(viewportHeight),headerHeight:Double(headerHeight)))
    }

    // Disclosure transitions change the native status-window frame. Apply a
    // single synchronous, non-animated layout transaction so the compositor
    // does not retain a previous larger window extent during collapse.
    private func withoutResizeAnimation(_ binding:Binding<Bool>)->Binding<Bool> {
        Binding(get:{binding.wrappedValue},set:{value in
            var transaction=Transaction(animation:nil)
            transaction.disablesAnimations=true
            withTransaction(transaction){binding.wrappedValue=value}
        })
    }
    private func updateWithoutResizeAnimation(_ update:()->Void) {
        var transaction=Transaction(animation:nil)
        transaction.disablesAnimations=true
        withTransaction(transaction,update)
    }
    private func row(_ title:String, action:@escaping ()->Void)->some View {
        Button(action:action) {
            HStack {T(title);Spacer()}.padding(.vertical,4).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func expandable<Title:View,Content:View>(_ expanded:Binding<Bool>,id:String,
                                                    @ViewBuilder label:()->Title,
                                                    @ViewBuilder content:()->Content)->some View {
        VStack(alignment:.leading,spacing:0) {
            Button {
                withoutResizeAnimation(expanded).wrappedValue = !expanded.wrappedValue
            } label:{
                HStack(spacing:6) {
                    Image(systemName:expanded.wrappedValue ? "chevron.down":"chevron.right")
                        .font(.system(size:10,weight:.semibold))
                        .frame(width:12).accessibilityHidden(true)
                    label().frame(maxWidth:.infinity,alignment:.leading)
                }
                .padding(.vertical,4)
                .frame(maxWidth:.infinity,alignment:.leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(T(expanded.wrappedValue ? "menu.expanded":"menu.collapsed"))
            .accessibilityIdentifier(id)
            if expanded.wrappedValue {content()}
        }
        .frame(maxWidth:.infinity,alignment:.leading)
    }
    private func menuLabel(_ title:String)->some View {
        HStack {T(title);Spacer(minLength:0)}
            .frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,3)
            .contentShape(Rectangle())
    }
    private func presets(_ title:String,_ values:[Int],factor:Int,unit:String)->some View {
        Menu {
            ForEach(values,id:\.self) {n in
                Button("\(n) "+L(unit)) {model.start(minutes:Double(n*factor))}
            }
        } label: {
            menuLabel(title)
        }.menuStyle(.borderlessButton).frame(maxWidth:.infinity,alignment:.leading)
    }
    private func recordTime(_ date:Date)->String {
        date.formatted(date:.omitted,time:.shortened)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:7) {
                T(model.session == nil ? "idle":"active").font(.headline)
                Button{model.toggle()}label:{
                    Image(systemName:model.session == nil ? "play.circle.fill":"stop.circle.fill").font(.title3)
                }.buttonStyle(.plain)
                    .accessibilityLabel(L(model.session == nil ? "start":"end"))
                    .accessibilityIdentifier("menu.session.toggle")
                Spacer()
                if let s=model.session { T("origin."+s.origin.rawValue).font(.caption).foregroundStyle(.secondary) }
                else { T("origin.manual").font(.caption).foregroundStyle(.secondary) }
            }
            .background(GeometryReader{proxy in Color.clear.preference(key:MenuHeaderHeight.self,value:proxy.size.height)})
            .accessibilityIdentifier("menu.session.header")
            // The start/stop header is pinned. Only the body scrolls when the
            // expanded controls cannot fit below the menu bar.
            ScrollView(.vertical) {
                VStack(alignment:.leading,spacing:9) {
                    if let s=model.session {
                        if let name=model.appSessionName {
                            Label(fmt("app.session.active",name),systemImage:"app").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        expandable($disclosure.timer,id:"menu.active.timer") { 
                            HStack {T("remaining").foregroundStyle(.secondary);Spacer();Text(s.remaining(at:model.now).map(time) ?? "∞").monospacedDigit()}
                        } content: {
                            VStack(alignment:.leading,spacing:8) {
                                HStack {
                                    Slider(value:Binding(get:{length},set:{length=($0/5).rounded()*5}),in:5...720).accessibilityLabel(L("menu.custom.duration"))
                                    Text("\(Int(length)) "+L("min")).monospacedDigit().font(.caption)
                                }
                                HStack(spacing:5) {
                                    Button(L("min.minus")){model.addTime(-15)}.disabled(s.end==nil)
                                    Button(L("set.timer")){model.setTimer(length)}.buttonStyle(.borderedProminent)
                                    Button(L("indefinite")){model.setTimer(0)}
                                }.controlSize(.small)
                            }.padding(.top,5)
                        }.padding(9).background(.quaternary,in:RoundedRectangle(cornerRadius:8))
                        expandable($disclosure.options,id:"menu.active.options") {T("menu.options")} content: {
                            VStack(alignment:.leading,spacing:8) {
                                Toggle(L("keep.display"),isOn:Binding(get:{model.session?.keepDisplay ?? false},set:{model.setDisplay($0)})).toggleStyle(.switch).controlSize(.small)
                                row("display.off"){model.turnDisplayOff()}
                            }.padding(.top,6)
                        }.padding(9).background(.quaternary,in:RoundedRectangle(cornerRadius:8))
                    } else if let last=model.history.last {
                        VStack(alignment:.leading,spacing:3) {
                            Text(fmt("menu.last.session",time(last.duration))).font(.callout.weight(.medium)).monospacedDigit()
                            Text(recordTime(last.start)+" – "+recordTime(last.end)).font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
                            .background(.quaternary,in:RoundedRectangle(cornerRadius:8))
                            .accessibilityIdentifier("menu.last.session")
                    }
                    if !model.issue.isEmpty {T(model.issue).foregroundStyle(.orange).font(.caption)}
                    Divider()
                    T("new.session").font(.caption).foregroundStyle(.secondary)
                    row("indefinite"){model.start(minutes:0)}
                        .accessibilityIdentifier("menu.start.indefinite")
                    presets("minutes",[5,10,15,20,30,45],factor:1,unit:"min")
                        .accessibilityIdentifier("menu.start.minutes")
                    presets("hours",[1,2,3,4,6,8,12],factor:60,unit:"hr")
                        .accessibilityIdentifier("menu.start.hours")
                    expandable($disclosure.custom,id:"menu.start.other") {T("menu.other")} content: {
                        VStack(alignment:.leading,spacing:8) {
                            HStack {
                                Stepper(value:$length,in:5...720,step:5) {Text("\(Int(length)) "+L("min")).monospacedDigit()}
                                Button(L("start")){model.start(minutes:length)}
                            }
                            DatePicker(L("until"),selection:$until,displayedComponents:[.date,.hourAndMinute])
                                .datePickerStyle(.compact)
                            Button(L("start.until")){model.start(minutes:until.timeIntervalSinceNow/60)}.disabled(until<=model.now)
                        }.padding(.top,6)
                    }
                    Menu {
                        let targets=model.runningAppTargets()
                        if targets.isEmpty {T("app.none.running")}
                        else {ForEach(targets) {target in Button(target.name){model.startUntilApp(target)}}}
                    } label:{menuLabel("app.until.quit")}
                    .menuStyle(.borderlessButton).frame(maxWidth:.infinity,alignment:.leading).accessibilityIdentifier("menu.start.app")
                    if disks.moduleEnabled {
                        Divider()
                        expandable($disclosure.disks,id:"menu.disks") {Label(L("disks"),systemImage:"externaldrive")} content: {
                            VStack(alignment:.leading,spacing:7) {
                                if disks.volumes.isEmpty && disks.networkVolumes.isEmpty && disks.displayOnlyVolumes.isEmpty {
                                    T("disk.none").font(.caption).foregroundStyle(.secondary)
                                }
                                ForEach(disks.volumes) { v in
                                    Label(v.name, systemImage:"externaldrive").font(.caption)
                                }
                                ForEach(disks.networkVolumes) { v in
                                    Label(v.name,systemImage:"network").font(.caption)
                                }
                                ForEach(disks.displayOnlyVolumes) { v in
                                    displayOnlyVolumeRow(v)
                                }
                                Button(L("refresh")){disks.refresh()}
                                Button(L("disk.unmount")){confirmUnmount=true}.disabled(disks.busy || disks.selected.isEmpty)
                                Button(L("disk.mount")){disks.mountPending()}.disabled(disks.busy || disks.pending.isEmpty)
                                if disks.busy {ProgressView().controlSize(.small)}
                                if !disks.unknown.isEmpty {T("disk.unknown").foregroundStyle(.orange).font(.caption)}
                                if !disks.failed.isEmpty {T("disk.error").foregroundStyle(.orange).font(.caption)}
                            }.padding(.top,6)
                        }
                            .confirmationDialog(L("disk.confirm"),isPresented:$confirmUnmount,titleVisibility:.visible) {
                                Button(L("disk.unmount")){disks.unmountSelected()}
                            } message:{T("disk.safety")}
                    }
                    if model.pauseTriggers {
                        row("resume"){model.resumeTriggers()}.foregroundStyle(.orange)
                    } else if !model.triggers.isEmpty {
                        Menu {
                            ForEach([10,30,60,120],id:\.self){n in Button("\(n) "+L("min")){model.pause(forMinutes:Double(n))}}
                            Button(L("indefinite")){model.pause(forMinutes:nil)}
                        } label:{menuLabel("pause")}
                        .menuStyle(.borderlessButton).frame(maxWidth:.infinity,alignment:.leading)
                    }
                    Divider()
                    row("menu.settings"){openWindow(id:"settings");NSApp.activate(ignoringOtherApps:true)}.keyboardShortcut(",")
                    Divider()
                    row("menu.about") {NSApp.activate(ignoringOtherApps:true);NSApp.orderFrontStandardAboutPanel(nil)}
                    Menu {
                        Button(L("menu.guide")){if let u=URL(string:"https://github.com/zel0th/Melatonin#readme"){NSWorkspace.shared.open(u)}}
                        Button(L("menu.report")){if let u=URL(string:"https://github.com/zel0th/Melatonin/issues"){NSWorkspace.shared.open(u)}}
                    } label:{menuLabel("menu.help")}
                    .menuStyle(.borderlessButton).frame(maxWidth:.infinity,alignment:.leading)
                    Divider()
                    row("quit"){model.end(suppress:false);NSApp.terminate(nil)}.keyboardShortcut("q")
                }
                .frame(maxWidth:.infinity,alignment:.leading)
                .fixedSize(horizontal:false,vertical:true)
                .background(GeometryReader{proxy in Color.clear.preference(key:MenuBodyHeight.self,value:proxy.size.height)})
            }
            .frame(height:viewportHeight)
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(.top)
            .accessibilityIdentifier("menu.scroll.body")
        }
        .padding(13)
        .frame(width:310,height:desiredContentHeight,alignment:.topLeading)
        .fixedSize(horizontal:false,vertical:true)
        .onAppear {model.setMenuVisible(true)}
        .onDisappear {model.setMenuVisible(false)}
        .onPreferenceChange(MenuBodyHeight.self){height in
            if height.isFinite && height>0 && abs(height-naturalBodyHeight)>0.5 {updateWithoutResizeAnimation{naturalBodyHeight=height}}
        }
        .onPreferenceChange(MenuHeaderHeight.self){height in
            if height.isFinite && height>0 && abs(height-headerHeight)>0.5 {updateWithoutResizeAnimation{headerHeight=height}}
        }
        .background {
            if anchorsWindow {
                MenuWindowAnchor(desiredContentHeight:desiredContentHeight){height in
                    if height.isFinite && height>0 && abs(height-availableHeight)>0.5 {updateWithoutResizeAnimation{availableHeight=height}}
                }.allowsHitTesting(false)
            }
        }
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
    @State private var section:SectionID?
    init(model:Model, initialSection:SectionID = .general) { self.model=model; _section=State(initialValue:initialSection) }
    @State private var search=""
    @State private var confirmDelete=false
    @State private var confirmUnmount=false
    @State private var until=Date().addingTimeInterval(3600)
    var visible:[SectionID] { SectionID.allCases.filter{($0 != .disks || disks.moduleEnabled) && (search.isEmpty || L("section."+$0.rawValue).localizedCaseInsensitiveContains(search))} }
    var body:some View {
        NavigationSplitView {
            List(selection:$section) {
                ForEach(visible){s in Label(L("section."+s.rawValue),systemImage:s.icon).tag(s)}
            }.listStyle(.sidebar)
                .frame(minWidth:225,idealWidth:245,maxWidth:320)
                .navigationSplitViewColumnWidth(min:225,ideal:245,max:320)
                .searchable(text:$search,placement:.sidebar,prompt:L("search"))
        } detail: {
            Form {
                content(section ?? .general)
            }.formStyle(.grouped)
                .navigationTitle(L("section."+(section ?? .general).rawValue))
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.onAppear {disks.refresh()}
            .onChange(of:disks.moduleEnabled){ _, enabled in model.registerHotKeys(); if !enabled && section == .disks {section = .extensions} }
    }
    @ViewBuilder func content(_ s:SectionID)->some View {
        switch s {
        case .general:
            Section {
                Toggle(L("login"),isOn:Binding(get:{model.launchAtLogin},set:{model.login($0)}))
                Toggle(L("launch.session"),isOn:$model.startOnLaunch)
                Toggle(L("wake.session"),isOn:$model.startOnWake)
                T("login.help").foregroundStyle(.secondary).font(.caption)
                
                Button(L("settings.power")) { if let url=URL(string:"x-apple.systempreferences:com.apple.Battery-Settings.extension"){NSWorkspace.shared.open(url)} }
            } header:{T("general.start")}
            Section {
                Toggle(L("links.enable"),isOn:$model.allowLinks)
                Toggle(L("links.start"),isOn:$model.allowLinkStart).disabled(!model.allowLinks)
                T("links.help").font(.caption).foregroundStyle(.secondary)
                Text("melatonin://start?minutes=60").font(.caption.monospaced()).textSelection(.enabled)
                Text("melatonin://signal?name=work&ttl=60").font(.caption.monospaced()).textSelection(.enabled)
            } header:{T("links.section")}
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
                Toggle(L("sleep.end"),isOn:$model.endOnSleep)
                Toggle(L("switch.end"),isOn:$model.endOnUserSwitch)
                Toggle(L("battery.stop"),isOn:$model.stopOnBattery)
                Toggle(L("power.low"),isOn:$model.pauseLowPower)
                Toggle(L("power.heat"),isOn:$model.thermalGuard)
                HStack {T("battery.threshold");Spacer();Slider(value:$model.lowBattery,in:5...50,step:5);Text("\(Int(model.lowBattery))%").monospacedDigit()}
            } header:{T("power")}
        case .triggers:
            Toggle(L("pause"),isOn:$model.pauseTriggers)
            Menu(L("pause.time")) { ForEach([10,30,60,120],id:\.self) {n in Button("\(n) "+L("min")){model.pause(forMinutes:Double(n))}};Button(L("indefinite")){model.pause(forMinutes:nil)};Button(L("resume")){model.resumeTriggers()} }
            if let date=model.pauseUntil,model.pauseTriggers{Text(date.formatted(date:.omitted,time:.shortened)).foregroundStyle(.secondary)}
            T("triggers.help").font(.caption).foregroundStyle(.secondary)
            ForEach($model.triggers){$rule in
                Section {
                    Toggle(L("enabled"),isOn:$rule.enabled)
                    TextField(L("name"),text:$rule.name)
                    Picker(L("condition"),selection:$rule.kind){ForEach(Trigger.Kind.allCases,id:\.self){k in T("rule."+k.rawValue).tag(k)}}
                    if [.runningApp,.frontmostApp,.mountedVolume,.idle,.schedule,.signal].contains(rule.kind) {
                        TextField(L(rule.kind == .schedule ? "rule.hours" : rule.kind == .idle ? "min" : rule.kind == .signal ? "signal.name" : "value"),text:$rule.value)
                    }
                    if rule.kind == .runningApp || rule.kind == .frontmostApp {Button(L("choose.app")){model.chooseApp(for:rule.id)}}
                    if rule.kind == .mountedVolume {
                        Menu(L("disk.choose")) {ForEach(disks.volumes){v in Button(v.name){rule.value=v.id}}}
                    }
                    if !rule.additionalConditions.isEmpty {
                        Picker(L("match.mode"),selection:$rule.matchMode){T("match.all").tag(Trigger.MatchMode.all);T("match.any").tag(Trigger.MatchMode.any)}
                    }
                    ForEach($rule.additionalConditions){$condition in
                        VStack(alignment:.leading,spacing:6){
                            HStack{Picker(L("condition"),selection:$condition.kind){ForEach(Trigger.Kind.allCases,id:\.self){k in T("rule."+k.rawValue).tag(k)}};Button(role:.destructive){rule.additionalConditions.removeAll{$0.id==condition.id}}label:{Image(systemName:"minus.circle")}.buttonStyle(.borderless).accessibilityLabel(L("delete.condition"))}
                            if [.runningApp,.frontmostApp,.mountedVolume,.idle,.schedule,.signal].contains(condition.kind){TextField(L(condition.kind == .schedule ? "rule.hours" : condition.kind == .idle ? "min" : condition.kind == .signal ? "signal.name":"value"),text:$condition.value)}
                            if condition.kind == .runningApp || condition.kind == .frontmostApp {Button(L("choose.app")){model.chooseApp(for:rule.id,conditionID:condition.id)}}
                            if condition.kind == .mountedVolume {Menu(L("disk.choose")){ForEach(disks.volumes){v in Button(v.name){condition.value=v.id}}}}
                        }.padding(.vertical,4)
                    }
                    Button{rule.additionalConditions.append(TriggerCondition())}label:{Label(L("add.condition"),systemImage:"plus")}.disabled(rule.additionalConditions.count>=15)
                    Toggle(L("keep.display"),isOn:$rule.keepDisplay)
                    Button(role:.destructive){model.triggers.removeAll{$0.id==rule.id}}label:{T("delete")}
                } header:{Text(rule.name.isEmpty ? L("condition"):rule.name)}
            }
            Button {var r=Trigger();r.name=L("new.trigger");model.triggers.append(r)} label:{Label(L("new.trigger"),systemImage:"plus")}
        case .disks:
            Section {
                Toggle(L("disk.separateIcon"),isOn:$disks.showSeparateIcon)
                Toggle(L("disk.remount.local"),isOn:$disks.remount)
                HStack{T("disk.delay");Spacer();Stepper("\(Int(disks.delay)) "+L("sec"),value:$disks.delay,in:1...60)}
                T("disk.safety").foregroundStyle(.secondary).font(.caption)
            } header:{T("disk.policy")}
            Section {
                if disks.volumes.isEmpty && disks.networkVolumes.isEmpty && disks.displayOnlyVolumes.isEmpty {T("disk.none").foregroundStyle(.secondary)}
                ForEach(disks.volumes) {v in
                    DiskSettingsRow(name:v.name,busy:disks.busy || disks.unknown.contains(v.id),
                                    disconnect:{disks.disconnectLocal(v.id)}) {
                        Toggle(isOn:Binding(get:{disks.selected.contains(v.id)},set:{if $0 {disks.selected.insert(v.id)} else {disks.selected.remove(v.id)}})) {
                            Label(v.name,systemImage:"externaldrive").lineLimit(nil).fixedSize(horizontal:false,vertical:true)
                        }
                        .help(L("disk.batch.select"))
                        .accessibilityLabel(Text(verbatim:fmt("disk.batch.select.one",v.name)))
                    } policy:{
                        diskPolicyPicker(v.id,name:v.name,disks:disks)
                    }
                }
                ForEach(disks.networkVolumes) {v in
                    DiskSettingsRow(name:v.name,busy:disks.networkBusy || disks.networkUnknown.contains(v.id),
                                    disconnect:{disks.disconnectNetwork(v)}) {
                        Label(v.name,systemImage:"network").lineLimit(nil).fixedSize(horizontal:false,vertical:true)
                    } policy:{
                        diskPolicyPicker(v.id,name:v.name,disks:disks)
                    }
                }
                ForEach(disks.displayOnlyVolumes) {v in displayOnlyVolumeRow(v)}
                T("disk.network.policy.help").foregroundStyle(.secondary).font(.caption)
                if disks.networkBusy {ProgressView().controlSize(.small)}
                if disks.networkFailed {T("disk.error").foregroundStyle(.orange)}
                if !disks.networkUnknown.isEmpty {
                    T("disk.network.unknown").foregroundStyle(.orange)
                    Button(L("disk.acknowledge")) {
                        for id in Array(disks.networkUnknown) {disks.acknowledgeNetwork(id)}
                    }.disabled(disks.networkBusy)
                }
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
            ForEach(ShortcutAction.allCases.filter{disks.moduleEnabled || ($0 != .unmount && $0 != .mount)}){a in HStack {T("shortcut."+a.rawValue);Spacer();Recorder(value:model.hotkeys[a.rawValue]){v in if let v=v{model.hotkeys[a.rawValue]=v}else{model.hotkeys.removeValue(forKey:a.rawValue)}}.frame(width:165)}}
            if !model.issue.isEmpty {T(model.issue).foregroundStyle(.orange)}
        case .appearance:
            Toggle(L("show.time"),isOn:$model.showTime)
            Toggle(L("icon.dim"),isOn:$model.dimInactiveIcon)
            Toggle(L("time.compact"),isOn:$model.shortTime)
            Picker(L("menu.icon"),selection:$model.icon){ForEach(["moon.zzz","moon","cup.and.saucer","power","bolt.horizontal"],id:\.self){i in Label(L("icon."+i),systemImage:i).tag(i)}}
            T("appearance.help").font(.caption).foregroundStyle(.secondary)
        case .notifications:
            Toggle(L("notification.session"),isOn:Binding(get:{model.allowNotifications},set:{model.notifications($0)}))
        case .extensions:
            T("extensions.help")
            Section {
                HStack {Label(L("disk.module"),systemImage:"externaldrive.badge.checkmark");Spacer();Toggle(L("enabled"),isOn:Binding(get:{disks.moduleEnabled},set:{disks.enableModule($0)})).labelsHidden().disabled(disks.moduleEnabled && !disks.canDisable)}
                T("disk.module.help").font(.caption).foregroundStyle(.secondary)
                if disks.moduleEnabled {Button(L("disk.module.settings")){section = .disks}}
                if disks.moduleEnabled && !disks.canDisable {T("disk.module.locked").foregroundStyle(.orange).font(.caption)}
            } header:{T("disk.module")}
            Button(L("source")){if let u=URL(string:"https://github.com/zel0th/Melatonin"){NSWorkspace.shared.open(u)}}
        case .statistics:
            StatisticsView(model:model)
            Button(L("statistics.clear"),role:.destructive){confirmDelete=true}
            .confirmationDialog(L("statistics.clear"),isPresented:$confirmDelete,titleVisibility:.visible){Button(L("delete"),role:.destructive){model.history=[]}}
        case .about:
            HStack{Image(nsImage:NSApp.applicationIconImage ?? NSImage(size:NSSize(width:48,height:48))).resizable().scaledToFit().frame(width:48,height:48).accessibilityHidden(true);VStack(alignment:.leading){Text("Melatonin").font(.title);Text((Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "")+" · MIT").foregroundStyle(.secondary)}}
            T("about.text")
            Link(L("source"),destination:URL(string:"https://github.com/zel0th/Melatonin")!)
        }
    }
}
