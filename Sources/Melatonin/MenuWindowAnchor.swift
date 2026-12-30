import AppKit
import SwiftUI
import MelatoninCore
import OSLog

/// The native MenuBarExtra host may retain an older larger/smaller frame
/// despite a SwiftUI disclosure layout change. Propagate the explicit content
/// height to the actual NSWindow, keeping the original upper edge. Never
/// intercept global input or change the native window delegate.
struct MenuWindowAnchor: NSViewRepresentable {
    let desiredContentHeight:CGFloat
    let onAvailableHeight: (CGFloat) -> Void
    func makeNSView(context: Context) -> AnchorView {
        AnchorView(desiredContentHeight:desiredContentHeight,onAvailableHeight:onAvailableHeight)
    }
    func updateNSView(_ nsView: AnchorView, context: Context) {
        nsView.onAvailableHeight = onAvailableHeight
        nsView.setDesiredContentHeight(desiredContentHeight)
    }

    final class AnchorView: NSView {
        var onAvailableHeight: (CGFloat) -> Void
        private var top: CGFloat?
        private var lastAvailableHeight: CGFloat?
        private var queued = false
        private var correctionTarget: NSRect?
        private var desiredContentHeight:CGFloat
        private let traceEnabled=ProcessInfo.processInfo.environment["MELATONIN_TRACE_MENU"]=="1"
        private let logger=Logger(subsystem:"com.zel0th.Melatonin",category:"MenuGeometry")
        private var correctionCount = 0
        private var redrawQueued = false
        private var lastFrameSize: NSSize?
        private var generation = 0

        init(desiredContentHeight:CGFloat,onAvailableHeight: @escaping (CGFloat) -> Void) {
            self.desiredContentHeight=desiredContentHeight
            self.onAvailableHeight = onAvailableHeight
            super.init(frame:.zero)
        }
        @available(*, unavailable) required init?(coder:NSCoder) { fatalError() }
        deinit { NotificationCenter.default.removeObserver(self) }

        override func viewWillMove(toWindow newWindow:NSWindow?) {
            super.viewWillMove(toWindow:newWindow)
            NotificationCenter.default.removeObserver(self)
            generation += 1
            queued = false
            redrawQueued = false
            top = nil
            lastAvailableHeight = nil
            correctionTarget = nil
            correctionCount = 0
            lastFrameSize = nil
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let w=window else { return }
            let nc=NotificationCenter.default
            nc.addObserver(self,selector:#selector(windowOpened(_:)),name:NSWindow.didBecomeKeyNotification,object:w)
            nc.addObserver(self,selector:#selector(screenChanged(_:)),name:NSWindow.didChangeScreenNotification,object:w)
            nc.addObserver(self,selector:#selector(geometryChanged(_:)),name:NSWindow.didResizeNotification,object:w)
            nc.addObserver(self,selector:#selector(geometryChanged(_:)),name:NSWindow.didMoveNotification,object:w)
            enqueueGeometry()
        }
        @objc private func windowOpened(_ note:Notification) {
            // A freshly shown status window can belong to another screen.
            top = nil
            lastAvailableHeight = nil
            correctionTarget = nil
            correctionCount = 0
            lastFrameSize = nil
            enqueueGeometry()
        }
        @objc private func screenChanged(_ note:Notification) {
            // Respect placement on the new display rather than an old screen's origin.
            top = nil
            lastAvailableHeight = nil
            correctionTarget = nil
            correctionCount = 0
            lastFrameSize = nil
            enqueueGeometry()
        }
        @objc private func geometryChanged(_ note:Notification) { enqueueGeometry() }
        func setDesiredContentHeight(_ height:CGFloat) {
            guard height.isFinite,height>0,abs(desiredContentHeight-height)>0.25 else{return}
            desiredContentHeight=height
            correctionTarget=nil;correctionCount=0
            enqueueGeometry()
        }
        override func layout(){
            super.layout()
            // A status-panel host can lay out without a resize notification.
            // Re-evaluate only until the finite correction budget is exhausted.
            if let w=window,w.isVisible,correctionCount<2,
               correctionTarget.map({abs(w.frame.height-$0.height)>0.5 || abs(w.frame.minY-$0.minY)>0.5}) ?? true {
                enqueueGeometry()
            }
        }
        private func enqueueGeometry() {
            guard !queued else { return }
            queued = true
            // Coalesce AppKit's move + resize callbacks and let SwiftUI finish the
            // current layout pass first. No timers or idle polling.
            let token=generation
            DispatchQueue.main.async { [weak self] in
                guard let self,self.generation==token else { return }
                self.queued = false
                self.updateGeometry()
            }
        }
        // A shrinking window can leave an obsolete backing/shadow outline if
        // SwiftUI resizes and the anchor moves in the same display transaction.
        // Refresh once after the final AppKit geometry has been applied. Do
        // not touch shadows, layout or display in the idle state.
        private func enqueueRedraw(for w:NSWindow) {
            guard !redrawQueued else{return}
            redrawQueued=true
            let token=generation
            DispatchQueue.main.async { [weak self,weak w] in
                guard let self,self.generation==token else{return}
                self.redrawQueued=false
                guard let w,self.window===w,w.isVisible else{return}
                w.contentView?.needsDisplay=true
                w.displayIfNeeded()
                w.invalidateShadow()
            }
        }
        private func updateGeometry() {
            guard let w=window, w.isVisible, let screen=w.screen else { return }
            let visible=screen.visibleFrame
            if self.top == nil { self.top = min(w.frame.maxY, visible.maxY) }
            guard let savedTop=self.top else { return }
            let top=min(savedTop,visible.maxY)
            self.top=top
            // The system provides the original horizontal position and menu-bar gap.
            let chrome=max(0,w.frame.height-w.contentRect(forFrameRect:w.frame).height)
            let available=CGFloat(MenuPanelGeometry.contentHeight(top:Double(top),
                                 screenBottom:Double(visible.minY),chromeHeight:Double(chrome)))
            if lastAvailableHeight.map({abs($0-available)>0.5}) ?? true {
                lastAvailableHeight=available
                onAvailableHeight(available)
            }
            let targetHeight=CGFloat(MenuPanelGeometry.frameHeight(desiredContentHeight:Double(desiredContentHeight),
                maximumContentHeight:Double(available),chromeHeight:Double(chrome)))
            let target=NSRect(x:w.frame.minX,
                              y:CGFloat(MenuPanelGeometry.anchoredOriginY(top:Double(top),frameHeight:Double(targetHeight))),
                              width:w.frame.width,height:targetHeight)
            if correctionTarget.map({abs($0.height-target.height)>0.5 || abs($0.maxY-target.maxY)>0.5 || abs($0.width-target.width)>0.5}) ?? true {
                correctionTarget=target;correctionCount=0
            }
            // Corrections are driven by desired content, not by whatever
            // stale size MenuBarExtra happens to report. At most two attempts
            // per distinct desired frame; no continuous resize negotiation.
            let before=w.frame
            let sizeChanged=lastFrameSize.map{abs($0.height-before.height)>0.5 || abs($0.width-before.width)>0.5} ?? true
            let mismatch=abs(before.height-target.height)>0.5 || abs(before.minY-target.minY)>0.5
            if mismatch && correctionCount<2 {
                correctionCount+=1
                w.setFrame(target,display:true,animate:false)
                if traceEnabled {
                    logger.notice("resize desired content=\(self.desiredContentHeight,privacy:.public) before=\(before.height,privacy:.public) target=\(target.height,privacy:.public) actual=\(w.frame.height,privacy:.public) top=\(w.frame.maxY,privacy:.public)")
                }
                // Retry once if the host ignored this frame and did not send a
                // resize notification. A subsequent desired height resets it.
                if abs(w.frame.height-target.height)>0.5 || abs(w.frame.minY-target.minY)>0.5 {enqueueGeometry()}
                enqueueRedraw(for:w)
            }else if sizeChanged {enqueueRedraw(for:w)}
            lastFrameSize=w.frame.size
        }
    }
}
