import AppKit
import SwiftUI

// Only the isolated validation window receives events. Use known samples to
// check the sign, timing and peak selection independently of current AC power.
extension AppDelegate {
    func runValidation() {
        let dir=URL(fileURLWithPath:CommandLine.arguments[1])
        monitor.isTest=true
        monitor.archive.open(dir.appendingPathComponent("db"),history:monitor.history)
        window.appearance=NSAppearance(named:.aqua)
        window.setContentSize(NSSize(width:894,height:728))
        window.orderBack(nil)
        Task { @MainActor in
            await checkChart(dir)
            monitor.stop()
            NSApp.terminate(nil)
        }
    }

    private func checkChart(_ dir:URL) async {
        let m=monitor
        let now=Date()
        let load:[Double]=[10.2,10.6,11.4,12.3,11.6,14.8,17.1,16.6,15,14.2,12.8,12.2,11.4,10.1,9.7,
                           10.6,11.9,12.5,14.6,15.3,13.2,12.3,13,11.9,9.8,9.4,10.9,13.1,12.4,11.7]
        let charge:[Double]=[7,8,8.9,9.7,11.3,11,10.8,10.5,12,11.3,11.2,10.1,10,11.7,11.9]
        let points=load.indices.map { i -> Reading in
            let ac=i<charge.count
            return Reading(time:now.addingTimeInterval(Double(i-29)*2),measured:true,external:ac,percent:82,
                           flow:ac ? .charging:.discharging,battery:ac ? charge[i]:-(load[i]+0.2),
                           input:ac ? load[i]+charge[i]+1.6:nil,load:load[i],voltage:12100,current:ac ? 860:-983,
                           cycles:204,capacity:4510,fullCapacity:5500,design:5800,minutes:ac ? 65:275,
                           livePower:"SMC",temperature:33.4,smcLoad:true,smcInput:ac)
        }
        for point in points.dropLast(){m.history.record(point,now:now)}
        m.accept(points.last)
        m.navigate(to:.home)
        @MainActor func settle() async {
            try? await Task.sleep(nanoseconds:250_000_000)
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
        }
        @MainActor @discardableResult func capture(_ name:String)->Data {
            let root=host.superview!
            let rep=root.bitmapImageRepForCachingDisplay(in:root.bounds)!
            root.cacheDisplay(in:root.bounds,to:rep)
            let scale=CGFloat(rep.pixelsWide)/root.bounds.width
            func region(_ frame:CGRect)->Data {
                let area=frame.applying(CGAffineTransform(scaleX:scale,y:scale))
                let crop=rep.cgImage!.cropping(to:area)!
                return NSBitmapImageRep(cgImage:crop).representation(using:.png,properties:[:])!
            }
            try! rep.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent(name+".png"))
            let card=CGRect(x:8,y:244,width:root.bounds.width-16,height:root.bounds.height-482)
            try! region(card).write(to:dir.appendingPathComponent(name+"-Chart.png"))
            print(name,host.bounds.size)
            fflush(stdout)
            return region(CGRect(x:30,y:258,width:root.bounds.width-60,height:45))
        }
        var clicks=0
        @MainActor func click(_ x:CGFloat,_ y:CGFloat) async {
            for kind:NSEvent.EventType in [.leftMouseDown,.leftMouseUp] {
                let event=NSEvent.mouseEvent(with:kind,location:NSPoint(x:x,y:host.bounds.height-y),modifierFlags:[],
                      timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
                      eventNumber:clicks,clickCount:1,pressure:kind == .leftMouseDown ? 1:0)!
                window.sendEvent(event)
            }
            clicks+=1
            await settle()
        }
        await settle()
        precondition(m.visiblePage == .home)
        let live=capture("Light")
        await click(336,362)
        let selected=capture("Pinned")
        precondition(selected != live,"Click did not select a past sample")
        // Deliver movement to the real view at the test coordinate, without
        // taking over the user's pointer or activating a background window.
        let point=NSPoint(x:686,y:host.bounds.height-355)
        let target=host.hitTest(host.superview!.convert(point,from:nil))!
        let move=NSEvent.mouseEvent(with:.mouseMoved,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                                   windowNumber:window.windowNumber,context:nil,eventNumber:20,clickCount:0,pressure:0)!
        target.mouseMoved(with:move)
        await settle()
        let preview=capture("Hover")
        precondition(preview != selected && preview != live)
        target.mouseExited(with:move)
        await settle()
        precondition(capture("Exit")==selected,"Pointer exit should restore the fixed time")
        var next=points.last!
        next.time=now.addingTimeInterval(2)
        m.accept(next)
        await settle()
        precondition(capture("Advance")==selected,"New data moved the fixed readout")
        await click(128,286)
        let resumed=capture("Resumed")
        precondition(resumed != selected && resumed != live,"Clearing a pin should restore the new live sample")
        next.time=now.addingTimeInterval(4)
        next.battery = -10.3
        next.load=10.1
        m.accept(next)
        await settle()
        precondition(capture("LiveUpdate") != resumed,"New data did not invalidate the graph")
        await click(310,283)
        capture("UpperOnly")
        await click(310,283)
        await click(521,283)
        await click(738,283)
        capture("BatteryOnly")
        await click(310,283)
        window.appearance=NSAppearance(named:.darkAqua)
        window.setContentSize(NSSize(width:760,height:670))
        m.powerRange=900
        await settle()
        capture("Dark760")

        let size=CGSize(width:800,height:165)
        func plot(_ history:History,_ span:Span = .minute,_ channels:Set<Channel>=Set(Channel.allCases))->PowerChart {
            PowerChart(history:history,span:span,channels:channels,size:size)
        }
        let small=plot(m.history)
        precondition(!small.dense && small.count==31 && small.columns.count==31)
        precondition(small.columns[13].charge==charge.last && small.columns[13].discharge==nil)
        precondition(small.columns[14].charge==nil && small.columns[14].discharge != nil && small.columns[14].input==nil)
        precondition(small.loadSegments.count==1 && small.loadSegments[0].count==31)
        let onlyBattery=plot(m.history,.minute,[.battery])
        let onlyLoad=plot(m.history,.minute,[.load])
        precondition(onlyBattery.system==nil && onlyBattery.battery!.top==onlyLoad.system!.top)
        precondition(onlyLoad.battery==nil && onlyLoad.columns.isEmpty && onlyLoad.system!.bottom==onlyBattery.battery!.bottom)

        let sparse=History()
        precondition(!plot(sparse).hasData)
        var single=points.last!
        single.time=now.addingTimeInterval(-40)
        single.input=99 // stale after unplugging
        single.battery=0
        sparse.record(single,now:now)
        let lone=plot(sparse)
        precondition(lone.count==1 && lone.columns[0].input==nil && lone.columns[0].hasZero)
        precondition(!plot(sparse,.minute,[.input]).hasData)
        sparse.record(points.last!,now:now)
        let gap=plot(sparse)
        precondition(gap.loadSegments.count==2 && gap.cursor(at:now.addingTimeInterval(-20),history:sparse).row==nil)
        precondition(gap.cursor(at:single.time,history:sparse).row?.battery==0)
        var resumedPoint=points.last!
        resumedPoint.time=now.addingTimeInterval(0.1)
        sparse.record(resumedPoint,now:now)
        let clustered=plot(sparse)
        precondition(clustered.dense && clustered.columns.count==2 && clustered.loadSegments.count==2)

        let daily=History()
        for i in 0..<43200 {
            var r=points[0]
            r.time=now.addingTimeInterval(Double(i-43199)*2)
            r.battery=i==1235 ? 50:(i==1236 ? -44:7)
            r.input=i==1235 ? 110:18
            r.load=i==2222 ? nil:(i==7890 ? 62:10)
            daily.record(r,now:now)
        }
        let day=plot(daily,.day)
        precondition(day.count==43200 && day.dense && day.columns.count<140)
        precondition(!plot(daily,.day,[.load]).dense)
        precondition(day.columns.contains{$0.input==110 && $0.charge==50 && $0.discharge == -44})
        precondition(day.loadSegments.count==2 && day.system!.high>=110 && day.battery!.high>=50)
        precondition(day.loadSegments.joined().contains{$0.y==day.system!.y(62)})
        let source=daily.rows[daily.rows.startIndex+1237]
        let actual=day.cursor(at:day.date(at:day.x(source.time)),history:daily)
        precondition(actual.time==source.time && actual.row?.input==18 && actual.row?.battery==7)
        for span in Span.allCases {
            precondition(daily.powerWindow(seconds:Double(span.rawValue)).count==min(span.rawValue/2+1,43200))
        }
        daily.record(nil,now:now.addingTimeInterval(60))
        precondition(daily.rows.startIndex>0 && daily.powerWindow(seconds:60).count==31)
        print("Power chart checks passed: split, signs, stale input, zero, empty, one sample, sleep gap, dense peaks, raw cursor, five spans, trimmed slice")
    }
}
