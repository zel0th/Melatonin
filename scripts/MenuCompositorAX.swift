import AppKit
import ApplicationServices
import Darwin

let args=CommandLine.arguments
guard args.count==4,let pid=Int32(args[1]),pid>0,
      let app=NSRunningApplication(processIdentifier:pid),
      app.bundleIdentifier==args[2],args[2].hasPrefix("com.zel0th.Melatonin.CompositorQA."),
      AXIsProcessTrusted() else{print("inconclusive AX trust/fixture identity");exit(2)}
func get(_ e:AXUIElement,_ attr:String)->CFTypeRef?{
    var value:CFTypeRef?
    return AXUIElementCopyAttributeValue(e,attr as CFString,&value) == .success ? value:nil
}
func string(_ e:AXUIElement,_ attr:String)->String?{get(e,attr) as? String}
func element(_ e:AXUIElement,_ attr:String)->AXUIElement?{
    guard let v=get(e,attr),CFGetTypeID(v)==AXUIElementGetTypeID() else{return nil}
    return v as! AXUIElement
}
func actions(_ e:AXUIElement)->[String]{
    var names:CFArray?
    return AXUIElementCopyActionNames(e,&names) == .success ? names as? [String] ?? []:[]
}
let root=AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(root,0.12)
let command=args[3]
let roots:[AXUIElement]
if command=="open"{
    guard let bar=element(root,"AXExtrasMenuBar") else{print("inconclusive status extras missing");exit(2)}
    roots=[bar]
}else{
    guard command=="menu.start.other" || command=="menu.disks" else{exit(2)}
    roots=(get(root,kAXWindowsAttribute) as? [AXUIElement] ?? []) + [root]
}
let deadline=ProcessInfo.processInfo.systemUptime+4
var queue=roots.map{($0,0)},seen:[AXUIElement]=[],matches:[AXUIElement]=[]
while !queue.isEmpty,seen.count<100,ProcessInfo.processInfo.systemUptime<deadline{
    let (e,depth)=queue.removeFirst()
    guard !seen.contains(where:{CFEqual($0,e)}) else{continue}
    seen.append(e);var owner:pid_t=0
    guard AXUIElementGetPid(e,&owner) == .success,owner==pid else{continue}
    AXUIElementSetMessagingTimeout(e,0.12)
    let role=string(e,kAXRoleAttribute) ?? ""
    let identified=command=="open" ? ([kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute].contains{string(e,$0)=="Melatonin Compositor QA"} && role==kAXMenuBarItemRole):string(e,"AXIdentifier")==command
    if identified {matches.append(e)}
    if depth<6,let children=get(e,kAXChildrenAttribute) as? [AXUIElement]{queue+=children.prefix(32).map{($0,depth+1)}}
}
guard matches.count==1 else{print("inconclusive exact element matches: \(matches.count)");exit(2)}
let target=matches[0]
var pressable:[AXUIElement]=[]
if actions(target).contains(kAXPressAction){pressable=[target]}
else if command != "open"{
    // Only the identified group's direct disclosure-triangle child.
    let children=get(target,kAXChildrenAttribute) as? [AXUIElement] ?? []
    pressable=children.filter{string($0,kAXRoleAttribute)==kAXDisclosureTriangleRole && actions($0).contains(kAXPressAction)}
}
guard pressable.count==1 else{print("inconclusive exact disclosure action");exit(2)}
var owner:pid_t=0
guard AXUIElementGetPid(pressable[0],&owner) == .success,owner==pid,
      AXUIElementPerformAction(pressable[0],kAXPressAction as CFString) == .success else{print("inconclusive AX press refused");exit(2)}
print("Pressed exact fixture element: \(command)")
