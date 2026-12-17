import SwiftUI
import AppKit

enum LensValue:String,Codable,CaseIterable,Identifiable {
    case cpuTemp="CPU 温度",gpuTemp="GPU 温度",fan="风扇转速",batteryTemp="电池温度",ssdTemp="SSD 温度"
    case cpu="CPU 使用率",gpu="GPU 使用率",memory="内存占用",memoryGB="已用内存",swap="交换空间",freq="性能核频率"
    case battery="电池净功率",power="整机功耗",input="外接输入",level="电池电量",health="容量比",cycles="电池循环"
    case cpuW="CPU 功耗估算",gpuW="GPU 功耗估算",display="屏幕背光估算"
    case disk="磁盘占用",free="磁盘可用",read="磁盘读取",write="磁盘写入",wear="耐久度已用",today="今日写入"
    case up="上传速度",down="下载速度",upTotal="今日上传",downTotal="今日下载"
    var id:String {rawValue}
    var page:SectionID {
        switch self {
        case .cpuTemp,.gpuTemp,.fan,.batteryTemp,.ssdTemp:return .heat
        case .cpu,.gpu,.memory,.memoryGB,.swap,.freq,.cpuW,.gpuW,.display:return .performance
        case .battery,.power,.input,.level:return .home
        case .health,.cycles:return .battery
        case .disk,.free,.read,.write,.wear,.today:return .disks
        case .up,.down,.upTotal,.downTotal:return .network
        }
    }
    var icon:String {
        switch self {
        case .up,.upTotal:return "arrow.up"
        case .down,.downTotal:return "arrow.down"
        case .fan:return "fanblades"
        case .gpu,.gpuW:return "rectangle.3.group"
        case .memory,.memoryGB,.swap:return "memorychip"
        case .level,.battery:return "battery.75"
        case .power:return "bolt.fill"
        case .display:return "display"
        case .input:return "powerplug.fill"
        default:return page.icon
        }
    }
    @MainActor func show(_ m:Monitor,compact:Bool=false)->String {
        let r=m.stale ? nil:m.latest,p=m.pulse,drive=m.internalDrive,pool=drive?.pools.first
        func val(_ x:Double?,_ unit:String,_ places:Int=0)->String {
            x.map{decimal($0,places:places)+unit} ?? "—"
        }
        func pct(_ x:Double?)->String {val(x,"%")}
        func temp(_ x:Double?)->String{val(x,compact ? "°":"°C")}
        func size(_ x:Double?)->String {diskSize(x).replacingOccurrences(of:" ",with:compact ? "":" ")}
        func rate(_ x:Double?)->String {compact ? shortRate(x):diskSize(x,rate:true)}
        switch self {
        case .cpuTemp:return temp(r?.cpuTemperature)
        case .gpuTemp:return temp(r?.heat?["graphics"])
        case .batteryTemp:return temp(r?.temperature)
        case .ssdTemp:return temp(drive?.smart?.temperatureC ?? r?.heat?["flash"])
        case .fan:return val(Hardware.fans.compactMap{r?.heat?[$0]}.max(),compact ? "r":" rpm")
        case .cpu:return pct(p.cpu)
        case .gpu:return pct(p.gpu)
        case .memory:return pct(p.memoryPercent)
        case .memoryGB:return memorySize(p.memory).replacingOccurrences(of:" ",with:compact ? "":" ")
        case .swap:return memorySize(p.swap).replacingOccurrences(of:" ",with:compact ? "":" ")
        case .freq:return val(p.perf.map{$0/1000}," GHz",2)
        case .battery:return m.stale ? "—":r?.battery.map{signedDecimal($0)+" W"} ?? "—"
        case .input:return val(r?.displayedInput," W",1)
        case .power:return val(r?.load," W",1)
        case .level:return r?.percent.map{"\($0)%"} ?? "—"
        case .cycles:return r?.cycles.map{String($0)} ?? "—"
        case .health:return val(r?.capacityRatio,"%",1)
        case .cpuW:return val(p.cpuW ?? p.appW," W",2)
        case .gpuW:return val(p.gpuW," W",2)
        case .display:return val(p.displayW," W",2)
        case .disk:return pct(pool.map{$0.used*100/$0.size})
        case .free:return size(pool?.free)
        case .read:return rate(p.read)
        case .write:return rate(p.write)
        case .wear:return drive?.smart.map{"\($0.percentageUsed)%"} ?? "—"
        case .today:return size(m.journal.current.diskSeconds>0 ? m.journal.current.written:nil)
        case .up:return rate(p.up)
        case .down:return rate(p.down)
        case .upTotal:return size(m.journal.current.trafficSeconds>0 ? m.journal.current.upload:nil)
        case .downTotal:return size(m.journal.current.trafficSeconds>0 ? m.journal.current.download:nil)
        }
    }
}
func shortRate(_ x:Double?)->String{
    guard let x,x>=0,x.isFinite else {return "—"}
    if x==0 {return "0 K/s"}
    let unit=x>=1e9 ? "G":x>=1e6 ? "M":x>=1000 ? "K":"B"
    let v=x/(unit=="G" ? 1e9:unit=="M" ? 1e6:unit=="K" ? 1000:1)
    return decimal(v,places:v>=100 || unit=="B" ? 0:1)+" "+unit+"/s"
}
enum TracePair:String,CaseIterable,Codable,Identifiable {
    case network="网络流量",energy="电源变化",disk="磁盘读写",chip="芯片负载",thermal="芯片温度"
    var id:String {rawValue}
    var measures:[LensValue] {
        switch self {
        case .network:return [.up,.down]
        case .disk:return [.read,.write]
        case .chip:return [.cpu,.gpu]
        case .energy:return [.input,.power]
        case .thermal:return [.cpuTemp,.gpuTemp]
        }
    }
    func legend(_ systemOnly:Bool)->String {
        let note=self == .thermal ? "    两项共用局部温度刻度":self == .energy && !systemOnly ? "    电池绿充橙放":""
        return "蓝柱 · "+measures[0].rawValue+"    紫线 · "+measures[1].rawValue+note
    }
    @MainActor func series(_ m:Monitor,_ n:Int=45) -> TraceSeries {
        switch self {
        case .network: return TraceSeries(m.trend, limit:n, x:\.up, y:\.down)
        case .disk: return TraceSeries(m.trend, limit:n, x:\.read, y:\.write)
        case .chip: return TraceSeries(m.trend, limit:n, x:\.cpu, y:\.gpu)
        case .energy:
            return TraceSeries(m.history.rows, limit:n, x:{ $0.displayedInput }, y:{ $0.load }, includeBattery:!m.systemOnly)
        case .thermal: return TraceSeries(m.history.rows, limit:n, x:{ $0.cpuTemperature }, y:{ $0.heat?["graphics"] },temperature:true)
        }
    }
}
struct LensLayout:Codable {
    var slots:[LensValue]
    var graph:TracePair
}
extension Monitor {
    // Direct links choose the appropriate detail. Ordinary hub clicks keep
    // the last page and subpage instead.
    func prepareDetail(for metric:LensValue) {
        switch metric {
        case .memory,.memoryGB,.swap: performanceTab=2
        case .gpu,.freq,.cpuW,.gpuW,.display: performanceTab=1
        case .cpu: performanceTab=0
        case .cpuTemp:
            let heat=latest?.heat
            heatZone=(heat?["efficiency"] ?? -1) > (heat?["performance"] ?? -1) ? "efficiency":"performance"
        case .batteryTemp: heatZone="battery"
        case .gpuTemp: heatZone="graphics"
        case .ssdTemp: heatZone="flash"
        case .health,.cycles: batteryTab=0
        case .disk,.free,.read,.write,.wear,.today:
            if let drive=internalDrive,storage.selected != drive.id {storage.choose(drive.id)}
            diskTab=(metric == .today || metric == .wear) ? 1:0
        case .up,.down: netTab=0
        case .upTotal,.downTotal: netTab=1
        case .fan,.battery,.power,.input,.level: break
        }
    }

    var metrics:MetricAvailability {
        MetricAvailability(systemOnly:systemOnly,fans:latest==nil || fanReported,
                           input:!systemOnly || systemInputReported)
    }
    func layout(_ tab:Int)->LensLayout {
        var value=config.layouts[tab]
        value.slots=metrics.slots(value.slots)
        return value
    }
    var visibleBar:[String] {metrics.bar(config.bar)}
}

// A missing first reading means unavailable for now. A zero is a reading.
// Do not rewrite the user's saved choices or shuffle slots on transient gaps.
struct MetricAvailability {
    let systemOnly:Bool,fans:Bool,input:Bool
    func supports(_ value:LensValue)->Bool {
        switch value {
        case .fan:return fans
        case .level,.health,.battery,.cycles,.batteryTemp:return !systemOnly
        case .input:return input
        default:return true
        }
    }
    var options:[LensValue] {LensValue.allCases.filter(supports)}
    func slots(_ source:[LensValue])->[LensValue] {
        var used=Set(source.filter(supports))
        return source.map{original in
            guard !supports(original) else {return original}
            let preferred:LensValue
            switch original {
            case .fan,.health:preferred = .gpuTemp
            case .batteryTemp:preferred = .cpuTemp
            case .cycles:preferred = .fan
            case .battery:preferred = .cpuW
            case .level:preferred = .gpuW
            default:preferred = .cpu
            }
            let fallback=[preferred,.memory,.cpu,.disk,.memoryGB,.up,.down,.free,.read,.write]
            let next=fallback.first{supports($0) && !used.contains($0)} ?? .cpu
            used.insert(next)
            return next
        }
    }
    func bar(_ source:[String])->[String] {
        let values=slots(source.compactMap{LensValue(rawValue:$0)})
        var i=0
        return source.map{key in
            guard LensValue(rawValue:key) != nil else {return ["双行网速","双行读写"].contains(key) ? key:"隐藏"}
            defer {i+=1}
            return values[i].rawValue
        }
    }
}
struct LensConfig:Codable {
    var layouts=[LensLayout(slots:[.cpuTemp,.fan,.disk,.cpu,.memory,.power,.battery],graph:.network),
                 LensLayout(slots:[.level,.input,.battery,.power,.batteryTemp,.health,.cycles],graph:.energy)]
    var bar=["双行网速","隐藏","隐藏"]
    var hideDock=false
    var customDesktop=false
    var economicalPorts=true
    var thresholds=AlarmSettings()
    init(){}
    init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        if let saved=try? c.decode([LensLayout].self,forKey:.layouts),saved.count==2,saved.allSatisfy({$0.slots.count==7}) {layouts=saved}
        if let saved=try? c.decode([String].self,forKey:.bar),saved.count==3 {bar=saved}
        hideDock=(try? c.decode(Bool.self,forKey:.hideDock)) ?? false
        economicalPorts=(try? c.decode(Bool.self,forKey:.economicalPorts)) ?? true
        customDesktop=(try? c.decode(Bool.self,forKey:.customDesktop)) ?? false
        thresholds=(try? c.decode(AlarmSettings.self,forKey:.thresholds)) ?? thresholds
    }
    var valid:Bool {layouts.count==2 && layouts.allSatisfy{$0.slots.count==7} && bar.count==3}
}

@MainActor enum StatusStrip {
    static func draw(_ m:Monitor)->(NSImage,String) {
        let opts=m.visibleBar.filter{$0 != "隐藏"}
        var columns=[(CGFloat,String,String?,String?)]()
        var hints=[String]()
        let mono=NSFont.monospacedDigitSystemFont(ofSize:9.4,weight:.medium)
        let normal=NSFont.monospacedDigitSystemFont(ofSize:11.5,weight:.medium)
        for key in opts {
            if key=="双行网速" || key=="双行读写" {
                let x=key=="双行网速"
                let a=(x ? "↑ ":wl("读")+" ")+shortRate(x ? m.pulse.up:m.pulse.read)
                let b=(x ? "↓ ":wl("写")+" ")+shortRate(x ? m.pulse.down:m.pulse.write)
                let width=max(61,ceil([a,b].map{($0 as NSString).size(withAttributes:[.font:mono]).width}.max() ?? 0)+2)
                columns.append((width,a,b,nil));hints.append(key+"  "+a+"  "+b)
            } else if let v=LensValue(rawValue:key) {
                let s=wl(v.show(m,compact:true))
                let w=max(46,ceil((s as NSString).size(withAttributes:[.font:normal]).width)+19)
                columns.append((w,s,nil,v.icon));hints.append(key+"  "+s)
            }
        }
        if columns.isEmpty {columns.append((24,"",nil,"waveform.path.ecg"))}
        let width=columns.reduce(CGFloat(13)){$0+$1.0}+CGFloat(columns.count-1)*5
        let image=NSImage(size:NSSize(width:width,height:22),flipped:false){_ in
            var x:CGFloat=13
            ("C" as NSString).draw(at:NSPoint(x:0,y:4),withAttributes:[.font:NSFont.systemFont(ofSize:12,weight:.bold),.foregroundColor:NSColor.black])
            for (w,first,second,icon) in columns {
                if let second {
                    let att:[NSAttributedString.Key:Any]=[.font:mono,.foregroundColor:NSColor.black]
                    (first as NSString).draw(at:NSPoint(x:x+1,y:10.25),withAttributes:att)
                    (second as NSString).draw(at:NSPoint(x:x+1,y:0),withAttributes:att)
                } else {
                    if let icon,let mark=NSImage(systemSymbolName:icon,accessibilityDescription:nil) {
                        let f=min(15/mark.size.width,14/mark.size.height),s=NSSize(width:mark.size.width*f,height:mark.size.height*f)
                        mark.draw(in:NSRect(x:x+(16-s.width)/2,y:(22-s.height)/2,width:s.width,height:s.height))
                    }
                    (first as NSString).draw(at:NSPoint(x:x+18,y:4),withAttributes:[.font:normal,.foregroundColor:NSColor.black])
                }
                x+=w+5
            }
            return true
        }
        image.isTemplate=true
        return (image,hints.map(wl).joined(separator:"\n"))
    }
}

struct TraceSeries: Equatable {
    let first: [Double?]
    let second: [Double?]
    let battery: [Double?]
    let temperature: Bool
    var hasBattery:Bool {battery.suffix(count).contains{$0 != nil}}
    let start: Date?
    let end: TimeInterval
    let interval: TimeInterval
    let growing: Bool
    let breaks: IndexSet

    // Compare temperatures on one scale with headroom on both sides.
    // Both sensors affect the bounds. The outgoing point never affects them.
    var domain:ClosedRange<Double> {
        let valid=[first,second].flatMap{$0.suffix(count)}.compactMap{$0}.filter{$0.isFinite && $0>=0}
        let high=valid.max() ?? 0
        if temperature,let minimum=valid.min() {
            return max(0,floor((minimum-3)/5)*5)...(ceil((high+3)/5)*5)
        }
        return 0...max(0.01,high)
    }

    // Keep the outgoing point just outside the viewport so that the left
    // segment stays drawn during a scroll. It does not extend the time range.
    var count: Int { first.count - (growing ? 0 : 1) }
    var hasFirst: Bool {first.suffix(count).contains{$0 != nil}}
    var hasSecond: Bool {second.suffix(count).contains{$0 != nil}}
    var steps: Int { max(12, count - 1) }
    var canScroll: Bool { count >= 3 && interval > 0 && interval <= 7 }

    init(_ history: [Pulse], limit: Int, x: KeyPath<Pulse,Double?>, y: KeyPath<Pulse,Double?>) {
        let rows = history.suffix(limit + 1)
        first = rows.map { $0[keyPath:x] }
        second = rows.map { $0[keyPath:y] }
        battery = []
        temperature = false
        start = rows.suffix(limit).first?.time
        end = rows.last?.time.timeIntervalSinceReferenceDate ?? 0
        interval = end - (rows.dropLast().last?.time.timeIntervalSinceReferenceDate ?? end)
        growing = history.count <= limit
        breaks = []
    }

    init(_ history: ArraySlice<Reading>, limit: Int, x: (Reading)->Double?, y: (Reading)->Double?, includeBattery:Bool=false, temperature:Bool=false) {
        let rows = history.suffix(limit + 1)
        first = rows.map(x)
        second = rows.map(y)
        self.temperature=temperature
        battery = includeBattery ? rows.map{ $0.battery }:[]
        start = rows.suffix(limit).first?.time
        end = rows.last?.time.timeIntervalSinceReferenceDate ?? 0
        growing = history.count <= limit
        var gaps = IndexSet()
        for i in rows.indices.dropFirst() where !rows[i].continuous(after:rows[i-1]) {
            gaps.insert(i-rows.startIndex)
        }
        breaks = gaps
        if let previous = rows.dropLast().last, !gaps.contains(rows.count - 1) {
            interval = end - previous.time.timeIntervalSinceReferenceDate
        } else {
            interval = 0
        }
    }
}

struct TwinPlot: View {
    @Environment(\.suppressDashboardMotion) private var covered
    let series: TraceSeries
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TraceLayer(series:series, reduceMotion:reduceMotion || covered)
            .equatable().padding(.horizontal,3).clipped()
    }
}

private struct TraceLayer: View, Equatable {
    let series: TraceSeries
    let reduceMotion: Bool

    var body: some View {
        ZStack {
            grid
            GeometryReader { region in
                let extra = series.growing ? 0 : region.size.width / CGFloat(series.steps)
                paths
                    .padding(.leading, -extra)
                    .transaction { $0.animation = nil }
                    .modifier(TraceScroll(end:series.end, interval:series.interval,
                                          count:series.count, growing:series.growing))
                    .animation(reduceMotion || !series.canScroll ? nil : LensMotion.reading, value:series.end)
            }
        }
    }

    // Both layers use the same vertical layout. The grid stays stationary
    // while the samples move one step, including the outgoing left sample.
    private func bounds(_ h:CGFloat)->(bottom:CGFloat,zero:CGFloat?) {
        if series.hasBattery {
            let band=max(5,min(h*0.34,h-13))
            return (max(5,h-band-5),h-band/2)
        }
        return (max(5,h-4),nil)
    }

    private var grid:some View {
        Canvas {ctx,size in
            let (base,zero)=bounds(size.height)
            for part:CGFloat in [0,0.5,1] {
                let y=4+(base-4)*part
                ChartStyle.guide(&ctx,from:CGPoint(x:0,y:y),to:CGPoint(x:size.width,y:y),baseline:part==1)
            }
            if let zero {
                ChartStyle.guide(&ctx,from:CGPoint(x:0,y:zero),to:CGPoint(x:size.width,y:zero),baseline:true)
            }
        }
    }

    private var paths:some View {
        Canvas {ctx,size in
            guard series.count>0,size.height>=10 else {return}
            let (base,zero)=bounds(size.height)
            let visible=series.count
            let domain=series.domain
            let steps=series.steps+(series.growing ? 0:1)
            let pad=max(2.5,min(9,size.width/CGFloat(steps)*0.40))
            let pitch=max(0.1,(size.width-2*pad)/CGFloat(steps))
            let width=max(0.8,min(17,pitch*0.70))
            func x(_ i:Int)->CGFloat {size.width-pad-CGFloat(series.first.count-1-i)*pitch}
            func y(_ n:Double)->CGFloat {
                let t=(n-domain.lowerBound)/(domain.upperBound-domain.lowerBound)
                return base-min(1,max(0,t))*(base-4)
            }
            var bars=Path()
            var line=[CGPoint?]()
            for i in series.first.indices {
                if let n=series.first[i], n.isFinite, n>=0 {
                    ChartStyle.column(&bars,width:width,x:x(i),y:y(n),zero:base)
                }
                if let n=series.second[i], n.isFinite, n>=0 {
                    line.append(CGPoint(x:x(i),y:y(n)))
                } else {line.append(nil)}
            }
            ctx.fill(bars,with:.color(.blueInk.opacity(0.52)))
            ChartStyle.curve(line,in:&ctx,breaks:series.breaks)
            if let zero {
                let bound=max(1,series.battery.suffix(visible).compactMap{$0}.filter{$0.isFinite}.map(abs).max() ?? 0)
                let signed=series.battery.indices.compactMap { i -> ChartStyle.Bucket? in
                    guard let n=series.battery[i],n.isFinite else {return nil}
                    let v=min(bound,max(-bound,n))
                    return .init(x:x(i),lo:v,hi:v)
                }
                ChartStyle.signed(&ctx,columns:signed,width:width,zero:zero,scale:max(1,size.height-zero-1)/bound)
            }
        }
    }
}

struct QuickView:View {
    @ObservedObject var m:Monitor
    var open:(SectionID)->Void
    @State private var editing=false
    private func showDetail(_ metric:LensValue) {
        m.prepareDetail(for:metric)
        open(metric.page)
    }
    var body:some View {
        let layout=m.layout(m.quickTab)
        VStack(spacing:0) {
            HStack(spacing:20) {
                HStack(spacing:20) {
                    ForEach(0..<2,id:\.self){ i in
                        Button {m.quickTab=i} label:{
                            Text(wl(i==0 ? "系统":"电源")).font(.system(size:14,weight:.semibold))
                                .foregroundStyle(m.quickTab==i ? Color.ink:.muted)
                                .frame(width:42,height:44)
                        }.buttonStyle(.plain).accessibilityAddTraits(m.quickTab==i ? .isSelected : [])
                    }
                }.overlay(alignment:.bottom) {
                    SelectionHighlight(index:m.quickTab, count:2, spacing:20, radius:1.5, tint:.jade).frame(height:3)
                }
                Spacer()
                Button {editing.toggle()} label:{Label(wl(editing ? "完成":"自定义"),systemImage:editing ? "checkmark.circle.fill":"slider.horizontal.3")
                    .font(.system(size:12,weight:.medium)).foregroundStyle(Color.jade)}
                    .buttonStyle(.plain)
            }.padding(.horizontal,20)
            Divider()
            if editing {
                LensEditor(m:m).padding(16).frame(maxHeight:.infinity)
            } else {
                VStack(spacing:14){
                    HStack(spacing:6) {
                        ForEach(0..<3,id:\.self){i in
                            let v=layout.slots[i]
                            Button {showDetail(v)} label:{
                                VStack(spacing:7) {
                                    Text(wl(v.show(m))).font(.system(size:23,weight:.semibold,design:.rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
                                    Text(wl(v.rawValue)).font(.system(size:12)).foregroundStyle(Color.muted)
                                }.frame(maxWidth:.infinity).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.frame(height:68)
                    Divider()
                    HStack(spacing:8){
                        Image(systemName:m.quickTab==0 ? "internaldrive":"powerplug").foregroundStyle(Color.muted)
                        if m.quickTab==0 {
                            let pool=m.internalDrive?.pools.first
                            Text(wl("可用 "+diskSize(pool?.free)+" / "+diskSize(pool?.size))).lineLimit(1).minimumScaleFactor(0.75)
                        } else {Text(wl(m.systemOnly ? "系统供电":m.latest?.adapterTitle ?? "未连接电源")).lineLimit(1).minimumScaleFactor(0.75)}
                        Spacer()
                        Button(wl(m.quickTab==0 ? "硬盘详情":"接口详情")){
                            if m.quickTab==0 {
                                showDetail(.disk)
                            } else {
                                if let port=m.inputPort {m.choosePort(port.id)}
                                m.detailTab=0
                                open(.ports)
                            }
                        }
                            .buttonStyle(.plain).foregroundStyle(Color.blueInk)
                    }.font(.system(size:12.5,weight:.medium))
                    VStack(spacing:6) {
                        HStack(spacing:12){
                            ForEach(0..<2,id:\.self) {i in
                                let metric=layout.graph.measures[i]
                                HStack(spacing:4){
                                    Image(systemName:metric.icon).font(.system(size:11,weight:.bold))
                                    Text(wl(metric.show(m))).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                                }.foregroundStyle(i==0 ? Color.blueInk:.lilac).help(wl(metric.rawValue+" · "+(i==0 ? "蓝柱":"紫线")))
                            }
                            Spacer(minLength:0)
                            Button(wl(layout.graph == .network ? "网络测速":layout.graph.rawValue)){
                                if layout.graph == .network {m.netTab=2;open(.network)}
                                else {showDetail(layout.graph.measures[0])}
                            }
                                .buttonStyle(.plain).foregroundStyle(Color.blueInk)
                        }.font(.system(size:12.5,weight:.medium))
                        TwinPlot(series:layout.graph.series(m)).id(layout.graph).frame(height:70)
                            .help(wl(layout.graph.legend(m.systemOnly)))
                    }
                    ForEach(0..<2,id:\.self){row in
                        HStack(spacing:10) {
                            ForEach(0..<2,id:\.self){col in
                                let v=layout.slots[3+2*row+col]
                                Button {showDetail(v)} label:{
                                    VStack(alignment:.leading,spacing:6){
                                        Label(wl(v.rawValue),systemImage:v.icon).font(.system(size:12,weight:.medium)).foregroundStyle(Color.muted)
                                        HStack {
                                            Text(wl(v.show(m))).font(.system(size:17,weight:.semibold,design:.rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                                            Spacer()
                                            Image(systemName:"chevron.right").font(.caption2).foregroundStyle(Color.muted)
                                        }
                                    }.padding(.horizontal,12).frame(maxWidth:.infinity).frame(height:63)
                                        .background(Color.page.opacity(0.86),in:RoundedRectangle(cornerRadius:11))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }.padding(.horizontal,18).frame(maxHeight:.infinity)
            }
            Divider()
            HStack {
                Button {editing.toggle()} label:{Image(systemName:"gearshape.fill").frame(width:24)}.buttonStyle(.plain).help(wl("自定义菜单栏和面板"))
                Spacer()
                Button(wl("打开 WattLens")){open(.overview)}.frame(width:166).buttonStyle(.bordered)
                Spacer()
                Button {open(.records)} label:{Image(systemName:"clock.arrow.circlepath").frame(width:24)}.buttonStyle(.plain).help(wl("历史与周报"))
            }.font(.system(size:14,weight:.medium)).padding(.horizontal,18).frame(height:50).background(Color.page)
        }.frame(width:QuickPlacement.size.width,height:QuickPlacement.size.height)
            .foregroundStyle(Color.ink).background(Color.panel)
    }
}
struct LensEditor:View {
    @ObservedObject var m:Monitor
    var body:some View {
        let tab=m.quickTab, choices=m.metrics.options
        VStack(alignment:.leading,spacing:9) {
            HStack {Text(wl("菜单栏 · 从左到右")).font(.headline);Spacer()
                Button(wl("恢复默认")){let v=LensConfig();m.config.layouts=v.layouts;m.config.bar=v.bar}
                    .buttonStyle(.plain).foregroundStyle(Color.blueInk)}
            HStack(spacing:5) {
                ForEach(0..<3,id:\.self){i in
                    Picker(wl("菜单栏第 \(i+1) 项"),selection:Binding(get:{m.visibleBar[i]},set:{m.config.bar[i]=$0})){
                        ForEach(["隐藏","双行网速","双行读写"]+choices.map(\.rawValue),id:\.self){s in Text(wl(s)).tag(s)}
                    }.labelsHidden().frame(maxWidth:.infinity)
                }
            }.controlSize(.small)
            Divider()
            Text(wl(m.quickTab==0 ? "系统面板":"电源面板")).font(.headline)
            ForEach(0..<7,id:\.self){ i in
                Picker(selection:Binding(get:{m.layout(tab).slots[i]},set:{m.config.layouts[tab].slots[i]=$0})) {
                    ForEach(choices){v in Text(wl(v.rawValue)).tag(v)}
                } label:{Text(wl(i<3 ? "顶部指标 \(i+1)":"快捷卡片 \(i-2)")).frame(width:104,alignment:.leading).foregroundStyle(Color.muted)}
            }.controlSize(.small)
            Picker(wl("趋势图"),selection:$m.config.layouts[m.quickTab].graph) {
                ForEach(TracePair.allCases){v in Text(wl(v.rawValue)).tag(v)}
            }.controlSize(.small)
            if m.config.layouts[tab].slots != m.layout(tab).slots || m.visibleBar != m.config.bar {
                Note("部分指标暂不可用，已临时替换。原有偏好保留，手动更改后保存。")
            } else {
                Note("修改后自动保存。上方可切换系统与电源面板，分别选择 7 个指标和 1 组趋势图。")
            }
        }.font(.system(size:12))
    }
}
