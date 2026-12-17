import SwiftUI
import AppKit

// Exercise actual SwiftUI views against synthetic, reproducible readings. The
// test process only sends AppKit events to its own isolated validation window.
extension AppDelegate {
    func runValidation() {
        let dir=URL(fileURLWithPath:CommandLine.arguments[1])
        monitor.isTest=true
        monitor.archive.open(dir.appendingPathComponent("db"),history:monitor.history)
        window.appearance=NSAppearance(named:.aqua)
        window.setContentSize(NSSize(width:894,height:728))
        window.orderBack(nil)
        Task { @MainActor in
            await checkPlots(dir)
            monitor.stop()
            NSApp.terminate(nil)
        }
    }

    private func checkPlots(_ dir:URL) async {
        let m=monitor
        let now=Date()
        let base=Int(now.timeIntervalSince1970)/900*900
        var records=[TrendBucket]()
        for i in 0...48 where !(17...21).contains(i) {
            var slot=TrendBucket(start:base+(i-48)*900)
            let baseline=17+sin(Double(i)/4)*5+cos(Double(i)/1.3)*2
            for j in -3...3 {
                slot.values[TrendSignal.load.id].add(baseline+Double(j)*(1+0.6*cos(Double(i)*1.2)))
                slot.values[TrendSignal.battery.id].add((i<18 ? 7:-10)+Double(j)*3)
            }
            records.append(slot)
            m.archive.save(8,slot.id.uuidString,Date(timeIntervalSince1970:Double(slot.start)),slot)
        }
        for n in 0..<28 where n != 12 {
            let day=Calendar.current.date(byAdding:.day,value:-n,to:m.journal.day(now))!
            var log=DayLog(id:day,full:4640+n*4,design:5880,cycle:180-n)
            log.thermalCount=1;log.thermalSum=35+sin(Double(n)*0.7)*3
            log.diskSeconds=904;log.wear=n>11 ? 4:5;log.written=3e9
            m.archive.save(4,String(Int(day.timeIntervalSince1970)),day,log)
        }
        m.archive.flush()
        m.journal.open(m.history)
        let summary=TrendStore.plot(m.archive,signal:.load,days:7,now:now).focused
        precondition(summary.slots.count==49 && summary.slots[18].average==nil)
        precondition(summary.summary.n==44*7 && summary.slots[0].average != nil)
        let signed=TrendPlot(rows:records,signal:.battery,days:7,now:now).focused
        let size=CGSize(width:810,height:196)
        let axis=HistoryScale(signed,signal:.battery,size:size)
        precondition(axis.high == -axis.low && axis.y(0)==98)
        for i in signed.slots.indices {precondition(axis.index(at:axis.x(i))==i)}
        let one=TrendPlot(rows:[records[0]],signal:.load,days:7,now:now).focused
        let singleton=HistoryScale(one,signal:.load,size:size)
        precondition(singleton.index(at:singleton.x(0))==0 && singleton.index(at:0)==nil)
        let shape=ChartStyle.trace([CGPoint(x:0,y:0),CGPoint(x:3,y:12),CGPoint(x:10,y:10),CGPoint(x:12,y:1)])
        precondition(shape.boundingRect.minY>=0 && shape.boundingRect.maxY<=12)
        let columns=ChartStyle.Columns(values:[4,-8,11,nil,0,7],xs:[0,1,1.5,40,80,100],bounds:0...100)
        precondition(columns.bars.count==3 && columns.bars[0].lo == -8 && columns.bars[0].hi==11)
        precondition(columns.bars[1].lo==0 && columns.bars[1].hi==0)
        let missing=ChartStyle.Columns(values:[nil,.infinity,.nan],xs:[0,1,2],bounds:0...20)
        precondition(missing.bars.isEmpty)

        var row=Reading(time:now,measured:true,external:true,percent:79,flow:.charging,battery:10,input:29,load:19,
                        voltage:12100,current:829,cycles:180,capacity:3670,fullCapacity:4640,design:5880,
                        livePower:"SMC",temperature:32,thermalPressure:"正常",smcLoad:true,smcInput:true)
        for i in 0...59 {
            let t=Double(i)
            row.time=now.addingTimeInterval((t-59)*2)
            row.load=16+cos(t/2)*3+sin(t/6)*3
            row.external=i<26 || i>=40
            row.battery=row.external==true ? 9+sin(t/5)*4:-(row.load!+0.4)
            row.input=row.external==true ? row.load!+row.battery!+1.3:nil
            row.heat=["performance":54+cos(t*0.53)*5+sin(t/2.5)*4,"efficiency":45,"graphics":47+cos(t/4)*3,
                      "battery":32,"power":44,"ssd":40,"F0Ac":1300]
            if (41...43).contains(i) {row.heat?["performance"]=nil}
            if i<59 {m.history.record(row,now:now)} else {m.accept(row)}
            let v=19.9+sin(t/1.6)*0.05
            var port=PortReport(id:"charge",name:"MagSafe 3",active:true,headline:"供电测试",subtitle:"")
            port.inputRail=true
            if let input=row.input {port.meter=Meter(w:input,v:v,a:input/v,origin:"模拟输入")}
            var report=HardwareReport(ports:[port])
            report.time=row.time
            m.acceptHardware(report)
        }
        let energy=TracePair.energy.series(m,60)
        precondition(energy.hasBattery && energy.battery.count==60 && energy.first[31]==nil && energy.battery[31]!<0)
        precondition(energy.first[49] != nil && energy.battery[49]!>0)
        let thermal=TracePair.thermal.series(m)
        precondition(!thermal.hasBattery && thermal.domain.lowerBound>0 && energy.domain.lowerBound==0)
        for value in (thermal.first+thermal.second).compactMap({$0}) {
            precondition(thermal.domain.contains(value))
        }
        let cpu=HeatZone("performance","CPU","cpu",[],"")
        let temperature=ThermalTrend(history:m.history,zone:cpu,seconds:60)
        precondition(temperature.raw.count==28 && temperature.sample(at:now.addingTimeInterval(-34))==nil)
        precondition(temperature.sample(at:now)?.value==row.heat?["performance"])
        let dense=History()
        precondition(ThermalTrend(history:dense,zone:cpu,seconds:60).peak==nil)
        for i in 0...3600 {
            var s=row
            s.time=now.addingTimeInterval(Double(i-3600)*2)
            s.heat?["performance"]=i==1098 ? nil:45+Double(i%100)/5
            if i==402 || i==405 {s.heat?["performance"]=77.5}
            dense.record(s,now:now)
        }
        let heat=ThermalTrend(history:dense,zone:cpu,seconds:7200)
        precondition(heat.raw.count==3600 && heat.raw.count>heat.points.count)
        let peakTime=now.addingTimeInterval(Double(405-3600)*2)
        precondition(heat.maxT==77.5 && heat.peak?.time==peakTime)
        precondition(heat.points.contains{$0.time==peakTime && $0.value==heat.maxT})
        let recent=ThermalTrend(history:dense,zone:cpu,seconds:3600)
        precondition(recent.maxT==64.8 && recent.peak?.time==now.addingTimeInterval(-2))
        precondition(heat.sample(at:now.addingTimeInterval(Double(1098-3600)*2))==nil)
        let time=now.addingTimeInterval(Double(1554-3600)*2)
        precondition(heat.sample(at:time)?.value==55.8)
        print("Chart geometry, thermal lookup, signed columns and archive ranges passed")
        fflush(stdout)
        @MainActor func card<V:View>(_ name:String,_ content:V) {
            let view=NSHostingView(rootView:content.foregroundStyle(Color.ink).frame(width:810)
                .padding(14).background(Color.page))
            view.appearance=NSAppearance(named:.aqua)
            view.setFrameSize(view.fittingSize)
            view.layoutSubtreeIfNeeded();view.displayIfNeeded()
            let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            try! rep.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent(name+".png"))
        }
        card("SignedHistory",Card("电池净功率","battery.75"){TrendChart(data:signed,signal:.battery)})
        card("Daily",VStack(spacing:12){HealthReview(m:m)})
        card("DenseHeat",Card("CPU 温度","thermometer"){HeatGraph(trend:heat).frame(height:148)})
        card("RecentHeat",Card("CPU 温度","thermometer"){HeatGraph(trend:recent).frame(height:148)})
        var charge=PowerRun(m.history.rows.first!,nil,manual:false,label:"模拟充电")
        var previous=m.history.rows.first
        for point in m.history.rows.dropFirst() {charge.add(point,last:previous);previous=point}
        card("Run",RunCard(run:charge))
        card("Desktop",VStack {ForEach(1...3,id:\.self){idx in DesktopContent(m:m,kind:idx)}})
        @MainActor func snapshot(_ name:String,delay:UInt64=320) async {
            try? await Task.sleep(nanoseconds:delay*1_000_000)
            host.layoutSubtreeIfNeeded();host.displayIfNeeded()
            let view=host.superview!
            let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            try! rep.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent(name+".png"))
            print("Rendered",name)
            fflush(stdout)
        }
        @MainActor func region(_ rect:CGRect)->Data {
            let view=host.superview!
            let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            let scale=CGFloat(rep.pixelsWide)/view.bounds.width
            let crop=rep.cgImage!.cropping(to:rect.applying(CGAffineTransform(scaleX:scale,y:scale)))!
            return NSBitmapImageRep(cgImage:crop).representation(using:.png,properties:[:])!
        }
        var counter=0
        @MainActor func click(_ x:CGFloat,_ y:CGFloat) {
            for kind:NSEvent.EventType in [.leftMouseDown,.leftMouseUp] {
                let event=NSEvent.mouseEvent(with:kind,location:NSPoint(x:x,y:host.bounds.height-y),modifierFlags:[],
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
                    eventNumber:counter,clickCount:1,pressure:kind == .leftMouseDown ? 1:0)!
                window.sendEvent(event)
            }
            counter+=1
        }
        m.navigate(to:.overview)
        await snapshot("Summary")
        m.navigate(to:.heat)
        await snapshot("Heat")
        let heatLabel=CGRect(x:610,y:207,width:250,height:31)
        let initialTemperature=region(heatLabel)
        click(345,284)
        await snapshot("HeatFixed")
        precondition(region(heatLabel) != initialTemperature,"Temperature selection was not displayed")
        click(345,284)
        await snapshot("HeatCleared")
        precondition(region(heatLabel)==initialTemperature,"Temperature failed to return to live")
        m.navigate(to:.records);m.recordTab=3
        await snapshot("History",delay:680)
        let historyLabel=CGRect(x:32,y:210,width:800,height:55)
        let initialHistory=region(historyLabel)
        click(295,355)
        await snapshot("HistoryFixed")
        precondition(region(historyLabel) != initialHistory,"History range selection was not displayed")
        click(295,355)
        await snapshot("HistoryCleared")
        precondition(region(historyLabel)==initialHistory,"History failed to return to summary")
        m.navigate(to:.ports);m.detailTab=0
        await snapshot("Port")
        m.navigate(to:.battery);m.batteryTab=0
        window.setContentSize(NSSize(width:894,height:1180))
        await snapshot("Health")
        window.setContentSize(NSSize(width:760,height:670))
        window.appearance=NSAppearance(named:.darkAqua)
        m.navigate(to:.heat)
        await snapshot("HeatDark")
        m.navigate(to:.records);m.recordTab=3
        await snapshot("HistoryDark",delay:650)
        m.navigate(to:.overview)
        await snapshot("SummaryDark")
        print("Standalone chart checks completed")
    }
}
