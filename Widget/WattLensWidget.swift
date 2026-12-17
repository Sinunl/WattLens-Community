import WidgetKit
import SwiftUI

struct WidgetPoint:Codable {
    let date:Date
    let watts:Double
}

// Same definition of occupied memory as Live.c. Sandboxed reads can
// fail. Keep the thermal reading and omit the utilization bar in that case.
struct WidgetSystem {
    let form:MacForm
    let pressure:String
    let total:UInt64
    let used:UInt64?
    let threads:Int

    static func read()->Self {
        let info=ProcessInfo.processInfo
        let pressure:String
        switch info.thermalState {
        case .nominal:pressure="正常"
        case .fair:pressure="轻度"
        case .serious:pressure="较高"
        case .critical:pressure="很高"
        @unknown default:pressure="未知"
        }
        var vm=vm_statistics64()
        var n=mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let host=mach_host_self()
        defer {mach_port_deallocate(mach_task_self_,host)}
        let result=withUnsafeMutablePointer(to:&vm) { ptr in
            ptr.withMemoryRebound(to:integer_t.self,capacity:Int(n)) {
                host_statistics64(host,HOST_VM_INFO64,$0,&n)
            }
        }
        let pages=UInt64(vm.wire_count)+UInt64(vm.compressor_page_count)+UInt64(max(0,Int(vm.internal_page_count)-Int(vm.purgeable_count)))
        let total=info.physicalMemory
        let used=result==KERN_SUCCESS && pages>0 && total>0 ? min(total,pages*UInt64(vm_page_size)):nil
        return Self(form:MacForm.current,pressure:pressure,total:total,used:used,threads:info.processorCount)
    }
    var fraction:Double? {guard let used,total>0,used<=total else {return nil};return Double(used)/Double(total)}
    var status:String {form == .desktop ? "系统概览":"暂无电池读数"}
    func size(_ bytes:UInt64)->String {String(format:"%.1f GB",Double(bytes)/1073741824)}
}

struct WidgetSample: TimelineEntry {
    let date:Date
    let energy:Reading?
    let points:[WidgetPoint]
    var system:WidgetSystem?=nil
}

struct PowerTimeline: TimelineProvider {
    typealias Entry=WidgetSample
    func placeholder(in context:Context)->Entry {
        Entry(date:Date(),energy:nil,points:[])
    }
    func read(save:Bool)->Entry {
        let defaults=UserDefaults.standard
        let key="chargeSamples"
        let reading=Sensor.sample()
        let now=Date()
        if reading==nil || (reading?.percent==nil && reading?.battery==nil && reading?.load==nil && reading?.input==nil) {
            return Entry(date:now,energy:nil,points:[],system:WidgetSystem.read())
        }
        var samples=[WidgetPoint]()
        if let data=defaults.data(forKey:key),let decoded=try? JSONDecoder().decode([WidgetPoint].self,from:data) {
            samples=decoded.filter { (0...86400).contains(now.timeIntervalSince($0.date)) }
        }
        if let r=reading,let w=r.battery,samples.last.map({$0.date<r.time}) ?? true, (0..<180).contains(now.timeIntervalSince(r.time)) {
            samples.append(WidgetPoint(date:r.time,watts:w))
        }
        samples=Array(samples.suffix(96))
        if save, let data=try? JSONEncoder().encode(samples){ defaults.set(data,forKey:key) }
        return Entry(date:now,energy:reading,points:samples)
    }
    func getSnapshot(in context: Context,completion:@escaping (Entry)->Void) { completion(read(save:false)) }
    func getTimeline(in context:Context,completion:@escaping (Timeline<Entry>)->Void) {
        let entry=read(save:true)
        completion(Timeline(entries:[entry],policy:.after(entry.date.addingTimeInterval(900))))
    }
}

struct EnergyWidgetView:View {
    @Environment(\.widgetFamily) var family
    let entry:WidgetSample
    private func watts(_ x:Double?)->String { x.map{decimal($0)+" W"} ?? "—" }
    var body:some View {
        if #available(macOS 14.0, *) {
            content(for:family).containerBackground(.background,for:.widget)
        } else {
            venturaContent(for:family)
        }
    }
    func venturaContent(for family:WidgetFamily) -> some View {
        content(for:family).padding(12)
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
            .background(.background)
    }
    @ViewBuilder private func content(for family:WidgetFamily) -> some View {
        if let system=entry.system {systemContent(system,for:family)}
        else {batteryContent(for:family)}
    }
    private func systemContent(_ s:WidgetSystem,for family:WidgetFamily) -> some View {
        let small=family == .systemSmall
        let color:Color=["较高","很高"].contains(s.pressure) ? .orangeInk:.jade
        return VStack(alignment:.leading,spacing:small ? 6:8) {
            HStack {
                Image(systemName:"waveform.path.ecg").foregroundStyle(color)
                Text(wl("WattLens")).bold()
                Spacer()
                if !small {Text(wl(s.status)).foregroundStyle(.secondary)}
            }.font(.caption)
            HStack(alignment:.firstTextBaseline) {
                Text(s.fraction.map{String(Int(($0*100).rounded()))+"%"} ?? "—")
                    .font(.system(size:small ? 22:25,weight:.semibold,design:.rounded))
                Text(wl("内存占用")).font(.caption).foregroundStyle(.secondary)
                if !small {
                    Spacer()
                    if let used=s.used {Text(s.size(used)+" / "+s.size(s.total)).font(.caption)}
                }
            }
            if let fraction=s.fraction {
                GeometryReader { g in
                    Capsule().fill(.secondary.opacity(0.15)).overlay(alignment:.leading) {
                        Capsule().fill(Color.jade).frame(width:g.size.width*fraction)
                    }
                }.frame(height:5).accessibilityHidden(true)
            }
            HStack {
                Text(wl("系统热压力"))
                Spacer()
                Text(wl(s.pressure)).bold().foregroundStyle(color)
            }.font(.caption)
            if family == .systemLarge {
                Divider().padding(.vertical,8)
                HStack {Text(wl("物理内存"));Spacer();Text(s.total>0 ? s.size(s.total):"—")}
                HStack {Text(wl("逻辑处理器"));Spacer();Text(String(s.threads))}
                Spacer(minLength:0)
                Text(wl(s.form == .desktop ? "台式机显示系统数据，按系统调度更新。":"电池暂时没有读数，已显示系统数据。"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            HStack {
                Text(wl(small && s.form != .desktop ? "无电池读数":"采样时间"))
                Spacer()
                Text(entry.date,style:.time)
            }.font(.caption2).foregroundStyle(.secondary)
        }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.74)
    }
    private func batteryContent(for family:WidgetFamily) -> some View {
        let r=entry.energy
        let tint:Color=r?.flow.losing == true ? .orangeInk : .jade
        return VStack(alignment:.leading,spacing:6) {
            HStack {
                Image(systemName:"waveform.path.ecg").foregroundStyle(tint)
                Text(wl("WattLens")).bold()
                Spacer()
                Text(wl(r?.percent.map{"\($0)%"} ?? "—"))
            }.font(.caption)
            HStack {
                Text(wl(r?.battery.map{signedDecimal($0)+" W"} ?? "— W"))
                    .font(.system(size:24,weight:.semibold,design:.rounded)).foregroundStyle(tint)
                Spacer()
                if family != .systemSmall {Text(wl(r?.flow.rawValue ?? "等待读数")).font(.headline)}
            }
            if entry.points.count>=2 {
                MiniPlot(data:entry.points.map{Optional($0.watts)},mode:.battery,times:entry.points.map(\.date))
                    .padding(.vertical,2)
                    .accessibilityLabel(wl("电池净功率，绿色向上为充电，橙色向下为放电"))
            } else {Text(wl("等待功率趋势")).font(.caption2).foregroundStyle(.secondary).frame(maxHeight:.infinity)}
            if family != .systemSmall {
                HStack {
                    Text(wl("输入  "+watts(r?.displayedInput)))
                    Spacer()
                    Text(wl("整机  "+watts(r?.load)))
                }.font(.caption)
            }
            if family == .systemLarge {
                Divider()
                HStack {
                    Text(wl(r?.adapter?.port ?? (r?.external == false ? "电池供电" : "电源")))
                    Spacer()
                    Text(wl(r?.adapter?.selected.map{$0.label} ?? "—"))
                }.font(.caption)
                Text(wl("电池净功率 · 按系统调度更新")).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text(wl(family == .systemSmall ? r?.flow.rawValue ?? "等待读数" : "采样时间"))
                Spacer()
                Text(r?.time ?? entry.date,style:.time)
            }.font(.caption2).foregroundStyle(.secondary)
        }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
    }
}
#if !WIDGET_TEST
@main
struct WattLensWidget:Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind:"WattLensCommunityBattery",provider:PowerTimeline()) {
            EnergyWidgetView(entry:$0)
        }
        .configurationDisplayName(wl("电池与系统"))
        .description(wl("查看电池净功率及趋势。无电池读数时显示内存占用和系统热压力。"))
        .supportedFamilies([.systemSmall,.systemMedium,.systemLarge])
    }
}
#endif
