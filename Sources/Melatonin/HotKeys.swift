import AppKit
import SwiftUI
import Carbon.HIToolbox

final class GlobalHotKeys {
    private var references: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    var onAction: ((ShortcutAction)->Void)?
    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, user in
            guard let user = user, let event = event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == 0x4D4C544E, id.id > 0, Int(id.id) <= ShortcutAction.allCases.count else { return OSStatus(eventNotHandledErr) }
            Unmanaged<GlobalHotKeys>.fromOpaque(user).takeUnretainedValue().onAction?(ShortcutAction.allCases[Int(id.id)-1])
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
    func replace(_ values:[String:HotKey])->Bool {
        references.forEach{UnregisterEventHotKey($0)}; references=[]
        var all=true
        for (index, action) in ShortcutAction.allCases.enumerated() {
            guard let key=values[action.rawValue] else {continue}
            var ref:EventHotKeyRef?
            let status=RegisterEventHotKey(key.keyCode,key.modifiers,EventHotKeyID(signature:0x4D4C544E,id:UInt32(index+1)),GetApplicationEventTarget(),0,&ref)
            if status==noErr,let r=ref {references.append(r)} else {all=false}
        }
        return all
    }
    deinit { references.forEach{UnregisterEventHotKey($0)}; if let h=handler{RemoveEventHandler(h)} }
}
struct Recorder: NSViewRepresentable {
    var value: HotKey?
    var changed: (HotKey?)->Void
    func makeNSView(context:Context)->CaptureField { CaptureField(frame: .zero) }
    func updateNSView(_ view:CaptureField,context:Context) {view.current=value;view.changed=changed;view.refresh()}
}
final class CaptureField:NSButton {
    var current:HotKey?
    var changed:((HotKey?)->Void)?
    private var capturing=false
    override init(frame:NSRect) {
        super.init(frame:frame);bezelStyle = .rounded;target=self;action=#selector(begin);setAccessibilityLabel(L("hotkey.record"))
    }
    required init?(coder:NSCoder){fatalError("init(coder:) has not been implemented")}
    @objc func begin() { capturing=true;window?.makeFirstResponder(self);refresh() }
    func refresh(){title=capturing ? L("hotkey.press") : current?.label ?? L("hotkey.record")}
    override var acceptsFirstResponder:Bool{true}
    override func resignFirstResponder()->Bool{capturing=false;refresh();return super.resignFirstResponder()}
    override func keyDown(with event:NSEvent) {
        guard capturing else {super.keyDown(with:event);return}
        if event.keyCode==53 {capturing=false;refresh();return}
        if event.keyCode==51 || event.keyCode==117 {capturing=false;changed?(nil);return}
        let flags=event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Prevent hijacking ordinary typing. At least one of command/control/option required.
        guard !flags.intersection([.command,.control,.option]).isEmpty else{NSSound.beep();return}
        var mod:UInt32=0;var label=""
        if flags.contains(.control){mod|=UInt32(controlKey);label+="⌃"}
        if flags.contains(.option){mod|=UInt32(optionKey);label+="⌥"}
        if flags.contains(.shift){mod|=UInt32(shiftKey);label+="⇧"}
        if flags.contains(.command){mod|=UInt32(cmdKey);label+="⌘"}
        label+=(event.charactersIgnoringModifiers?.uppercased().filter{!$0.isWhitespace && !$0.isNewline}).flatMap{$0.isEmpty ? nil : $0} ?? "Key \(event.keyCode)"
        capturing=false;changed?(HotKey(keyCode:UInt32(event.keyCode),modifiers:mod,label:label));refresh()
    }
}
