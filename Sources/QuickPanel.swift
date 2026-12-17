import AppKit
import SwiftUI

enum QuickPlacement {
    static let size = NSSize(width:382, height:516)
    static let gap:CGFloat = 8

    // Coordinates are in global AppKit points. The menu bar can be taller
    // than NSStatusBar.thickness on a screen with a camera housing.
    static func rect(anchor:NSRect, screen:NSRect, visible:NSRect,
                     safeTop:CGFloat, barHeight:CGFloat) -> NSRect {
        var top = min(visible.maxY, screen.maxY - max(safeTop, barHeight))
        if visible.maxY > screen.maxY - barHeight,
           anchor.intersects(screen), anchor.minY >= screen.maxY - max(64, barHeight) {
            top = min(top, anchor.minY)
        }
        let inset = visible.insetBy(dx:gap, dy:gap)
        let width = min(size.width, max(1, inset.width))
        let height = min(size.height, max(1, top - gap - inset.minY))
        let x = min(max(inset.minX, floor(anchor.midX - width/2)), inset.maxX - width)
        return NSRect(x:x, y:top - gap - height, width:width, height:height)
    }
}

private struct QuickSurface:View {
    @ObservedObject var monitor:Monitor
    let open:(SectionID) -> Void
    var body:some View {
        let size = QuickPlacement.size
        let shape = RoundedRectangle(cornerRadius:18,style:.continuous)
        GeometryReader { proxy in
            let short = proxy.size.height < size.height || proxy.size.width < size.width
            if short {
                ScrollView([.horizontal,.vertical]) {QuickView(m:monitor,open:open)}
            } else {
                QuickView(m:monitor,open:open)
            }
        }
        .frame(idealWidth:size.width,idealHeight:size.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.15),lineWidth:0.8).allowsHitTesting(false))
    }
}

@MainActor
final class QuickPanel:NSPanel {
    private weak var anchor:NSStatusBarButton?
    private var monitors = [Any]()
    private var observers = [(NotificationCenter,NSObjectProtocol)]()
    private var menuDepth = 0
    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {false}

    convenience init(monitor:Monitor,open:@escaping (SectionID) -> Void) {
        self.init(contentRect:NSRect(origin:.zero,size:QuickPlacement.size),
                  styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        title = "WattLens · 菜单栏"
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = false
        level = .statusBar
        collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary,.transient,.ignoresCycle]
        animationBehavior = .none
        let host = NSHostingController(rootView:QuickSurface(monitor:monitor,open:open))
        host.sizingOptions = []
        contentViewController = host
        setContentSize(QuickPlacement.size)
    }

    func present(from button:NSStatusBarButton) {
        guard let source = button.window else {return}
        let bounds = source.convertToScreen(button.convert(button.bounds,to:nil))
        guard let screen = NSScreen.screens.first(where:{$0.frame.contains(NSPoint(x:bounds.midX,y:bounds.midY))})
                ?? source.screen ?? NSScreen.main else {return}
        let target = QuickPlacement.rect(anchor:bounds,screen:screen.frame,visible:screen.visibleFrame,
                                         safeTop:screen.safeAreaInsets.top,barHeight:NSStatusBar.system.thickness)
        dismiss()
        anchor = button
        setFrame(target,display:false)
        makeKeyAndOrderFront(nil)
        startMonitoring()
    }

    override func cancelOperation(_ sender:Any?) {dismiss()}
    override func close() {dismiss();super.close()}

    func dismiss() {
        for token in monitors {NSEvent.removeMonitor(token)}
        monitors.removeAll()
        for (center,token) in observers {center.removeObserver(token)}
        observers.removeAll()
        menuDepth = 0
        anchor = nil
        if isVisible {orderOut(nil)}
    }

    private func observe(_ name:Notification.Name, in center:NotificationCenter = .default,
                         _ action:@escaping @MainActor (QuickPanel) -> Void) {
        let token = center.addObserver(forName:name, object:nil, queue:.main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self {action(self)}
            }
        }
        observers.append((center,token))
    }

    private func startMonitoring() {
        let clicks:NSEvent.EventTypeMask = [.leftMouseDown,.rightMouseDown,.otherMouseDown]
        // Never swallow the outside click. The status button handles its own
        // mouse-up so clicking it again must not dismiss and then re-open.
        if let token = NSEvent.addLocalMonitorForEvents(matching:clicks,handler:{ [weak self] event in
            self?.handleLocalClick(in:event.window)
            return event
        }) {monitors.append(token)}
        if let token = NSEvent.addGlobalMonitorForEvents(matching:clicks,handler:{ [weak self] _ in
            self?.handleGlobalClick()
        }) {monitors.append(token)}
        // A picker can open its own menu window beyond the panel's bounds.
        observe(NSMenu.didBeginTrackingNotification) {$0.menuDepth += 1}
        observe(NSMenu.didEndTrackingNotification) {$0.menuDepth = max(0,$0.menuDepth - 1)}
        observe(NSApplication.didResignActiveNotification) {$0.dismiss()}
        observe(NSApplication.didHideNotification) {$0.dismiss()}
        observe(NSApplication.didChangeScreenParametersNotification) {$0.dismiss()}
        let workspace = NSWorkspace.shared.notificationCenter
        observe(NSWorkspace.activeSpaceDidChangeNotification,in:workspace) {$0.dismiss()}
        observe(NSWorkspace.didActivateApplicationNotification,in:workspace) {panel in
            if !NSApp.isActive && panel.menuDepth == 0 {panel.dismiss()}
        }
    }

    func handleGlobalClick() {
        if menuDepth == 0 {dismiss()}
    }

    func handleLocalClick(in window:NSWindow?) {
        if menuDepth > 0 {return}
        if let window, window === anchor?.window {return}
        var target = window
        while let current = target {
            if current === self {return}
            target = current.parent
        }
        dismiss()
    }

    #if VALIDATION
    var activeHooks:(Int,Int) {(monitors.count,observers.count)}
    #endif
}
