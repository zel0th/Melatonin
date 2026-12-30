import AppKit
import SwiftUI
import MelatoninCore

/// MenuBarExtra's window is sized by SwiftUI. Keep its original top when that size
/// changes, using only public NSWindow geometry/notifications. Never intercept
/// global pointer/keyboard events or change the window delegate.
struct MenuWindowAnchor: NSViewRepresentable {
    let onAvailableHeight: (CGFloat) -> Void
    func makeNSView(context: Context) -> AnchorView { AnchorView(onAvailableHeight:onAvailableHeight) }
    func updateNSView(_ nsView: AnchorView, context: Context) {
        nsView.onAvailableHeight = onAvailableHeight
    }

    final class AnchorView: NSView {
        var onAvailableHeight: (CGFloat) -> Void
        private var top: CGFloat?
        private var lastAvailableHeight: CGFloat?
        private var queued = false
        private var correctionHeight: CGFloat?
        private var correctionCount = 0

        init(onAvailableHeight: @escaping (CGFloat) -> Void) {
            self.onAvailableHeight = onAvailableHeight
            super.init(frame:.zero)
        }
        @available(*, unavailable) required init?(coder:NSCoder) { fatalError() }
        deinit { NotificationCenter.default.removeObserver(self) }

        override func viewWillMove(toWindow newWindow:NSWindow?) {
            super.viewWillMove(toWindow:newWindow)
            NotificationCenter.default.removeObserver(self)
            top = nil
            lastAvailableHeight = nil
            correctionHeight = nil
            correctionCount = 0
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
            correctionHeight = nil
            correctionCount = 0
            enqueueGeometry()
        }
        @objc private func screenChanged(_ note:Notification) {
            // Respect placement on the new display rather than an old screen's origin.
            top = nil
            lastAvailableHeight = nil
            correctionHeight = nil
            correctionCount = 0
            enqueueGeometry()
        }
        @objc private func geometryChanged(_ note:Notification) { enqueueGeometry() }
        private func enqueueGeometry() {
            guard !queued else { return }
            queued = true
            // Coalesce AppKit's move + resize callbacks and let SwiftUI finish the
            // current layout pass first. No timers or idle polling.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.queued = false
                self.updateGeometry()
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
            let y=CGFloat(MenuPanelGeometry.anchoredOriginY(top:Double(top),frameHeight:Double(w.frame.height)))
            if correctionHeight.map({abs($0-w.frame.height)>0.5}) ?? true {
                correctionHeight=w.frame.height
                correctionCount=0
            }
            // If the system refuses a move, never enter a repeating geometry
            // negotiation at the same size. A new layout gets its own budget.
            if abs(w.frame.minY-y)>0.5 && correctionCount<2 {
                correctionCount+=1
                w.setFrameOrigin(NSPoint(x:w.frame.minX,y:y))
            }
        }
    }
}
