import SwiftUI

private func temp(_ value:Double?)->String {
    value.map{decimal($0)+" °C"} ?? "—"
}
struct ThermalSample {
    let time:Date
    let value:Double
    let maxGap:Double
    var startsLine=false
}
final class ThermalTrend {
    private(set) var raw:[ThermalSample]=[]
    // Inspect original readings, including those omitted from a dense curve.
    func sample(at date:Date)->ThermalSample? {
        guard let first=raw.first,let last=raw.last,date>=first.time,date<=last.time else {return nil}
        var a=0,b=raw.count
        while a<b {
            let mid=(a+b)/2
            if raw[mid].time<date {a=mid+1} else {b=mid}
        }
        if a==0 {return first}
        let left=raw[a-1],right=raw[a]
        let dl=date.timeIntervalSince(left.time),dr=right.time.timeIntervalSince(date)
        if right.startsLine && min(dl,dr)>0.5 {return nil}
        return dl<dr ? left:right
    }

    var points:[ThermalSample]=[]
    var minT:Double?
    private(set) var peak:ThermalSample?
    var maxT:Double? {peak?.value}
    var average:Double?
    var start:Date
    var end:Date
    init(history:History, zone:HeatZone, seconds:Int) {
        let until=history.rows.last?.time ?? Date()
        let after=until.addingTimeInterval(-Double(seconds))
        end=until
        start=until
        var sum=0.0
        for r in history.rows.reversed() {
            if r.time < after {break}
            guard let n=zone.value(r),n.isFinite else {
                // We are scanning backwards. Start a new line at the next
                // newer valid point, even for a single missing sample.
                if !points.isEmpty {points[points.count-1].startsLine=true}
                continue
            }
            sum+=n
            minT=min(minT ?? n,n)
            points.append(.init(time:r.time,value:n,maxGap:r.gapBefore==true ? 0:r.maxInterval))
            // Scanning newest first keeps the latest occurrence of a tied maximum.
            if n > (maxT ?? -.infinity) {peak=points.last}
        }
        points.reverse()
        start=points.first?.time ?? after
        if !points.isEmpty {average=sum / Double(points.count)}
        // Mark missing intervals before reducing the plot. Keep extrema and
        // both edges of every gap so a reduction never invents continuity.
        var keep=Set<Int>()
        let width=max(1,points.count/350)
        for start in stride(from:0,to:points.count,by:width) {
            let end=min(start+width,points.count)
            var low=start,high=start
            for i in start..<end {
                if points[i].value<points[low].value {low=i}
                if points[i].value>=points[high].value {high=i}
                if i>0,points[i].startsLine || points[i].time.timeIntervalSince(points[i-1].time)>min(points[i].maxGap,points[i-1].maxGap) {
                    points[i].startsLine=true;keep.insert(i-1);keep.insert(i)
                }
            }
            keep.formUnion([start,end-1,low,high])
        }
        raw=points
        if points.count>1600 {points=keep.sorted().map{points[$0]}}
    }
}

private struct HeatScale {
    let trend:ThermalTrend
    let size:CGSize
    let low:Double
    let high:Double
    var elapsed:TimeInterval {max(0.001,trend.end.timeIntervalSince(trend.start))}
    var width:CGFloat {max(1,size.width-77)}
    let top:CGFloat=20
    var height:CGFloat {max(1,size.height-top-23)}
    init(_ trend:ThermalTrend,_ size:CGSize) {
        self.trend=trend
        self.size=size
        low=max(0,floor(((trend.minT ?? 20)-1)/5)*5)
        high=low+4*max(3,ceil(((trend.maxT ?? 40)+1-low)/4))
    }
    func x(_ date:Date)->CGFloat {47+width*date.timeIntervalSince(trend.start)/elapsed}
    func y(_ v:Double)->CGFloat {top+height*(high-v)/(high-low)}
    func date(at x:CGFloat)->Date {trend.start.addingTimeInterval(min(1,max(0,(x-47)/width))*elapsed)}
}

private struct HeatBackdrop:View,Equatable {
    let axis:HeatScale
    static func ==(a:Self,b:Self)->Bool {a.axis.trend === b.axis.trend && a.axis.size==b.axis.size}
    var body:some View {
        Canvas {ctx,size in
            let trend=axis.trend
            let font=Font.system(size:10.5,design:.rounded).monospacedDigit()
            for i in 0...4 {
                let v=axis.low+(axis.high-axis.low)*Double(i)/4
                let y=axis.y(v)
                ChartStyle.guide(&ctx,from:CGPoint(x:38,y:y),to:CGPoint(x:55+axis.width,y:y),baseline:i==0)
                ctx.draw(Text(wl(String(Int(v))+"°")).font(font).foregroundColor(.muted),
                         at:CGPoint(x:32,y:y),anchor:.trailing)
            }
            let ticks=min(6,max(1,trend.raw.count-1))
            for i in 0...ticks {
                let t=trend.start.addingTimeInterval(axis.elapsed*Double(i)/Double(ticks))
                ctx.draw(Text(wl(Dashboard.clock.string(from:t))).font(font).foregroundColor(.muted),
                         at:CGPoint(x:axis.x(t),y:size.height-6))
            }
            let breaks=IndexSet(trend.points.indices.filter{trend.points[$0].startsLine})
            let points=trend.points.map{CGPoint(x:axis.x($0.time),y:axis.y($0.value))}
            ChartStyle.curve(points,in:&ctx,breaks:breaks,weight:2.1,shadeTo:axis.y(axis.low))
            if let peak=trend.peak {
                let p=CGPoint(x:axis.x(peak.time),y:axis.y(peak.value))
                ChartStyle.point(p,in:&ctx,color:.panel,radius:5)
                ChartStyle.point(p,in:&ctx,radius:3.4)
                let label=ctx.resolve(Text(wl(temp(peak.value)))
                    .font(.system(size:11,weight:.semibold,design:.rounded).monospacedDigit())
                    .foregroundColor(.lilac))
                let w=label.measure(in:size).width+8
                let x=min(max(38,p.x-w/2),size.width-w)
                let box=CGRect(x:x,y:p.y-22,width:w,height:16)
                ctx.fill(Path(roundedRect:box,cornerRadius:5),with:.color(.panel))
                ctx.draw(label,at:CGPoint(x:box.midX,y:box.midY))
            }
        }
    }
}

struct HeatGraph:View {
    let trend:ThermalTrend
    @State private var hover:CGFloat?
    @State private var pinned:Date?

    var body:some View {
        GeometryReader {geo in
            let scale=HeatScale(trend,CGSize(width:geo.size.width,height:geo.size.height-24))
            let pin=pinned.flatMap{$0>=trend.start && $0<=trend.end ? $0:nil}
            let time=hover.map(scale.date(at:)) ?? pin
            let sample=time.flatMap(trend.sample(at:))
            VStack(spacing:6) {
                HStack(spacing:7) {
                    PlotLegendMark(column:false)
                    Text(wl("采样温度"))
                    Spacer()
                    if let time {
                        Image(systemName:hover == nil ? "pin.fill":"scope")
                        Text(wl(Dashboard.clock.string(from:sample?.time ?? time)))
                        Text(wl(sample.map{temp($0.value)} ?? "无采样")).fontWeight(.semibold).foregroundStyle(Color.ink)
                    }
                    if pin != nil {
                        Button(wl("取消固定")){pinned=nil}.buttonStyle(.plain).foregroundStyle(Color.blueInk)
                    } else if time==nil {Text(wl("移动查看温度，点按固定"))}
                }.font(.system(size:11.5).monospacedDigit()).foregroundStyle(Color.muted).frame(height:18)
                HeatBackdrop(axis:scale).equatable()
                    .overlay(alignment:.topLeading) {
                        if let time {
                            let top=scale.y(trend.maxT ?? scale.high)-5
                            PlotGuide(x:scale.x(sample?.time ?? time),y:sample.map{scale.y($0.value)-top})
                                .frame(height:scale.y(scale.low)+5-top).offset(y:top)
                        }
                    }
                    .overlay(PlotPointer(preview:{hover=$0},select:{x in
                        guard let t=trend.sample(at:scale.date(at:x))?.time else {return}
                        pinned=pin==t ? nil:t
                    }))
            }
        }.onChange(of:trend.start){start in if let pinned,pinned<start {self.pinned=nil}}
    }
}

private final class ThermalCache {
    private var last:(ObjectIdentifier,UInt64,String,Int,ThermalTrend)?
    func trend(_ history:History,_ zone:HeatZone,_ range:Int)->ThermalTrend {
        if let item=last,item.0==ObjectIdentifier(history),item.1==history.revision,item.2==zone.id,item.3==range {return item.4}
        let t=ThermalTrend(history:history,zone:zone,seconds:range)
        last=(ObjectIdentifier(history),history.revision,zone.id,range,t)
        return t
    }
}
struct HeatWorkspace:View {
    @ObservedObject var m:Monitor
    @State private var cache=ThermalCache()
    private var r:Reading? {m.latest}
    private var groups:[HeatZone] {Hardware.zones.filter{zone in r.flatMap{zone.value($0)} != nil || (zone.id=="graphics" && r?.suspectGPU != nil)}}
    private var selectedZone:HeatZone? {groups.first{$0.id==m.heatZone} ?? groups.first}
    private func band(_ zone:HeatZone)->Color {
        switch zone.id {
        case "performance","efficiency":return .blueInk
        case "graphics","memoryRail":return .lilac
        case "charger","power","pmu":return .orangeInk
        default:return .jade
        }
    }
    private func zoneStrip(_ available:[HeatZone], _ current:HeatZone, _ r:Reading)->some View {
        // Keep the selected zone visible, even when chosen from the overflow menu.
        let visible = available.prefix(6)
        let shown = visible.contains(where:{$0.id==current.id}) ? Array(visible) : Array(visible.dropLast())+[current]
        return HStack(spacing:8) {
            ForEach(shown) { z in
                let on=z.id==current.id
                let tone=band(z)
                Button {m.heatZone=z.id} label:{
                    VStack(alignment:.leading,spacing:6){
                        HStack(spacing:5){
                            Circle().fill(tone).frame(width:6,height:6)
                            Text(wl(z.name)).font(.system(size:11.5,weight:.medium))
                        }.foregroundStyle(on ? tone:Color.muted)
                        Text(wl(temp(z.value(r)))).font(.system(size:15,weight:.semibold,design:.rounded).monospacedDigit())
                            .foregroundStyle(on ? tone:Color.ink)
                    }.lineLimit(1).minimumScaleFactor(0.83).padding(.horizontal,9)
                    .frame(maxWidth:.infinity,alignment:.leading).frame(height:57)
                    .background(on ? tone.opacity(0.09):Color.panel,in:RoundedRectangle(cornerRadius:10))
                    .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(on ? tone:Color.hairline,lineWidth:1))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).help(wl(z.detail))
                    .accessibilityAddTraits(on ? .isSelected:[])
            }
            if available.count > 6 {
                Menu {
                    ForEach(available){ z in
                        Button {
                            m.heatZone=z.id
                        } label:{
                            Label(wl(z.name+"   "+temp(z.value(r))),systemImage:z.id==current.id ? "checkmark":z.icon)
                        }
                    }
                } label:{Text(wl("全部 \(available.count)"))}
                    .fixedSize().accessibilityLabel(wl("全部热区"))
            }
        }
    }

    var body:some View {
        VStack(spacing:11) {
            if let zone=selectedZone,let r {
                zoneStrip(groups,zone,r)
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        let current=zone.value(r)
                        let tone=band(zone)
                        let trend=cache.trend(m.history,zone,m.heatRange)
                        VStack(alignment:.leading,spacing:11) {
                            HStack {
                                Label(wl(zone.name),systemImage:zone.icon).font(.system(size:15,weight:.semibold))
                                Note("\(groups.count) 个区域 · \(r.heatSensors?.count ?? 0) 个测点")
                                Spacer()
                                if let state=r.thermalPressure {
                                    Pill(text:"系统热压力 "+state,tint:state=="正常" ? .jade:.orangeInk)
                                }
                                if zone.estimated {Pill(text:"测点位置推断",tint:.muted)}
                                Text(wl(temp(current))).font(.system(size:23,weight:.bold,design:.rounded).monospacedDigit()).foregroundStyle(tone)
                            }
                            if trend.points.count<2 {
                                Note(trend.points.isEmpty ? "当前范围没有有效温度读数。":"已采集首个读数，等待下一次采样。").frame(maxWidth:.infinity,minHeight:122)
                            } else {HeatGraph(trend:trend).id(zone.id+String(m.heatRange)).frame(height:148).accessibilityElement(children:.contain).accessibilityLabel(wl(zone.name+" 温度趋势")).accessibilityValue(wl("最低 "+temp(trend.minT)+"，最高 "+temp(trend.maxT)))}
                            HStack {
                                Metric(label:"最低",value:temp(trend.minT))
                                Metric(label:"平均",value:temp(trend.average))
                                Metric(label:"最高",value:temp(trend.maxT),color:tone)
                            }
                        }.padding(15).panelStyle()
                        let fans=FanInfo.all(r)
                        if !fans.isEmpty {FanCard(fans:fans)}
                        Card("当前测点","dot.radiowaves.left.and.right") {
                            if fans.isEmpty {Note("系统未提供风扇转速，部分机型没有风扇。")}
                            if zone.id=="graphics",let raw=r.suspectGPU {Note("可疑读数 "+decimal(raw)+" °C · 已保留测点，暂停计入本次趋势。")}
                            Note(Hardware.chip+" · "+zone.detail+" 区域趋势记录每次采样时的最高读数。")
                            let keys=zone.keys.filter{r.heatSensors?[$0] != nil}
                            LazyVGrid(columns:[GridItem(.adaptive(minimum:112),spacing:6)],spacing:5) {
                                ForEach(keys,id:\.self){key in
                                    HStack(spacing:2) {
                                        Text(wl(key)).foregroundStyle(Color.muted).font(.system(size:12,design:.monospaced))
                                        Spacer()
                                        Text(wl(temp(r.heatSensors?[key]))).monospacedDigit().fontWeight(.medium)
                                    }.font(.system(size:12)).lineLimit(1).minimumScaleFactor(0.90).padding(.vertical,5).padding(.horizontal,8)
                                    .background(Color.page.opacity(0.86),in:RoundedRectangle(cornerRadius:7))
                                }
                            }
                        }
                    }.padding(1)
                }
            } else {
                MissingReadingView(title:"尚未读取到硬件温度",systemImage:"thermometer.medium",
                    detail:"部分 Mac 未提供可读的温度传感器。").panelStyle()
            }
        }
    }
}
