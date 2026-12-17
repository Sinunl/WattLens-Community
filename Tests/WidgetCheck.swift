import Foundation
import WidgetKit
import SwiftUI
import AppKit
@main struct WidgetCheck {
    @MainActor static func main() {
        let entry=PowerTimeline().read(save:false)
        print("Timeline snapshot available",entry.energy != nil,"power available",entry.energy?.battery != nil)
        let points=(0..<34).map { i -> WidgetPoint in
            let watts:Double=i<14 ? -10+sin(Double(i))*3:i<18 ? 0:18+sin(Double(i)*0.5)*4
            return WidgetPoint(date:entry.date.addingTimeInterval(Double(i-33)*900),watts:watts)
        }
        let columns=ChartStyle.Columns(values:[-9,6,0,nil,3],xs:[0,1,50,80,160],bounds:0...160)
        precondition(columns.bars.count==3 && columns.bars.first?.lo == -9 && columns.bars.first?.hi==6)
        precondition(columns.bars[1].hi==0 && columns.bars[1].lo==0 && columns.bars.last?.hi==3)
        let flat=ChartStyle.Columns(values:[-3,-3],xs:[0,160],bounds:0...160)
        precondition(flat.bars.map{$0.lo}==[-3,-3] && flat.bars.map{$0.hi}==[-3,-3])
        let battery=Reading.read(battery:["CurrentCapacity":68,"MaxCapacity":100,"IsCharging":true,
            "ExternalConnected":true,"Voltage":12000,"InstantAmperage":1600,
            "PowerTelemetryData":["BatteryPower":19200,"SystemPowerIn":38000,"SystemLoad":17200]])
        precondition(battery?.percent==68)
        let sample=WidgetSample(date:entry.date,energy:battery,points:points)
        let view=EnergyWidgetView(entry:sample)
        let sizes:[(WidgetFamily,CGFloat,CGFloat)]=[(.systemSmall,155,155),(.systemMedium,329,155),(.systemLarge,329,345)]
        for (family,width,height) in sizes {
            let canvas=view.venturaContent(for:family).frame(width:width,height:height)
            let renderer=ImageRenderer(content:canvas)
            renderer.scale=2
            guard let image=renderer.cgImage else {fatalError("Widget rendering failed")}
            precondition(image.width==Int(width*2) && image.height==Int(height*2))
            if let path=CommandLine.arguments.dropFirst().first {
                let url=URL(fileURLWithPath:path).appendingPathComponent("Ventura-\(family).png")
                let data=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!
                try! data.write(to:url,options:.atomic)
            }
        }
        let live=WidgetSystem.read()
        precondition(live.total>0 && live.threads>0 && (live.fraction.map{(0...1).contains($0)} ?? true))
        for (label,form,used) in [("Desktop",MacForm.desktop,UInt64(12)<<30),("Missing",MacForm.laptop,nil)] {
            let s=WidgetSystem(form:form,pressure:used==nil ? "较高":"正常",total:UInt64(16)<<30,used:used,threads:10)
            precondition(s.fraction==(used==nil ? nil:0.75))
            let model=WidgetSample(date:entry.date,energy:nil,points:[],system:s)
            for (family,width,height) in sizes {
                let view=EnergyWidgetView(entry:model).venturaContent(for:family).frame(width:width,height:height)
                let renderer=ImageRenderer(content:view);renderer.scale=2
                guard let image=renderer.cgImage else {fatalError("System widget rendering failed")}
                precondition(image.width==Int(width*2) && image.height==Int(height*2))
                if let path=CommandLine.arguments.dropFirst().first {
                    let url=URL(fileURLWithPath:path).appendingPathComponent("\(label)-\(family).png")
                    try! NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!.write(to:url,options:.atomic)
                }
            }
        }
        print("Widgets: battery, desktop and missing sensors rendered in all three sizes. Local form",live.form.rawValue,"memory",live.used != nil)
    }
}
