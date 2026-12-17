import AppKit
import SwiftUI

// Native hit testing in a private validation window. No mouse or keyboard
// events are posted to the system, and no real history or settings are loaded.
extension AppDelegate {
    func runValidation() {
        let dir=URL(fileURLWithPath:CommandLine.arguments[1])
        monitor.isTest=true
        monitor.archive.open(dir.appendingPathComponent("db"),history:monitor.history)
        window.appearance=NSAppearance(named:.aqua)
        window.setContentSize(NSSize(width:760,height:670))
        window.orderBack(nil)
        Task { @MainActor in
            await exerciseDashboard(dir)
            monitor.stop()
            NSApp.terminate(nil)
        }
    }

    private func exerciseDashboard(_ dir:URL) async {
        let m=monitor
        let activePage=m.page
        m.coverDashboard(true)
        precondition(m.dashboardCovered && m.page==activePage)
        m.coverDashboard(false)
        precondition(!m.dashboardCovered && m.page==activePage)
        let pages=NavigationHub.allCases.flatMap(\.pages)
        precondition(Set(pages)==Set(SectionID.allCases) && pages.count==SectionID.allCases.count)
        for hub in NavigationHub.allCases {precondition(hub.pages.allSatisfy{$0.hub==hub})}
        let original:[SectionID]=[.overview,.home,.battery,.performance,.heat,.disks,.network,.ports,.records]
        precondition(original==SectionID.menu && NavigationHub.allCases.count==5)
        for (i,page) in original.enumerated() {
            let item=NSApp.windowsMenu?.items.first{$0.keyEquivalent==String(i+1)}
            precondition(item?.action == #selector(AppDelegate.navigate(_:)) && item?.tag==i && item?.title==wl(page.rawValue))
        }
        let now=Date()
        var row=Reading(time:now,measured:true,external:true,percent:82,flow:.charging,
                        battery:18.4,input:41.2,load:22.8,cycles:204,livePower:"SMC",temperature:33.4)
        var heat = [String:Double]()
        for (i,z) in Hardware.zones.enumerated() {heat[z.id]=35+Double(i)}
        heat["performance"]=61;heat["efficiency"]=62;heat["graphics"]=53
        heat["F0Ac"]=0;heat["battery"]=33.4
        row.heat=heat;row.thermalPressure="正常"
        for i in 0..<60 {
            var point=row
            point.time=now.addingTimeInterval(Double(i-60)*2)
            point.input=41+sin(Double(i)/3)*1.7
            point.load=23+cos(Double(i)/5)*2
            point.heat?["performance"]=60+sin(Double(i)/5)*7
            m.history.record(point,now:now)
        }
        m.accept(row)
        precondition(TracePair.thermal.series(m).first.last==62)
        // A single missing observation breaks the line even after reducing a
        // large plot. Compute statistics from the measurements before reduction.
        let samples=History()
        let zone=HeatZone("performance","CPU","cpu",[],"")
        for i in 0...1800 {
            var reading=row
            reading.time=now.addingTimeInterval(Double(i-1800)*2)
            let n:Double=i==3 ? 20:(i==1799 ? 80:50)
            reading.heat=i==904 ? nil:["performance":n]
            samples.record(reading,now:now)
        }
        let history=ThermalTrend(history:samples,zone:zone,seconds:3600)
        precondition(history.average==50 && history.minT==20 && history.maxT==80)
        precondition(history.points.count<1800 && history.points.contains{$0.value==20} && history.points.contains{$0.value==80})
        let resumed=history.points.firstIndex{$0.time==now.addingTimeInterval(-1790)}!
        precondition(history.points[resumed].startsLine && history.points[resumed-1].time==now.addingTimeInterval(-1794))
        let empty=ThermalTrend(history:History(),zone:zone,seconds:60)
        precondition(empty.average==nil && empty.minT==nil && empty.maxT==nil)
        print("Thermal checks passed: raw average, min, max, empty series, downsampling, missing reading")
        var usb=PortReport(id:"usb",name:"USB-C 1",active:true,headline:"测试扩展坞",subtitle:"")
        usb.topology=[LinkNode("测试扩展坞",0),LinkNode("测试外置盘",1)]
        usb.events=[Fact("USB","扩展坞事件")]
        var mag=PortReport(id:"mag",name:"MagSafe 3",active:true,headline:"测试充电器",subtitle:"")
        mag.meter=Meter(w:41.2,v:20,a:2.06,origin:"模拟输入")
        mag.inputRail=true;mag.events=[Fact("MagSafe","供电事件")]
        mag.contract=[Fact("测试协商","20 V × 3.24 A")]
        let idle=PortReport(id:"idle",name:"USB-C 2",active:false,headline:"未连接",subtitle:"")
        let spare=PortReport(id:"spare",name:"USB-C 3",active:false,headline:"未连接",subtitle:"")
        m.acceptHardware(HardwareReport(ports:[mag,usb,idle,spare]))
        var clicks=0
        @MainActor func settle(_ delay:Int=210) async {
            try? await Task.sleep(nanoseconds:UInt64(delay)*1_000_000)
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
        }
        @MainActor func capture(_ name:String) {
            let root=host.superview!
            let rep=root.bitmapImageRepForCachingDisplay(in:root.bounds)!
            root.cacheDisplay(in:root.bounds,to:rep)
            try! rep.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent(name+".png"))
            print("Page",name,m.visiblePage.rawValue,"size",host.bounds.size)
            fflush(stdout)
        }
        @MainActor func click(_ x:CGFloat,_ y:CGFloat) async {
            let point=NSPoint(x:x,y:host.bounds.height-y)
            for kind:NSEvent.EventType in [.leftMouseDown,.leftMouseUp] {
                let event=NSEvent.mouseEvent(with:kind,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                                             windowNumber:window.windowNumber,context:nil,eventNumber:clicks,clickCount:1,pressure:kind == .leftMouseDown ? 1:0)!
                window.sendEvent(event)
            }
            clicks+=1
            await settle()
        }
        @MainActor func hub(_ index:Int,_ expected:SectionID) async {
            await click(host.bounds.midX+CGFloat(index-2)*(WLStrings.english ? 64:54),20)
            precondition(m.visiblePage==expected,"Expected \(expected), got \(m.visiblePage)")
        }
        @MainActor func tools(_ count:Int,_ width:CGFloat,_ index:Int) async {
            let pitch=(width-4)/CGFloat(count)
            await click(host.bounds.width-14-width+2+pitch*(CGFloat(index)+0.5),58)
        }
        await settle(500)
        precondition(host.bounds.width==760 && host.bounds.height==670)
        for kind:NSWindow.ButtonType in [.closeButton,.miniaturizeButton,.zoomButton] {
            let control=window.standardWindowButton(kind)!
            precondition(!control.isHidden && control.convert(control.bounds,to:nil).maxX < 88)
        }
        capture("Charge760")
        await hub(1,.home)
        await tools(5,368,4)
        precondition(m.powerRange==86400)
        capture("Power24h")
        await click(96,58)
        precondition(m.page == .battery)
        for i in 0..<5 {
            await tools(5,456,i)
            precondition(m.batteryTab==i)
            capture("Battery-\(i)")
        }
        await hub(2,.performance)
        for i in 0..<3 {
            await tools(3,283,i);precondition(m.performanceTab==i);capture("Performance-\(i)")
        }
        await click(99,58)
        precondition(m.page == .heat)
        await tools(5,368,1)
        precondition(m.heatRange==900)
        await click(168,114)
        precondition(m.heatZone=="efficiency")
        capture("Temperature")
        await click(155,58)
        precondition(m.page == .disks)
        for i in 0..<4 {
            await tools(4,380,i);precondition(m.diskTab==i);capture("Disk-\(i)")
        }
        await click(210,58)
        precondition(m.page == .network)
        for i in 0..<3 {
            await tools(3,276,i);precondition(m.netTab==i);capture("Network-\(i)")
        }
        await hub(3,.ports)
        await click(265,145)
        precondition(m.port?.id=="usb")
        await tools(4,376,1)
        precondition(m.detailTab==1 && m.port?.topology?.count==2)
        capture("TopologyUSB")
        await click(100,145)
        precondition(m.port?.id=="mag" && m.port?.topology==nil)
        capture("TopologyMagSafe")
        for i in [2,3,0] {
            await tools(4,376,i)
            precondition(m.detailTab==i && m.port?.events.first?.text=="供电事件")
            capture("MagSafe-\(i)")
        }
        await click(135,58)
        precondition(m.page == .negotiate && m.port?.id=="mag")
        capture("Negotiation")
        await click(213,58)
        precondition(m.page == .display)
        capture("Display")
        await click(296,58)
        precondition(m.page == .cables && m.inspectedPort?.id=="mag")
        for i in 0...1 {
            await tools(2,205,i);precondition(m.cableTab==i);capture("Cables-\(i)")
        }
        await hub(4,.records)
        for i in 0..<4 {
            await click(61+CGFloat(i)*96,58);precondition(m.recordTab==i);capture("History-\(i)")
        }
        await hub(3,.cables);precondition(m.cableTab==1)
        await hub(2,.network);precondition(m.netTab==2)
        await hub(1,.battery);precondition(m.batteryTab==4)
        await hub(4,.records);precondition(m.recordTab==3)
        await hub(0,.overview)
        // Both the surface and the small footer action are clickable, with
        // different destinations. Check that earlier tab choices are reset.
        @MainActor func openCard(_ x:CGFloat,_ y:CGFloat,_ page:SectionID,_ tab:Int?=nil) async {
            await click(x,y)
            precondition(m.visiblePage==page,"Card at \(x),\(y) went to \(m.visiblePage), expected \(page)")
            if let tab {
                let indices:[SectionID:Int]=[.performance:m.performanceTab,.disks:m.diskTab,
                    .battery:m.batteryTab,.network:m.netTab,.ports:m.detailTab,.records:m.recordTab]
                precondition(indices[page]==tab,"Unexpected subpage for \(page)")
            }
            await hub(0,.overview)
        }
        await openCard(122,116,.home)
        await openCard(379,125,.performance,0)
        await openCard(476,125,.performance,1)
        await openCard(571,125,.performance,2)
        await openCard(676,125,.disks,0)
        await openCard(696,86,.heat)
        await openCard(156,268,.home)
        await openCard(321,361,.battery,0)
        await openCard(567,247,.heat)
        await openCard(150,482,.network,0)
        await openCard(318,567,.network,2)
        await openCard(537,466,.disks,0)
        await openCard(693,567,.disks,3)
        await openCard(188,625,.performance,0)
        await openCard(474,625,.ports,1)
        precondition(m.port?.id=="usb")
        await openCard(688,625,.records,2)
        m.prepareDetail(for:.cpuTemp);precondition(m.heatZone=="efficiency")
        m.prepareDetail(for:.batteryTemp);precondition(m.heatZone=="battery")
        m.prepareDetail(for:.gpuTemp);precondition(m.heatZone=="graphics")
        m.prepareDetail(for:.memory);precondition(m.performanceTab==2)
        m.prepareDetail(for:.wear);precondition(m.diskTab==1)
        m.prepareDetail(for:.free);precondition(m.diskTab==0)
        m.prepareDetail(for:.upTotal);precondition(m.netTab==1)
        m.prepareDetail(for:.down);precondition(m.netTab==0)
        print("8 quick metric destinations passed")
        m.activePortsOnly=true
        m.acceptHardware(HardwareReport(ports:[idle]))
        precondition(m.port==nil && m.inspectedPort==nil)
        m.choosePort(idle.id)
        precondition(!m.activePortsOnly && m.port?.id==idle.id)
        // A stale input field must never extend the line past unplugging.
        row.external=false;row.flow = .discharging;row.battery = -19.6;row.input=99
        row.time=Date();row.minutes=257
        m.accept(row)
        let unplugged=TracePair.energy.series(m)
        precondition(unplugged.first.last! == nil && unplugged.first.dropLast().last! != nil)
        precondition(Channel.input.value(row)==nil && row.input==99)
        precondition(unplugged.hasFirst && unplugged.hasSecond)
        let tail=TracePair.energy.series(m,1)
        precondition(!tail.hasFirst && tail.hasSecond)
        await settle(300);capture("Drain760")
        let desktop=Sensor.systemReading(RailSnapshot(time:Date(),load:12.5))
        m.accept(desktop)
        await settle(300)
        await hub(1,.home)
        m.navigate(to:.battery)
        precondition(m.visiblePage == .home)
        await settle();capture("DesktopPower")
        await hub(0,.overview)
        window.close()
        mountDashboard()
        window.orderBack(nil)
        await settle()
        precondition(host.bounds.width==760 && host.bounds.height==670)
        m.accept(row)
        window.setContentSize(NSSize(width:804,height:696))
        window.appearance=NSAppearance(named:.darkAqua)
        await settle(400)
        capture("Drain804Dark")
        let surface=host.superview?.hitTest(NSPoint(x:215,y:host.bounds.height-17))
        precondition(surface.map{String(describing:type(of:$0))}=="Surface","Title drag area missing")
        print("Drag area hit",surface.map{String(describing:type(of:$0))} ?? "none")
        await hub(2,.performance)
        capture("Performance804Dark")
        await hub(0,.overview)
        await click(629,20)
        precondition(m.visiblePage == .home)
        window.setContentSize(NSSize(width:894,height:728))
        window.appearance=NSAppearance(named:.aqua)
        await settle()
        await click(742,20)
        precondition(m.visiblePage == .heat && m.heatZone=="battery")
        let keyCodes:[UInt16]=[18,19,20,21,23,22,26,28,25]
        for (i,page) in original.enumerated() {
            let key=String(i+1)
            let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.command],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
                characters:key,charactersIgnoringModifiers:key,isARepeat:false,keyCode:keyCodes[i])!
            precondition(NSApp.mainMenu?.performKeyEquivalent(with:event)==true && m.visiblePage==page,
                         "Menu key equivalent failed for \(key)")
        }
        await hub(0,.overview)
        await click(138,20)
        await settle(400)
        precondition(m.showRelease && window.attachedSheet != nil,"Release sheet")
        m.showRelease=false
        await settle(500)
        await click(194,20)
        await settle(350)
        precondition(m.finderVisible && window.attachedSheet != nil,"Search sheet")
        m.finderVisible=false
        await settle(450)
        precondition(window.attachedSheet==nil && m.visiblePage == .overview,"Return to overview")
        print("PASS",clicks,"native clicks, nine menu key equivalents, history, unplugged, desktop, window reopen")
    }
}
