import SwiftUI
import AppKit

@main
struct WattLensApp {
    @MainActor static func main() {
        let args=Array(CommandLine.arguments.dropFirst())
        if Console.requested(args) {
            Task { @MainActor in exit(await Console.run(args)) }
            RunLoop.main.run()
            return
        }
        #if !VALIDATION
        if let id=Bundle.main.bundleIdentifier,
           let prior=NSRunningApplication.runningApplications(withBundleIdentifier:id).first(where:{
               $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated && $0.activationPolicy != .prohibited
           }) {
            prior.activate(options:[.activateAllWindows])
            return
        }
        #endif
        let app = NSApplication.shared
        let delegate = AppDelegate()
        #if VALIDATION
        app.setActivationPolicy(.accessory)
        #else
        app.setActivationPolicy(.regular)
        #endif
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let monitor = Monitor()
    private var desk:DesktopCard?
    private var item: NSStatusItem?
    private var contextMenu:NSMenu?
    lazy var quick = QuickPanel(monitor:monitor) { [weak self] page in
        guard let self else {return}
        monitor.navigate(to:page)
        showWindow()
    }
    @objc private func clickStatus(_ button:NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control)==true {
            quick.dismiss()
            contextMenu?.popUp(positioning:nil,at:NSPoint(x:0,y:button.bounds.maxY+4),in:button)
            return
        }
        if quick.isVisible {quick.dismiss()} else {quick.present(from:button)}
    }

    private var titleItem: NSMenuItem?
    private var detailItem: NSMenuItem?
    private var exportItems = [NSMenuItem]()
    private(set) var window: NSWindow!
    private(set) var host: NSHostingView<Dashboard>!

    func applicationDidFinishLaunching(_ notification: Notification) {
        createMenus()
        monitor.didChangeLanguage = { [weak self] in self?.applyLanguage() }
        applyLanguage()
        monitor.widgetChanged = { [weak self] kind in
            guard let self else {return}
            desk?.close()
            desk = kind>0 ? DesktopCard(monitor:monitor,kind:kind) : nil
        }
        let size = NSSize(width: 894, height: 728)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled,.resizable,.closable,.miniaturizable,.fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "WattLens"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 760, height: 670)
        window.delegate=self
        mountDashboard()
        window.setContentSize(size)
        window.center()
        monitor.didRead = { [weak self] in
            guard let self else {return}
            self.monitor.coverDashboard(!self.window.occlusionState.contains(.visible))
            self.updateStatus()
        }
        #if VALIDATION
        runValidation()
        #else
        Updates.shared.start()
        showWindow()
        monitor.start()
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {quick.dismiss();monitor.stop()}
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !window.isVisible || window.isMiniaturized {showWindow()}
        return false
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func mountDashboard() {
        guard host==nil else {return}
        let size=window.contentView?.bounds.size ?? window.contentLayoutRect.size
        host=NSHostingView(rootView: Dashboard(monitor: monitor))
        // The minimum size belongs to the window. Counting the native title
        // inset again here would increase it every time the host is remounted.
        host.sizingOptions=[]
        window.contentView=host
        if size.width>0 && size.height>0 {window.setContentSize(size)}
    }
    func windowDidChangeOcclusionState(_ notification:Notification) {
        guard let active=notification.object as? NSWindow,active === window else {return}
        monitor.coverDashboard(!active.occlusionState.contains(.visible))
    }
    func windowWillClose(_ notification:Notification) {
        guard notification.object as? NSWindow === window else {return}
        window.contentView=NSView(frame:window.contentView?.frame ?? window.contentLayoutRect)
        host=nil
    }
    @objc func navigate(_ item:NSMenuItem) {
        guard SectionID.menu.indices.contains(item.tag) else {return}
        monitor.navigate(to:SectionID.menu[item.tag])
        showWindow()
    }
    @objc func showWindow() {
        quick.dismiss()
        mountDashboard()
        if window.isMiniaturized { window.deminiaturize(nil) }
        if !monitor.windowVisible {monitor.requestPortRefresh()}
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func toggleWidget() { monitor.desktop(monitor.widgetKind==0 ? 2 : 0) }
    @objc private func openSettings() {
        showWindow()
        monitor.optionsTab=0;monitor.optionsVisible=true
    }
    @objc private func releaseCenter() {
        showWindow()
        guard window.attachedSheet==nil else {return}
        monitor.showRelease=true
    }
    @objc private func findPage() {
        showWindow()
        guard window.attachedSheet==nil else {return}
        monitor.optionsVisible=false
        monitor.finderVisible=true
    }
    @objc private func checkMachine() {
        showWindow();monitor.showCheckup=true
    }
    @objc private func updateNow() { monitor.refresh() }
    @objc private func saveCSV() { showWindow(); monitor.export() }

    private func add(_ title: String, _ selector: Selector, _ key: String, to menu: NSMenu) -> NSMenuItem {
        let i = menu.addItem(withTitle: title, action: selector, keyEquivalent: key)
        i.target = self
        return i
    }

    private func createMenus() {
        let main = NSMenu()
        let appMenu = NSMenu()
        main.addItem(withTitle: "WattLens", action: nil, keyEquivalent: "").submenu = appMenu
        appMenu.addItem(withTitle: "关于 WattLens", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        _ = add("版本、反馈与开源许可…", #selector(releaseCenter), "", to:appMenu)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 WattLens", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出 WattLens", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let fileMenu = NSMenu(title: "文件")
        fileMenu.autoenablesItems = false
        main.addItem(withTitle: "文件", action: nil, keyEquivalent: "").submenu = fileMenu
        exportItems.append(add("导出 CSV…", #selector(saveCSV), "e", to: fileMenu))
        _ = add("刷新", #selector(updateNow), "r", to: fileMenu)
        _ = add("快速跳转…", #selector(findPage), "f", to:fileMenu)
        _ = add("硬件体检…", #selector(checkMachine), "k", to: fileMenu)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edits=NSMenu(title:"编辑")
        main.addItem(withTitle:"编辑",action:nil,keyEquivalent:"").submenu=edits
        for (title,cmd,key) in [("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edits.addItem(withTitle:title,action:Selector(cmd),keyEquivalent:key)
        }
        let windowMenu = NSMenu(title: "窗口")
        main.addItem(withTitle: "窗口", action: nil, keyEquivalent: "").submenu = windowMenu
        _ = add("显示 WattLens", #selector(showWindow), "", to: windowMenu)
        _ = add("偏好设置…", #selector(openSettings), ",", to:appMenu)
        for (i,page) in SectionID.menu.enumerated() {
            add(page.rawValue,#selector(navigate(_:)),String(i+1),to:windowMenu).tag=i
        }
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu

        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        status.button?.imagePosition = .imageLeading
        status.button?.title = "  — W"
        let menu = NSMenu()
        menu.autoenablesItems = false
        titleItem = menu.addItem(withTitle: "正在读取电池数据…", action: nil, keyEquivalent: "")
        detailItem = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
        titleItem?.isEnabled = false
        detailItem?.isEnabled = false
        menu.addItem(.separator())
        _ = add("显示电池监控", #selector(showWindow), "", to: menu)
        _ = add("自定义菜单栏", #selector(openSettings), "", to: menu)
        _ = add("刷新", #selector(updateNow), "", to: menu)
        exportItems.append(add("导出 CSV…", #selector(saveCSV), "", to: menu))
        menu.addItem(.separator())
        _ = add("显示或关闭桌面卡片", #selector(toggleWidget), "", to: menu)
        menu.addItem(withTitle: "退出 WattLens", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        for e in exportItems { e.isEnabled = false }
        contextMenu=menu
        status.button?.target=self
        status.button?.action = #selector(clickStatus(_:))
        status.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
        item = status
        rememberMenu(main)
        rememberMenu(menu)
    }

    private var menuTitles=[(NSMenuItem,String)]()
    private func rememberMenu(_ menu:NSMenu) {
        for item in menu.items where !item.title.isEmpty {
            if item !== titleItem && item !== detailItem {menuTitles.append((item,item.title))}
            if let submenu=item.submenu {rememberMenu(submenu)}
        }
    }
    private func applyLanguage() {
        for (item,title) in menuTitles {
            item.title=wl(title)
            item.submenu?.title=item.title
        }
    }

    private func updateStatus() {
        for e in exportItems { e.isEnabled = !monitor.history.rows.isEmpty }
        let strip=StatusStrip.draw(monitor)
        item?.button?.title=""
        item?.button?.image=strip.0
        item?.button?.setAccessibilityLabel(Edition.title+" "+strip.1)
        guard let r = monitor.latest else {
            item?.button?.toolTip=strip.1
            titleItem?.title=wl("暂未读取到内置电池")
            detailItem?.title=""
            return
        }
        let value = r.battery.map { signedDecimal($0) + " W" } ?? "— W"
        let prefix = monitor.stale ? "待更新  ·  " : ""
        titleItem?.title = wl(prefix) + (r.percent.map { "\($0)%  ·  " } ?? "") + wl(r.flow.rawValue) + "  ·  " + value
        detailItem?.title = [Channel.input,Channel.load].map { c in wl(c.name) + " " + (c.value(r).map { decimal($0) + " W" } ?? "—") }.joined(separator: "    ")
        item?.button?.toolTip = [strip.1,titleItem?.title, detailItem?.title].compactMap { $0 }.joined(separator: "\n")
    }
}

#if VALIDATION
extension AppDelegate {
    var buttonForTest: NSStatusBarButton? {item?.button}
    var statusForTest: String? {titleItem?.title}
    var barForTest:NSImage? {item?.button?.image}
    var statusMenuForTest: String? { titleItem?.title }
}
#endif
