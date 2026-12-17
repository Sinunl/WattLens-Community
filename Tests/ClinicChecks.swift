import SwiftUI
import AppKit

extension AppDelegate {
    func runValidation() {
        monitor.isTest=true
        let dir=URL(fileURLWithPath:CommandLine.arguments[1])
        monitor.archive.open(dir.appendingPathComponent("db"),history:monitor.history)
        window.appearance=NSAppearance(named:.aqua)
        window.setContentSize(NSSize(width:760,height:670))
        window.orderBack(nil)
        Task {@MainActor in
            await verifyCheckup(dir)
            monitor.stop()
            NSApp.terminate(nil)
        }
    }

    private func verifyCheckup(_ dir:URL) async {
        let m=monitor,now=Date()
        var checks=0
        func check(_ cond:Bool,_ msg:String) {precondition(cond,msg);checks+=1}
        func near(_ value:Double?,_ expected:Double)->Bool {abs((value ?? -999)-expected)<0.000001}
        let store=m.archive
        let ac=Adapter(["AdapterDetails":["Watts":65,"AdapterVoltage":20000,"Current":3250]],[])
        let reference=Reading(time:now,measured:true,external:true,percent:46,flow:.assisting,battery:-7,input:61,load:67,
            cycles:125,fullCapacity:5510,design:6000,adapter:ac,livePower:"SMC",temperature:32,
            heat:["performance":55,"graphics":45],thermalPressure:"正常")
        for (x,y) in [(18.0,-6.0),(-6,18)] {
            let area=BatteryEnergy(x,y,seconds:4)
            check(near(area.incoming,27/3600.0) && near(area.outgoing,3/3600.0),"split sign")
            var a=reference,b=a;a.time=now.addingTimeInterval(-4);a.battery=x;b.battery=y
            var day=DayLog(id:now);day.collect(b,last:a)
            var trial=PowerRun(a,nil,manual:true,label:nil);trial.add(b,last:a)
            var usage=Usage(a);usage.add(b,after:a)
            check(near(day.charge,area.incoming) && near(day.drain,area.outgoing) && near(trial.stored,day.charge),"energy")
            check(near(usage.incoming,day.charge) && near(usage.outgoing,day.drain),"segment")
            b.gapBefore=true;day.collect(b,last:a);check(near(day.active,4),"no energy across gap")
        }
        var port=PortReport(id:"supply",name:"USB-C 1",active:true,headline:"供电",subtitle:"",limit:65,ratedCable:100,inputRail:true)
        port.cableKey="CABLE-PRIVATE";port.faults=["count":0]
        var hw=HardwareReport(time:now,ports:[port])
        m.acceptHardware(HardwareReport(time:now.addingTimeInterval(-62),ports:[port]))
        for i in 0...30 {
            var sample=reference;sample.time=now.addingTimeInterval(Double(i-30)*2)
            if i==30 {m.accept(sample)} else {m.history.record(sample,now:now)}
        }
        m.acceptHardware(hw)
        check(m.trialPort(at:now)?.id==port.id && m.trialPort(at:now.addingTimeInterval(8))==nil,"stale source isolation")
        check(m.supply.reason == .limit,"UI continuous window")
        let supply=SupplyDiagnosis(m.history,hw:hw,now:now)
        check(supply.reason == .limit && near(supply.window.battery,-7) && near(supply.window.assistSeconds,60),"saturated")
        check(SupplyDiagnosis(m.history,hw:hw,now:now,after:now.addingTimeInterval(-11)).reason == .settling,"cable changed")
        check(SupplyDiagnosis(m.history,hw:hw,now:now.addingTimeInterval(10)).reason == .stale,"stale")
        let scenario=History()
        var a=reference;a.time=now.addingTimeInterval(-6);a.input=30
        scenario.record(a)
        var b=reference;b.input=60;scenario.record(b)
        let tail=SupplyWindow(scenario,span:3)
        check(near(tail.duration,3) && near(tail.input,52.5),"cutoff interpolation")
        b.gapBefore=true;scenario.record(b)
        check(SupplyWindow(scenario).duration==0,"gap")
        b.gapBefore=nil;b.adapter?.rated=96;scenario.record(b)
        check(SupplyWindow(scenario).duration==0,"different supply")
        b.adapter=ac;b.input=nil;scenario.record(b)
        check(SupplyWindow(scenario).input==nil,"input missing")
        b.battery=0;b.flow = .full;scenario.record(b)
        check(SupplyDiagnosis(scenario,hw:hw,now:now).reason == .full,"full")
        hw.charging=ChargeSignals(paused:true,idleCode:1,slowCode:1,thermalCounter:5)
        b.flow = .idle;scenario.record(b)
        check(SupplyDiagnosis(scenario,hw:hw,now:now).reason == .paused,"hold")
        b.battery=4;b.flow = .charging;scenario.record(b)
        check(SupplyDiagnosis(scenario,hw:hw,now:now).reason == .slow,"slow")
        b.external=false;scenario.record(b)
        check(SupplyDiagnosis(scenario,hw:hw,now:now).reason == .unplugged,"unplugged")
        check(!PortCadence.due(last:0,now:4,foreground:false,forced:false),"lower rate")
        check(PortCadence.due(last:0,now:6,foreground:false,forced:false),"background due")
        check(PortCadence.due(last:0,now:1,foreground:false,forced:true),"refresh")
        check(PortCadence.due(last:0,now:1,foreground:true,forced:false),"foreground")
        let hour=3600.0
        func nap(_ age:Double,_ length:Double,_ drop:Int,_ ac:Bool=false)->Nap {
            let end=now.addingTimeInterval(-age*hour)
            return Nap(start:end.addingTimeInterval(-length*hour),end:end,from:86,to:86-drop,
                externalBefore:ac,externalAfter:false,assertions:SleepClues(system:["示例任务"],display:[]))
        }
        let naps=[nap(1,1,4),nap(4,2,6),nap(11,1,9,true),nap(17,1,-1),nap(20,0.05,8),nap(168,2,2)]
        for n in naps {store.save(5,n.id.uuidString,n.start,n)}
        let s=SleepAnalysis(naps,days:7,now:now,threshold:3)
        check(s.current.all==5 && s.current.eligible==2 && s.current.fast==2 && s.current.long==2,"nap filters and boundary")
        check(near(s.current.rate,10/3.0) && near(s.change,7/3.0),"weighted rate")
        check(s.current.frequentSignals.first?.1==2 && s.previous.eligible==1,"repeated assertion")
        let tiny=SleepAnalysis([nap(0.05,0.1,1)],days:7,now:now,threshold:0)
        check(tiny.change==nil && tiny.current.fast==0,"insufficient sleep")
        let journal=Journal(Archive())
        journal.sleep(b,at:now.addingTimeInterval(30))
        journal.wake(at:now.addingTimeInterval(3600))
        b.time=now.addingTimeInterval(3610);journal.record(b,nil,label:nil)
        check(journal.naps.first?.perHour==nil && journal.naps.first?.from==nil,"invalid endpoints")
        var inspection=CableInspection(at:now.addingTimeInterval(-60))
        inspection.update(port,at:now.addingTimeInterval(-2)){_ in}
        let record=CableVisit(start:now.addingTimeInterval(-800),end:now.addingTimeInterval(-500),port:port.name,
            ceiling:96,result:"",issues:[],identity:"")
        let saved=KnownCable(id:"CABLE-PRIVATE",name:"TEST-PRIVATE",note:"",visits:[record])
        let diagnosis=CableDiagnosis(port,session:inspection,book:[saved],now:now)
        check(diagnosis.reference==96 && diagnosis.result.state == .info,"reference")
        port.faults=["count":1];inspection.update(port,at:now){_ in}
        check(CableDiagnosis(port,session:inspection,book:[],now:now).result.state == .attention,"new fault")
        port.cableKey="other";check(CableDiagnosis(port,session:inspection,book:[saved],now:now).reference==nil,"no mixing")


        let option=PowerOption(5000,3000)!
        var left=ChargerProfile(id:"00001111",rated:65,options:[option],since:now.addingTimeInterval(-86400),last:now)
        left.seconds=3600;left.incomingWh=41;left.peak=61;left.segments=3;left.peakTemp=35;left.cables=["CABLE-PRIVATE"]
        var right=left;right.rated=96;right.id="bbbb2222";right.incomingWh=50;right.peak=72;right.last=now.addingTimeInterval(-500)
        let diff=ChargerDiff(a:left,b:right)
        check(diff.meanDelta == -9 && diff.commonOptions.count==1 && diff.commonCables==1,"A minus B")
        for p in [left,right] {store.save(11,p.id,p.last,p)}
        left.seconds=59
        check(ChargerDiff(a:left,b:right).meanDelta==nil,"invalid duration")
        port.independentMarker=true
        func testRun(_ start:Double,_ name:String,_ power:(Int)->Double?)->PowerRun {
            var r=reference
            r.battery=power(0);r.time=now.addingTimeInterval(start)
            var test=PowerRun(r,port,manual:true,label:name)
            for t in stride(from:2,through:60,by:2) {
                let prior=r
                r.time=now.addingTimeInterval(start+Double(t));r.battery=power(t)
                test.add(r,last:prior)
            }
            test.reason="60 秒测试完成"
            return test
        }
        let mix=testRun(-700,"PRIVATE"){$0<30 ? 12:($0==30 ? 0:-12)}
        check(near(mix.stored,12*29/3600.0) && near(mix.netChange,0) && near(mix.avg,5.8) && mix.netW==0,"mixed energy")
        check(PowerRun.csv([mix]).contains(",0.096667,0.000000,0.000000,60.000000,"),"CSV signed total")
        let mixedReport=ShareReport.compare(mix,mix)
        check(mixedReport.blocks[0].metrics["电池净变化 Wh"]==0 && mixedReport.blocks[0].metrics["平均充入 W"]==mix.avg,"report")
        let negative=testRun(-660,"negative"){_ in -12}
        check(near(negative.netW,-12) && near(negative.stored,0),"negative only")
        let resting=testRun(-640,"full"){_ in 0}
        check(near(resting.netChange,0) && near(resting.netW,0),"full with 0 W")
        let tinyPower=testRun(-620,"low"){$0%4==0 ? -0.1:0.1}
        check(near(tinyPower.netChange,0) && near(tinyPower.stored,0.025/60.0),"small oscillations")
        let gaps=testRun(-600,"missing"){$0>=20 && $0<=40 ? nil:6}
        check(near(gaps.span,36) && near(gaps.netChange,0.06),"missing pairs skipped")
        var json=try! JSONSerialization.jsonObject(with:JSONEncoder().encode(mix)) as! [String:Any]
        for field in ["signedWh","sourceID","connector","fullSeen","independentMarker"] {json[field]=nil}
        let oldRun=try! JSONDecoder().decode(PowerRun.self,from:JSONSerialization.data(withJSONObject:json))
        check(oldRun.netChange==nil && oldRun.netW==nil && oldRun.avg==mix.avg,"3.4 legacy")
        let one=testRun(-500,WLStrings.english ? "A · First":"A · 第一次"){_ in 16}
        var other=testRun(-320,WLStrings.english ? "B · Cable":"B · 更换线缆"){_ in 11}
        other.key="alternate"
        let last=testRun(-110,WLStrings.english ? "A · Again":"A · 第二次"){_ in 15}
        func retest(_ mid:PowerRun,_ end:PowerRun)->Retest {Retest(a:one,b:mid,again:end,change:.cable)}
        check(near(retest(other,last).difference,4.5),"A-B-A")
        var picker=RunSelection()
        let all=[last,other,one,mix]
        let trio=picker.resolve(all,count:3,chronological:true)!
        check(trio.map(\.id)==[one.id,other.id,last.id],"latest chronological runs")
        picker.select(mix.id,at:0,in:trio)
        check(picker.resolve([negative]+all,count:3,chronological:true)?.map(\.id)==[mix.id,other.id,last.id],"all selections pinned")
        check(picker.resolve(Array(all.prefix(3)),count:3,chronological:true)==nil,"expired selection never reassigned")
        check(RunSelection().resolve(all,count:2,chronological:false)?.map(\.id)==[last.id,other.id],"newest pair")
        var unknown=one,missing=last
        unknown.key=nil;missing.key=nil
        check(Retest(a:unknown,b:other,again:missing,change:.cable).difference==nil,"missing A markers")
        var bad=other;bad.independentMarker=false
        check(!retest(bad,last).valid && near(retest(bad,last).report.blocks[1].metrics["平均电池净功率 W"],11),"observational only")
        bad.independentMarker=nil
        check(!retest(bad,last).valid,"legacy marker")
        bad=other;bad.key=nil
        check(!retest(bad,last).valid,"unknown B")
        bad=other;bad.initialTemp=Double.nan
        check(!retest(bad,last).valid,"invalid temperature")
        bad=other;bad.railSpan=70
        check(!retest(bad,last).valid,"impossible coverage")
        for format in [true,false] {
            let text=String(decoding:try! retest(other,last).report.render(json:format),as:UTF8.self)
            check(!text.contains("alternate") && !text.contains(one.sourceID!) && text.contains("A1") && (format || text.contains("4.5")),"anonymous retest report")
        }
        bad=other;bad.key=one.key
        check(!retest(bad,last).valid,"unchanged cable")
        func switchedAdapter(_ mid:PowerRun)->Retest {Retest(a:one,b:mid,again:last,change:.charger)}
        check(!switchedAdapter(bad).valid,"unchanged charger")
        bad.sourceID=nil
        check(!switchedAdapter(bad).valid,"missing B charger")
        bad.sourceID="  "
        check(!switchedAdapter(bad).valid,"empty charger")
        bad.sourceID="adapter-B"
        check(near(switchedAdapter(bad).difference,4.5),"charger A-B-A")
        bad=other;bad.from=12
        check(!retest(bad,last).valid,"bad initial level")
        bad=other;bad.load+=0.1
        check(!retest(bad,last).valid,"load")
        bad=other;bad.reason="供电来源变化"
        check(!retest(bad,last).valid,"source change")
        bad=other;bad.fullSeen=true
        check(!retest(bad,last).valid,"full excluded")
        bad=other;bad.connector="USB-C 2"
        check(!retest(bad,last).valid,"different connector")
        bad=other;bad.span=20
        check(!retest(bad,last).valid,"insufficient data")
        bad=last;bad.signedWh=7/60
        check(!retest(other,bad).valid,"inconsistent repeat")
        bad=last;bad.initialTemp=nil
        check(!retest(other,bad).valid,"missing temperature")
        let edge=Journal(Archive())
        port.faults["count"]=0
        var point=reference,lastPort=port
        point.time=now.addingTimeInterval(-60)
        edge.record(point,port,label:nil)
        edge.beginTest(point,port,label:nil)
        for n in 1...30 {
            point.time=now.addingTimeInterval(Double(n*2-60))
            if n==30 {lastPort.faults["count"]=1}
            edge.record(point,lastPort,label:nil)
        }
        check(edge.runs.first(where:{$0.manual})?.faultCount==1,"fault at the last sample")
        for r in [mix,one,other,last] {store.save(6,r.id.uuidString,r.start,r)}
        store.flush();store.waitForWrites();m.journal.open(m.history)
        check(m.journal.runs.first{$0.id==mix.id}?.netChange==0,"reload signed energy")
        check(m.journal.runs.first{$0.id==one.id}?.independentMarker==true && oldRun.independentMarker==nil,"marker round trip")
        check(m.journal.chargers.rows.count==2 && m.journal.naps.count==6,"read back")
        var disk=DriveInfo(id:"disk0",model:"MODEL-PRIVATE",location:true,ssd:true)
        let settings=AlarmSettings()
        func testDrive(_ day:DayLog?=nil)->DriveDiagnosis {
            DriveDiagnosis(disk,days:day.map{[$0]} ?? [],settings:settings,now:now)
        }
        check(testDrive().result.state == .unknown,"unavailable SMART")
        var page=[UInt8](repeating:0,count:512)
        page[1]=51;page[2]=1;page[3]=95;page[4]=10;page[5]=4;page[48]=110;page[144]=2
        disk.smart=DriveHealth(page);disk.setHealthKey("UNIQUE-PRIVATE")
        let exported=String(decoding:try! JSONEncoder().encode(disk),as:UTF8.self)
        check(!exported.contains("UNIQUE-PRIVATE") && !exported.contains(disk.healthKey!),"identifier redaction")
        var old=DayLog(id:Calendar.current.startOfDay(for:now.addingTimeInterval(-86400)))
        old.lifeWrite=100*512000;old.wear=3;old.errors=0;old.unsafeStops=2
        check(testDrive(old).written==nil,"unknown source")
        old.diskKey=disk.healthKey
        check(testDrive(old).written==5120000 && testDrive(old).wear==1 && testDrive(old).stops==0,"increment")
        old.wear=6
        check(testDrive(old).reset && testDrive(old).written==nil,"counter reset")
        old.wear=3;page[160]=1;disk.smart=DriveHealth(page)
        check(testDrive(old).errors==1 && testDrive(old).result.state == .attention,"new media error")
        let result=Checkup(history:m.history,hw:hw,port:diagnosis,pulse:Pulse(time:now,pressure:2),drive:disk,days:[old],
            naps:naps,settings:settings,since:nil,now:now)
        check(result.items.count==7 && result.alerts==4 && result.missing==0,"health summary")
        for format in [true,false] {
            let data=String(decoding:try! result.report.render(json:format),as:UTF8.self)
            check(!data.contains("PRIVATE") && !data.contains("示例任务") && data.contains("sleep") && data.contains("61"),"report redaction")
        }
        let desktop=History()
        desktop.record(Reading(time:now,measured:true,flow:.unknown,systemOnly:true))
        let mini=Checkup(history:desktop,hw:hw,port:nil,pulse:Pulse(),drive:nil,days:[],naps:[],settings:settings,since:nil,now:now)
        check(mini.items.count==4 && !mini.items.contains{$0.id == .power || $0.id == .sleep || $0.id == .capacity},"desktop")
        func saveView(_ view:NSView,_ name:String) {
            view.layoutSubtreeIfNeeded();view.displayIfNeeded()
            let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            try! rep.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent(name+".png"))
        }
        func snap(_ name:String) async {
            try? await Task.sleep(nanoseconds:400_000_000)
            saveView(host.superview!,name)
        }
        m.navigate(to:.overview);await snap("Overview")
        m.showCheckup=true
        try? await Task.sleep(nanoseconds:600_000_000)
        check(window.attachedSheet != nil,"native checkup sheet")
        if let view=window.attachedSheet?.contentView {saveView(view,"Checkup")}
        m.showDetail(.power);await snap("Supply")
        check(m.page == .battery && m.batteryTab==0 && !m.showCheckup,"power")
        m.showDetail(.sleep);await snap("Sleep")
        check(m.batteryTab==1,"sleep")
        m.batteryTab=3;await snap("Repeat")
        m.batteryTab=4;await snap("Charger")
        m.showDetail(.port);await snap("Cable")
        check(m.page == .cables,"cable")
        window.appearance=NSAppearance(named:.darkAqua)
        m.showCheckup=true
        try? await Task.sleep(nanoseconds:600_000_000)
        if let view=window.attachedSheet?.contentView {saveView(view,"CheckupDark")}
        m.showDetail(.memory);await snap("Memory")
        check(m.page == .performance && m.performanceTab==2,"memory")
        let panel=NSHostingView(rootView:DrivePanel(disk:disk,summary:testDrive(old))
            .frame(width:704).padding().background(Color.page))
        panel.appearance=NSAppearance(named:.aqua)
        panel.setFrameSize(panel.fittingSize)
        saveView(panel,"SSD")
        let release=NSHostingView(rootView:ReleaseCenter(m:m,storage:m.storage))
        release.setFrameSize(release.fittingSize)
        saveView(release,"ReleaseCenter")
        let base=m.language
        let count=m.history.rows.count
        let originalReport=try! result.report.render(json:true)
        let config=m.config.bar
        let savedLocale=UserDefaults.standard.string(forKey:WLStrings.key)
        let keyItems=SectionID.menu.enumerated().map{ i,page in
            (NSApp.windowsMenu!.items.first{$0.keyEquivalent==String(i+1)}!,page)
        }
        m.language = .zh
        check(wl("电池净功率")=="电池净功率" && keyItems.allSatisfy{$0.0.title==$0.1.rawValue},"Chinese selection")
        m.language = .en
        check(WLStrings.table.count>=1450 && wl("电池净功率")=="Net battery" && wl("1 分 2 秒")=="1 min 2 s","English strings")
        check(keyItems.allSatisfy{$0.0.title==wl($0.1.rawValue)} && keyItems.first!.0.title=="Overview","English shortcuts")
        check(wl("累计记录 1 天")=="1 day recorded" && wl("已保存 1 份报告")=="1 report saved" && wl("已保存 4 份报告")=="Saved 4 reports","singular and plural")
        check(one.menuTitle(today:one.start).count==10+one.name.count && one.menuTitle(today:one.start).hasSuffix(one.name) && one.fullTitle.hasSuffix(one.name),"compact timestamp preserves user label")
        check(one.menuTitle(today:one.start.addingTimeInterval(2*86400)).count>one.menuTitle(today:one.start).count,"earlier day includes date")
        check(wl("CPU  48.0 °C")=="CPU  48.0 °C","numeric labels")
        check((try! result.report.render(json:true))==originalReport && m.config.bar==config,"schema stable")
        check(Set(PageCommand.catalog.map(\.id)).count==30 && Set(PageCommand.catalog.map(\.page))==Set(SectionID.allCases),"all pages")
        check(PageCommand.search("ssd wear",desktop:false).first?.tab==1,"SSD query")
        check(PageCommand.search("睡眠",desktop:true).isEmpty && PageCommand.search("sleep",desktop:false).first?.page == .battery,"desktop")
        for cmd in PageCommand.catalog {
            cmd.open(m)
            check(m.visiblePage==cmd.page,"search destination "+cmd.title)
        }
        m.navigate(to:.overview)
        await snap("EnglishDark")
        window.appearance=NSAppearance(named:.aqua)
        let opts=NSHostingView(rootView:OptionsView(m:m).background(Color.panel))
        opts.setFrameSize(opts.fittingSize)
        check(opts.frame.height<=610 && opts.frame.width<=440,"popover")
        saveView(opts,"EnglishSettings")
        let englishRelease=NSHostingView(rootView:ReleaseCenter(m:m,storage:m.storage))
        englishRelease.setFrameSize(englishRelease.fittingSize)
        saveView(englishRelease,"EnglishRelease")
        let key=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.command],timestamp:ProcessInfo.processInfo.systemUptime,
            windowNumber:window.windowNumber,context:nil,characters:"f",charactersIgnoringModifiers:"f",isARepeat:false,keyCode:3)!
        check(NSApp.mainMenu!.performKeyEquivalent(with:key) && m.finderVisible,"finder shortcut")
        try? await Task.sleep(nanoseconds:650_000_000)
        guard let sheet=window.attachedSheet,let root=sheet.contentView else {fatalError("sheet missing")}
        func firstField(_ view:NSView)->NSTextField? {
            if let f=view as? NSTextField,f.isEditable {return f}
            for child in view.subviews {if let found=firstField(child){return found}}
            return nil
        }
        guard let f=firstField(root) else {fatalError("missing field")}
        _=sheet.makeFirstResponder(f)
        f.stringValue="SSD"
        f.delegate?.controlTextDidChange?(Notification(name:NSControl.textDidChangeNotification,object:f))
        try? await Task.sleep(nanoseconds:240_000_000)
        saveView(root,"EnglishFind")
        func command(_ selector:Selector) async {
            let editor=(f.currentEditor() as? NSTextView) ?? NSTextView()
            check(f.delegate?.control?(f,textView:editor,doCommandBy:selector)==true,"key command")
            try? await Task.sleep(nanoseconds:250_000_000)
        }
        await command(#selector(NSResponder.moveDown(_:)))
        await command(#selector(NSResponder.insertNewline(_:)))
        check(!m.finderVisible && m.page == .disks && m.diskTab==1,"arrow and return")
        m.language = .zh
        m.navigate(to:.home)
        await snap("ChineseAgain")
        check(!WLStrings.english && m.history.rows.count==count && keyItems.first!.0.title=="总览","roundtrip")
        check(savedLocale==UserDefaults.standard.string(forKey:WLStrings.key),"no user settings writes")
        let userLayout=m.config.layouts[0].slots
        check(userLayout.contains(.fan) && !m.layout(0).slots.contains(.fan) && Set(m.layout(0).slots).count==7,"no fan layout")
        let savedBar=["双行网速",LensValue.fan.rawValue,"隐藏"]
        m.config.bar=savedBar
        check(m.visibleBar==["双行网速",LensValue.gpuTemp.rawValue,"隐藏"] && m.config.bar==savedBar,"adaptive bar")
        let noBattery=MetricAvailability(systemOnly:true,fans:false,input:false)
        for layout in m.config.layouts {
            let slots=noBattery.slots(layout.slots)
            check(slots.allSatisfy(noBattery.supports) && Set(slots).count==7,"unique desktop slots")
        }
        check(!noBattery.options.contains(.input) && !noBattery.options.contains(.level) && !noBattery.options.contains(.fan),"hide absent data in editor")
        var fanRow=reference
        fanRow.time=Date();fanRow.heat?["F0Ac"]=0
        m.accept(fanRow)
        check(m.layout(0).slots==userLayout && m.visibleBar==savedBar && LensValue.fan.show(m)=="0 rpm","restore actual zero")
        fanRow.time=Date();fanRow.heat?["F0Ac"]=nil
        m.accept(fanRow)
        check(m.visibleBar==savedBar && LensValue.fan.show(m)=="—","preserve positions on transient drop")
        m.config.bar=config
        m.language=base
        print("Bilingual and search tests passed",WLStrings.table.count,"translations",PageCommand.catalog.count,"destinations")
        print(checks,"checkup and integration checks passed")
    }
}
