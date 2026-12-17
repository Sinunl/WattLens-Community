import Foundation
import SwiftUI
import AppIntents
import AppKit
extension AppDelegate {
    private func checkVenturaViews(_ dir:URL) {
        let entries = [
            ("Cable","等待接口信息","cable.connector","连接 USB-C 或 MagSafe 线缆后可查看检测数据。"),
            ("Disk","正在读取硬盘信息","internaldrive","正在获取物理磁盘列表与健康数据。"),
            ("Port","未发现接口","cable.connector","关闭隐藏空闲接口后可查看全部。"),
            ("Heat","尚未读取到硬件温度","thermometer.medium","部分 Mac 未提供可读的温度传感器。")
        ]
        for (name,title,icon,detail) in entries {
            let panel=MissingReadingView(title:title,systemImage:icon,detail:detail)
            // Render the exact Ventura branch even on a newer build machine.
            let view=NSHostingView(rootView:panel.venturaContent.panelStyle()
                .frame(width:440,height:215).padding(12).background(Color.page))
            view.appearance=NSAppearance(named:(name=="Cable" || name=="Port") ? .aqua : .darkAqua)
            view.setFrameSize(view.fittingSize)
            precondition(view.bounds.size == NSSize(width:464,height:239))
            shot(dir,"Ventura-"+name,view)
        }
        print("4 Ventura empty view checks passed")
    }
    private func checkPanelPlacement() {
        let panel=QuickPlacement.self
        let builtIn=NSRect(x:0,y:0,width:1512,height:982)
        let safe=NSRect(x:0,y:90,width:1512,height:859)
        let middle=NSRect(x:750,y:949,width:62,height:33)
        let a=panel.rect(anchor:middle,screen:builtIn,visible:safe,safeTop:32,barHeight:22)
        precondition(a.maxY==941 && a.midX==middle.midX && a.size==panel.size)
        let ext=NSRect(x:-1280,y:260,width:1280,height:720)
        let visible=NSRect(x:-1220,y:260,width:1220,height:696)
        for x:CGFloat in [-1278,-840,-32] {
            let b=panel.rect(anchor:NSRect(x:x,y:956,width:30,height:24),screen:ext,visible:visible,safeTop:0,barHeight:22)
            precondition(b.maxY==948 && visible.insetBy(dx:8,dy:8).contains(b))
        }
        let small=NSRect(x:30,y:110,width:400,height:490)
        let c=panel.rect(anchor:NSRect(x:45,y:568,width:41,height:32),screen:small,visible:small,safeTop:32,barHeight:22)
        precondition(c.maxY==560 && c.minY==118 && c.width==382)
        print("5 panel placement checks passed")
    }
    // Desktop layout with a simulated absence of battery data. Actual media
    // reads are kept separate from the intentionally stalled test provider.
    private func checkDesktopDisks(_ dir:URL) async {
        func until(_ ready:()->Bool) async {
            let deadline = ProcessInfo.processInfo.systemUptime + 10
            while !ready() && ProcessInfo.processInfo.systemUptime < deadline {
                try? await Task.sleep(nanoseconds:10_000_000)
            }
            precondition(ready(), "disk page did not settle")
        }
        monitor.isTest = true
        // Start with an independent system-only history, without laptop data.
        let end=Date()
        for i in 0..<60 {
            let t=end.addingTimeInterval(Double(i-60)*2)
            let power=12.5+sin(Double(i)/4)
            monitor.history.record(Sensor.systemReading(RailSnapshot(time:t,load:power)),now:end)
        }
        monitor.accept(Sensor.systemReading(RailSnapshot(time:end,load:12.5)))
        precondition(monitor.systemOnly && monitor.latest?.battery == nil)
        precondition(!TracePair.energy.series(monitor).hasFirst)
        window.orderBack(nil)
        window.setContentSize(NSSize(width:760,height:670))
        try? await Task.sleep(nanoseconds:350_000_000)
        capture(dir,"Desktop760")
        monitor.page = .disks
        let live = monitor.storage
        live.rescan()
        await until { !live.refreshing && live.list.time != nil }
        precondition(live.drive != nil)
        capture(dir,"DesktopDiskRealMedia")
        let identity = live.drive?.registryID
        live.rescan()
        await until { !live.refreshing }
        precondition(live.drive?.registryID == identity)
        print("No battery layout with real disk",live.list.drives.count,"SMART",live.drive?.smart != nil)

        let simulated = DriveInfo(id:"disk77",model:"模拟内置 SSD",location:true,ssd:true,size:256e9,registryID:77)
        let hold = DispatchSemaphore(value:0)
        let gate = DiskProbeGate()
        let slow = DiskScanner(gate:gate,budget:1.5,probeLimit:0.5,registry:{[simulated]},
            query:{ _,_ in nil },details:{ disk in
                _ = hold.wait(timeout:.now()+4)
                return .present(disk)
            })
        let source = DiskMonitor(scanner:slow)
        source.rescan()
        await until { source.drive != nil }
        precondition(source.refreshing && source.drive?.size == 256e9)
        source.rescan() // coalesce ordinary page appearances
        await until { !source.refreshing }
        precondition(source.list.message?.contains("健康数据") == true && source.drive?.smart == nil)
        let card = NSHostingView(rootView:DiskWorkspace(storage:source,clock:Date(),m:monitor)
            .padding().frame(width:804,height:590).background(Color.page))
        card.setFrameSize(card.fittingSize)
        try? await Task.sleep(nanoseconds:80_000_000)
        shot(dir,"DiskTimedOutSimulated",card)
        precondition(!source.refreshing, "opening fresh results must not start a new scan")
        let old = source.list.time
        source.rescan()
        await until { !source.refreshing && source.list.time != old }
        precondition(source.drive?.id == "disk77")
        hold.signal()
        try? await Task.sleep(nanoseconds:80_000_000)
        precondition(!source.refreshing && source.list.message?.contains("健康数据") == true)
        let empty = DiskMonitor(scanner:DiskScanner(gate:DiskProbeGate(),registry:{[]},query:{ _,_ in nil }))
        empty.rescan()
        await until { !empty.refreshing }
        precondition(empty.drive == nil && empty.list.message != nil)
        print("Disk UI passed: early display, timeout, retry, stale reply, unavailable providers")
    }

    private func checkMotion() {
        let size = CGSize(width:360, height:60)
        var scroll = TraceScroll(end:102, interval:2, count:61, growing:false)
        // One interval is 6 pt. No overshoot, no residual offset at rest.
        for i in 0...4 {
            scroll.animatableData = 100 + Double(i)/2
            let transform = scroll.effectValue(size:size)
            precondition(transform.m31 == CGFloat(4-i)*1.5 && transform.m11 == 1)
        }
        var warm = TraceScroll(end:102, interval:2, count:14, growing:true)
        warm.animatableData = 100
        let old = warm.effectValue(size:size)
        precondition(old.m31 == 0 && abs(old.m11 - 13.0/12.0) < 1e-6)
        let empty = TraceSeries(ArraySlice<Reading>(), limit:13, x:{$0.input}, y:{$0.load})
        precondition(!empty.canScroll && empty.count == 0)

        // Slice the prefix to cover non-zero ArraySlice indices. A missing
        // reading and a real time gap must both survive viewport translation.
        var rows = [Reading]()
        for i in 0..<18 {
            let stamp = Date(timeIntervalSinceReferenceDate:Double(i)*2)
            let input: Double? = i == 9 ? nil : 42.0
            let sample = Reading(time:stamp, measured:true, flow:.charging,
                                 input:input, load:Double(i), livePower:"SMC")
            rows.append(sample)
        }
        let trace = TraceSeries(rows[2...], limit:13, x:{$0.input}, y:{$0.load})
        precondition(trace.count == 13 && !trace.growing && trace.canScroll)
        precondition(trace.second.first == 4 && trace.second.last == 17 && trace.first[5] == nil)
        var afterSleep = rows
        afterSleep[17].time.addTimeInterval(45)
        let broken = TraceSeries(afterSleep[2...], limit:13, x:{$0.input}, y:{$0.load})
        precondition(!broken.canScroll && broken.breaks == IndexSet(integer:13))
        var gap = TraceScroll(end:147, interval:47, count:13, growing:false)
        gap.animatableData = 100
        precondition(gap.effectValue(size:size).isIdentity)
        print("Motion checks passed: linear steps, warm-up, clipped edge, missing samples and gaps")
    }

    func runValidation() {
        checkMotion()
        checkPanelPlacement()
        let dir=URL(fileURLWithPath: CommandLine.arguments[1])
        try! FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        if CommandLine.arguments.dropFirst(2).first == "--disk-only" {
            Task { @MainActor in
                await checkDesktopDisks(dir)
                NSApp.terminate(nil)
            }
            return
        }
        checkVenturaViews(dir)
        window.appearance=NSAppearance(named:.aqua)
        window.orderBack(nil)
        monitor.start(folder:dir.appendingPathComponent("db"))
        Task { @MainActor in
            func wait(_ sec:Double) async {try? await Task.sleep(nanoseconds:UInt64(sec*1e9))}
            await wait(1.1)
            precondition(monitor.latest != nil && !monitor.hardware.ports.isEmpty)
            precondition(monitor.archive.problem == nil)
            // Keep the initial tree mounted while the first deltas arrive.
            // Page changes recreate TraceBox and can conceal a stale subscription.
            let actions=try! await ReadPowerSummary().perform()
            precondition(actions.value?.isEmpty==false)
            if monitor.latest?.load != nil {let value=try! await ReadMacPower().perform();precondition(value.value?.isFinite==true)}
            if monitor.latest?.battery != nil {let value=try! await ReadBatteryPower().perform();precondition(value.value?.isFinite==true)}
            if monitor.latest?.temperature != nil {let value=try! await ReadBatteryTemperature().perform();precondition(value.value?.isFinite==true)}
            print("Read-only intent checks passed")
            capture(dir,"OverviewInitial")
            await wait(4.4)
            capture(dir,"OverviewLive")
            precondition(monitor.trend.count>=2)
            if let button=buttonForTest,let screen=button.window?.screen {
                quick.present(from:button)
                precondition(quick.isVisible && quick.activeHooks.0==2)
                precondition(quick.frame.maxY<=screen.visibleFrame.maxY-QuickPlacement.gap+0.5)
                print("Live panel",quick.frame,"gap",screen.visibleFrame.maxY-quick.frame.maxY)
                quick.handleLocalClick(in:quick)
                precondition(quick.isVisible)
                quick.handleLocalClick(in:button.window)
                precondition(quick.isVisible)
                let menu=NSMenu(title:"趋势图")
                NotificationCenter.default.post(name:NSMenu.didBeginTrackingNotification,object:menu)
                quick.handleLocalClick(in:nil)
                quick.handleGlobalClick()
                precondition(quick.isVisible)
                NotificationCenter.default.post(name:NSMenu.didEndTrackingNotification,object:menu)
                quick.handleLocalClick(in:window)
                precondition(!quick.isVisible && quick.activeHooks==(0,0))
                quick.present(from:button)
                quick.cancelOperation(nil)
                precondition(!quick.isVisible && quick.activeHooks==(0,0))
                quick.present(from:button)
                precondition(quick.isVisible && quick.activeHooks.0==2)
                quick.handleGlobalClick()
                precondition(!quick.isVisible && quick.activeHooks==(0,0))
                print("9 panel lifecycle checks passed")
            }
            print("SMC",monitor.latest!.batterySource,statusForTest ?? "",statusMenuForTest ?? "")
            let trial=monitor.latest?.input != nil && monitor.latest?.external==true
            if trial {monitor.beginTrial("MagSafe 3 · 实机观察")}
            print("Sensors",monitor.hardware.ports.count,monitor.hardware.thunderbolt.count)
            for (page,tab,name) in [(SectionID.heat,0,"Heat"),(.ports,0,"Ports"),(.ports,1,"Pins"),(.ports,2,"Health"),(.ports,3,"Events"),(.negotiate,0,"Negotiation"),(.display,0,"Display"),(.cables,1,"Cables"),(.records,0,"History")] {
                monitor.page=page; monitor.detailTab=tab
                if page == .cables {monitor.cableTab=tab}
                if tab==1 {monitor.selected="2/1"} else {monitor.selected="17/1"}
                await wait(0.42)
                capture(dir,name)
            }
            if let port=monitor.hardware.ports.first(where:{$0.cableKey != nil}) {
                _=monitor.archive.addCable(port,name:port.name+" 充电线")
                monitor.page = .cables
                await wait(0.42)
                capture(dir,"CableSaved")
            }
            if let view=quick.contentViewController?.view {
                quick.setContentSize(QuickPlacement.size)
                precondition(view.bounds.size==QuickPlacement.size)
                shot(dir,"Quick",view)
            }
            monitor.config.customDesktop=true
            for kind in 1...3 {
                monitor.desktop(kind)
                await wait(0.32)
                let panel=NSApp.windows.first{$0.title=="WattLens · 桌面功率" && $0.isVisible}
                precondition(panel != nil)
                if let content=panel?.contentView {shot(dir,"Desktop\(kind)",content)}
            }
            monitor.desktop(0)
            monitor.config.customDesktop=false
            monitor.page = .network
            await wait(8.7)
            capture(dir,"Network")
            print("NET",monitor.network.available as Any,monitor.network.apps.count)
            monitor.netTab=2;await wait(0.42);capture(dir,"Speed")
            monitor.page = .overview
            await wait(0.6);capture(dir,"Overview")
            let model=monitor.pulse
            print("Machine",model.n,model.cpu ?? -1,model.gpu ?? -1,model.perf ?? -1,model.gpuW ?? -1,model.appW ?? -1,model.down ?? -1,model.write ?? -1)
            print("Workload",monitor.workloads.count,"GPU rows",monitor.workloads.filter{($0.gpu ?? 0)>0}.count)
            precondition(model.cpu != nil && model.memory != nil && monitor.trend.count>=3)
            monitor.page = .performance
            for tab in 0...2 {
                monitor.performanceTab=tab
                await wait(0.55);capture(dir,"Performance\(tab)")
            }
            monitor.page = .records;monitor.recordTab=2
            await wait(0.5);capture(dir,"Week")
            monitor.recordTab=3;await wait(0.7);capture(dir,"LongTerm")
            let report=WeekSummary(monitor.journal,offset:0)
            let reportData=ShareReport.diagnostic(monitor.latest,monitor.hardware,monitor.storage.list.drives,alarms:monitor.journal.current.alarms)
            for format in [true,false] {
                let bytes=try! reportData.render(json:format)
                precondition(bytes.count>100)
                try! bytes.write(to:dir.appendingPathComponent(format ? "Hardware.json":"Hardware.md"))
            }
            let source=monitor.archive
            let bench=await Task.detached{TrendStore.plot(source,signal:.load,days:7)}.value
            if monitor.latest?.load != nil {precondition(bench.summary.n>0)}
            print("Report and trend checks passed",bench.summary.n)

            precondition(report.days.count>0 && report.text.contains("硬盘读写"))
            try! report.text.write(to:dir.appendingPathComponent("Week.md"),atomically:true,encoding:.utf8)
            monitor.page = .overview
            monitor.showCheckup=true
            await wait(0.7)
            precondition(window.attachedSheet != nil)
            if let view=window.attachedSheet?.contentView {shot(dir,"RealCheckup",view)}
            let snapshot=monitor.checkup
            precondition(snapshot.items.count==(monitor.systemOnly ? 4:7))
            print("Real checkup",snapshot.items.count,"missing",snapshot.missing,"disk tracking",monitor.internalDrive?.healthKey != nil)
            for format in [true,false] {
                let data=try! snapshot.report.render(json:format)
                try! data.write(to:dir.appendingPathComponent(format ? "Checkup.json":"Checkup.md"))
            }
            monitor.showCheckup=false
            await wait(0.5)
            monitor.page = .battery
            for tab in 0...4 {
                monitor.batteryTab=tab
                await wait(0.45);capture(dir,"Battery\(tab)")
            }
            monitor.page = .disks;monitor.diskTab=1;await wait(0.45);capture(dir,"DiskTrend")
            monitor.diskTab=2;await wait(0.45);capture(dir,"DiskApps")
            monitor.diskTab=3;await wait(0.35);capture(dir,"DiskHistory")
            monitor.diskTab=0
            let defaults=monitor.config
            monitor.config.bar=["双行网速","CPU 温度","电池净功率"]
            monitor.config.layouts[0].slots[0] = .input
            monitor.config.layouts[0].graph = .disk
            let old=try! JSONDecoder().decode(LensConfig.self,from:Data(#"{"bar":["双行读写","隐藏","隐藏"],"thresholds":{"cpu":84}}"#.utf8))
            precondition(old.valid && old.bar[0]=="双行读写" && old.thresholds.cpu==84 && old.thresholds.battery==42 && !old.customDesktop)
            let restore=try! JSONDecoder().decode(LensConfig.self,from:JSONEncoder().encode(monitor.config))
            precondition(restore.valid && restore.layouts[0].slots[0] == .input && restore.bar.count==3)
            await wait(0.5)
            if let view=quick.contentViewController?.view {
                shot(dir,"CustomQuick",view)
                monitor.quickTab=1;await wait(0.45);shot(dir,"EnergyQuick",view)
                monitor.quickTab=0
            }
            if let strip=barForTest {
                precondition(strip.size.width>100)
                let png=NSBitmapImageRep(data:strip.tiffRepresentation!)!.representation(using:.png,properties:[:])!
                try! png.write(to:dir.appendingPathComponent("Status.png"))
            }
            let editor=NSHostingView(rootView:LensEditor(m:monitor).padding(15).frame(width:382).background(Color.panel))
            editor.setFrameSize(editor.fittingSize);shot(dir,"Editor",editor)
            for i in 0...2 {
                monitor.optionsTab=i
                let view=NSHostingView(rootView:OptionsView(m:monitor).background(Color.panel))
                view.setFrameSize(view.fittingSize)
                shot(dir,"Settings\(i)",view)
            }
            monitor.config=defaults
            monitor.page = .overview
            window.appearance=NSAppearance(named:.darkAqua)
            window.setContentSize(NSSize(width:804,height:696))
            await wait(0.45);capture(dir,"OverviewDark")
            window.appearance=NSAppearance(named:.aqua)
            window.setContentSize(NSSize(width:894,height:728))
            monitor.page = .home
            await wait(0.32)
            capture(dir,"Home")
            window.appearance=NSAppearance(named:.darkAqua)
            window.setContentSize(NSSize(width:804,height:696))
            await wait(0.38)
            capture(dir,"Dark")
            monitor.page = .heat
            await wait(0.55);capture(dir,"HeatDark")
            monitor.page = .ports;monitor.detailTab=0
            await wait(0.4);capture(dir,"PortCompact")
            monitor.page = .disks
            await wait(3.5);capture(dir,"DiskDark")
            monitor.page = .cables
            monitor.cableTab=0
            await wait(0.8);capture(dir,"DeepDark")
            let more=Double(CommandLine.arguments.dropFirst(2).first ?? "") ?? 0
            if more>0 {await wait(more)}
            window.setContentSize(NSSize(width:894,height:728))
            window.appearance=NSAppearance(named:.aqua)
            await wait(0.5);capture(dir,"Deep")
            if let p=monitor.inspectedPort,let item=monitor.inspections[p.id] {
                print("Inspection",item.points.count,item.signal?.text ?? "—",item.events.count,item.pd.count,"comparable",p.canCompareLoads,"timed",item.disconnects,item.faultCount)
                if p.active && p.inputRail && p.contractMV != nil && p.meter?.a != nil && p.meter?.v != nil {
                    precondition(!item.points.isEmpty)
                    print("Voltage mean",item.stats.mean ?? -1,"Spread mV",item.stats.spreadMV ?? -1,"Regression",item.stats.note)
                }
            }
            window.setContentSize(NSSize(width:894,height:1560))
            await wait(0.5);capture(dir,"DeepAll")
            window.setContentSize(NSSize(width:894,height:728))
            if let p=monitor.inspectedPort {
                monitor.restartInspection(p)
                await wait(0.55)
                precondition((monitor.inspections[p.id]?.points.count ?? 0)<=2)
            }
            monitor.page = .heat
            await wait(0.45);capture(dir,"HeatFinal")
            monitor.page = .disks
            await wait(10.5);capture(dir,"Disk")
            let state=monitor.storage
            print("Disks",state.list.drives.count,"rates",state.points.count)
            if let first=state.drive {
                state.rescan()
                await wait(1.0)
                precondition(state.drive?.registryID==first.registryID)
            }
            if let drive=state.drive,drive.registryID != nil,state.stats != nil {
                precondition(state.current != nil)
            }
            window.setContentSize(NSSize(width:894,height:1240))
            await wait(0.45);capture(dir,"DiskAll")
            window.setContentSize(NSSize(width:894,height:728))
            monitor.page = .ports
            await wait(0.45);capture(dir,"PortFinal")
            monitor.page = .home
            await wait(0.5);capture(dir,"Live")
            monitor.page = .battery;monitor.batteryTab=3
            await wait(0.5);capture(dir,"TestReport")
            if trial && !monitor.journal.runs.isEmpty {print("Run captured")}
            print("Manual test",trial,monitor.journal.runs.first?.reason ?? "none",monitor.journal.runs.first?.elapsed ?? -1)
            monitor.page = .overview
            await wait(0.5);capture(dir,"Final")
            if let v=quick.contentViewController?.view {shot(dir,"QuickFinal",v)}
            try! monitor.history.csv().write(to:dir.appendingPathComponent("test.csv"),atomically:true,encoding:.utf8)
            print("READS",monitor.history.rows.count,"archive error",monitor.archive.problem ?? "none")
            monitor.stop()
            window.close()
            precondition(!window.isVisible && host==nil)
            mountDashboard()
            window.orderBack(nil)
            precondition(window.isVisible)
            let db=Archive(),other=History()
            db.open(dir.appendingPathComponent("db"),history:other)
            print("REOPEN",other.rows.count,db.usage.count,db.cables.count)
            precondition(other.rows.count == monitor.history.rows.count && db.problem==nil)
            let reopened=Journal(db);reopened.open(other)
            precondition(!reopened.days.isEmpty && reopened.runs.count==monitor.journal.runs.count)
            print("Reopened journal",reopened.days.count,reopened.runs.count)
            precondition(reopened.chargers.rows.count==monitor.journal.chargers.rows.count)
            if ChargerProfile.signature(monitor.latest!) != nil {precondition(!reopened.chargers.rows.isEmpty)}
            db.close()
            monitor.accept(Reading.read(battery:["CurrentCapacity":41,"MaxCapacity":100,"ExternalConnected":false,"Voltage":12500,"InstantAmperage":-1450]))
            await wait(0.32);capture(dir,"DischargeSimulated")
            precondition(statusForTest?.contains("−18.1 W")==true)
            NSApp.terminate(nil)
        }
    }
    func capture(_ dir:URL,_ name:String){shot(dir,name,host.superview ?? host!)}
    func shot(_ dir:URL,_ name:String,_ view:NSView) {
        view.layoutSubtreeIfNeeded();view.displayIfNeeded()
        guard let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) else {
            preconditionFailure("Snapshot failed for \(name), bounds \(view.bounds)")
        }
        view.cacheDisplay(in:view.bounds,to:rep)
        let data=rep.representation(using:.png,properties:[:])!
        try! data.write(to:dir.appendingPathComponent(name+".png"))
    }
}
