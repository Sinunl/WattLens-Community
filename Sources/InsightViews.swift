import SwiftUI

struct ChargeInsight:View {
    let r:Reading, signals:ChargeSignals?
    var diagnosis:SupplyDiagnosis?
    var body:some View {
        let status=signals ?? ChargeSignals(paused:nil,idleCode:nil,slowCode:nil,thermalCounter:nil)
        Card("供电状态 · "+r.segmentFlow.rawValue,"bolt.circle"){
            if let diagnosis {
                FindingView(diagnosis.finding)
                let window=diagnosis.window
                if r.external==true && diagnosis.reason != .stale && window.duration==0 {
                    Note("开始采集本次连接的读数，取得连续样本后显示平均功率。")
                } else if r.external==true && diagnosis.reason != .stale {
                    HStack {
                        Metric(label:"平均输入",value:wlW(window.input))
                        Metric(label:"平均负载",value:wlW(window.load))
                        Metric(label:"平均电池净功率",value:window.battery.map{signedDecimal($0)+" W"} ?? "—")
                        Metric(label:"协商上限",value:wlW(diagnosis.limit))
                    }
                    Note("最近 60 秒同一供电条件下的连续样本，按时间加权。有效输入 "+wlDuration(window.railSeconds)+"，负载 "+wlDuration(window.loadSeconds)+"，电池 "+wlDuration(window.batterySeconds)+"。")
                }
            } else {Text(wl(status.describe(r)))}
            if r.external==true {
                Note(status.evidence+"　·　累计值不能说明当前是否正在限流。")
            }
        }
    }
}
struct HabitView:View {
    let days:[DayLog],period:Int
    var body:some View {
        let h=days.compactMap(\.habits).reduce(into:ChargeHabits()){$0.merge($1)}
        Card("电池保养 · 近 \(period) 天","leaf"){
            if h.valid>0 {
                HStack {
                    Metric(label:"有记录时长",value:wlDuration(h.valid))
                    Metric(label:"接电且电量 ≥ 80%",value:wlDuration(h.high))
                    Metric(label:"其中满电接电",value:wlDuration(h.full))
                    Metric(label:"电量 ≤ 20%",value:wlDuration(h.low))
                }
                if h.withTemp>0 {Text(wl("充电且电池温度 ≥ 35 °C    "+wlDuration(h.warm)+"   /   有温度读数的充电时长    "+wlDuration(h.withTemp))).monospacedDigit()}
                Note("期间监测覆盖 "+pct(min(100,h.valid*100/(Double(period)*86400)))+"   ·   接电占有效时段 "+pct(h.plugged*100/h.valid)+"   ·   ≥ 35 °C 占有效充电时段 "+pct(h.withTemp>0 ? 100*h.warm/h.withTemp:nil))
                if h.valid>=3600 && h.high/h.valid>0.7 {
                    Text(wl("已记录时段里有 "+pct(100*h.high/h.valid)+" 处于高电量接电状态。长期插电使用时，可在系统电池设置中查看优化充电选项。"))
                }
            } else {Note("开始监测后，需连续两次取得供电状态和电量。")}
            Note("与下方趋势共用周期。只累加连续样本两端都符合条件的时间。温度分组仅用于回顾习惯，无法据此预测电池寿命。")
        }
    }
}

struct FanCard:View {
    let fans:[FanInfo]
    func speed(_ n:Double?)->String {n.map{String(Int($0))} ?? "—"}
    var body:some View {
        Card("风扇转速 · rpm","fanblades"){
            ForEach(fans){f in
                HStack(spacing:8){
                    Text(wl("风扇 \(f.id+1)")).frame(width:56,alignment:.leading)
                    Metric(label:"当前",value:speed(f.speed),color:.jade)
                    Metric(label:"目标",value:speed(f.target))
                    Metric(label:"最低",value:speed(f.minimum))
                    Metric(label:"最高",value:speed(f.maximum))
                    Metric(label:"占最高",value:pct(f.percent)).help(wl(f.target.map{"与目标相差 "+signedDecimal(f.speed-$0,places:0)+" rpm"} ?? "未报告目标"))
                }.monospacedDigit()
            }
            if !fans.isEmpty {Note("停转时可以低于最低运行转速。缺失的项目显示为横线。")}
        }
    }
}

struct SleepStateView:View {
    @State private var clues:SleepClues?
    var body:some View {
        Card("当前保持唤醒的进程","desktopcomputer"){
            if let clues {
                names("阻止整机空闲睡眠",clues.system)
                names("阻止显示器休眠",clues.display)
                Note("本页每 10 秒刷新。睡眠通知到达时另存一次进程名。断言可能是暂时的，不能据此认定睡眠期间的耗电来源。")
            } else {Note("尚未取得系统电源断言。")}
        }.task {
            while !Task.isCancelled {
                clues=await Task.detached(priority:.utility){SleepClues.collect()}.value
                try? await Task.sleep(nanoseconds:10_000_000_000)
            }
        }
    }
    func names(_ label:String,_ data:[String])->some View {
        HStack(alignment:.top){Text(wl(label)).foregroundStyle(Color.muted).frame(width:145,alignment:.leading)
            Text(wl(data.isEmpty ? "未观察到":data.joined(separator:"、"))).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)}
    }
}
struct TrendWorkspace:View {
    @ObservedObject var m:Monitor
    @State private var days=7
    @State private var signal=TrendSignal.load
    @State private var plot:TrendPlot?
    @State private var trim=true
    @State private var key=""
    private var version:String {"\(days)-\(signal.id)-\(ObjectIdentifier(m.archive))"}
    var body:some View {
        ScrollView {
            VStack(spacing:12) {
                Card("长期趋势","chart.xyaxis.line"){
                    HStack {
                        FixedOptions(options:[(7,"7 天"),(30,"30 天"),(365,"一年")],value:$days).frame(width:256)
                        Spacer()
                        Picker(wl("指标"),selection:$signal) {
                            ForEach(TrendSignal.allCases.filter{!m.systemOnly || ![.level,.battery,.temperature].contains($0)}) {s in Text(wl(s.title)).tag(s)}
                        }.frame(width:200)
                    }
                    if let plot,key==version {
                        if plot.summary.n>0 {
                            let focused=plot.focused
                            HStack{
                                Note("已记录 "+String(focused.slots.filter{$0.n>0}.count)+" 个时段")
                                Spacer()
                                Toggle(wl("展开有记录的区间"),isOn:$trim).toggleStyle(.switch).controlSize(.small)
                            }
                            TrendChart(data:trim ? focused:plot,signal:signal).id(version+"-"+String(trim))
                        }
                        else {Note("所选时间段内没有这个指标的有效样本。").frame(height:190)}
                    } else {ProgressView().frame(maxWidth:.infinity,minHeight:190)}
                    Note((signal == .battery ? "绿柱为充电区间，橙柱为放电区间。":"蓝柱表示时段内的最低值到最高值。")+"紫线表示平均值，缺测处留空。7 天按 15 分钟、30 天按小时、一年按 12 小时分组，每分钟刷新。")
                }
                let recent=m.journal.recent(days)
                Card("同期能耗 · 按自然日","bolt.circle") {
                    HStack {
                        Metric(label:"有记录天数",value:"\(recent.count) 天")
                        Metric(label:"观察时长",value:wlDuration(recent.reduce(0){$0+$1.active}))
                        Metric(label:"整机用电",value:decimal(recent.reduce(0){$0+$1.load})+" Wh")
                        Metric(label:"提醒",value:"\(recent.reduce(0){$0+$1.alarms}) 次")
                    }
                    Note("升级前的日报继续保留。长期趋势从现有的 24 小时原始记录开始累计。")
                }
            }.padding(1)
        }.task(id:version) {
            let token=version,source=m.archive,period=days,field=signal
            while !Task.isCancelled {
                m.flush()
                let result=await Task.detached(priority:.utility){TrendStore.plot(source,signal:field,days:period)}.value
                guard !Task.isCancelled,token==version else {return}
                plot=result;key=token
                try? await Task.sleep(nanoseconds:60_000_000_000)
            }
        }
    }
}
struct HistoryScale {
    let count:Int
    let low:Double
    let high:Double
    let size:CGSize
    init(_ data:TrendPlot,signal:TrendSignal,size:CGSize) {
        self.size=size
        count=data.slots.count
        let minimum=data.summary.lo,maximum=data.summary.hi
        if signal == .battery {
            let bound=PowerChart.limit(max(abs(minimum),abs(maximum)),minimum:1)
            low = -bound; high=bound
        } else {
            let padding=max(0.2,(maximum-minimum)*0.06)
            low=max(0,minimum-padding)
            high=max(low+0.4,maximum+padding)
        }
    }
    var left:CGFloat {72}
    var width:CGFloat {max(1,size.width-left-11)}
    var pitch:CGFloat {width/CGFloat(max(1,count-1))}
    func x(_ index:Int)->CGFloat {count==1 ? left+width/2:left+CGFloat(index)*pitch}
    func y(_ n:Double)->CGFloat {8+max(1,size.height-16)*(high-n)/(high-low)}
    func index(at x:CGFloat)->Int? {
        guard count>0,x>=left-10,x<=left+width+10 else {return nil}
        if count==1 {return abs(x-self.x(0))<=12 ? 0:nil}
        return max(0,min(count-1,Int(((x-left)/pitch).rounded())))
    }
}

private struct HistoryBackdrop:View {
    let data:TrendPlot
    let signal:TrendSignal
    let axis:HistoryScale
    var body:some View {
        Canvas {ctx,size in
            let signed=signal == .battery
            let digits=axis.high-axis.low<1 ? 2:1
            let font=Font.system(size:10.5,design:.rounded).monospacedDigit()
            for i in 0...4 {
                let value=axis.low+(axis.high-axis.low)*Double(i)/4
                let label=(signed ? signedDecimal(value,places:digits):decimal(value,places:digits))+signal.unit
                let y=axis.y(value)
                ctx.draw(Text(wl(label)).font(font).foregroundColor(.muted),at:CGPoint(x:axis.left-15,y:y),anchor:.trailing)
                ChartStyle.guide(&ctx,from:CGPoint(x:axis.left-9,y:y),to:CGPoint(x:size.width-2,y:y),baseline:value==0)
            }
            // The entire rectangle spans low...high. A constant slot is a
            // short tick at its real value. Never extend a range down to zero.
            let width=max(0.65,min(17,axis.pitch*0.71))
            var ranges=Path(),negative=Path()
            var points=[CGPoint?]()
            for (i,m) in data.slots.enumerated() {
                guard let avg=m.average else {points.append(nil);continue}
                let x=axis.x(i)
                if signed && m.lo<0 {
                    ChartStyle.column(&negative,width:width,x:x,y:axis.y(m.lo),zero:axis.y(min(0,m.hi)))
                }
                if !signed || m.hi>0 || m.lo==0 {
                    ChartStyle.column(&ranges,width:width,x:x,y:axis.y(m.hi),zero:axis.y(signed ? max(0,m.lo):m.lo))
                }
                points.append(CGPoint(x:x,y:axis.y(avg)))
            }
            ctx.fill(ranges,with:.color((signed ? Color.jade:.blueInk).opacity(0.53)))
            ctx.fill(negative,with:.color(.orangeInk.opacity(0.69)))
            ChartStyle.curve(points,in:&ctx,weight:2)
        }
    }
}

struct TrendChart:View {
    let data:TrendPlot,signal:TrendSignal
    @State private var hover:Int?
    @State private var pinned:Date?
    private var fixed:Int? {
        guard let pinned else {return nil}
        let i=(Int(pinned.timeIntervalSince1970)-data.first)/data.step
        return data.slots.indices.contains(i) && data.date(i)==pinned ? i:nil
    }
    func show(_ n:Double?)->String {
        n.map{(signal == .battery ? signedDecimal($0):decimal($0))+signal.unit} ?? "—"
    }
    var body:some View {
        let selected=hover.flatMap{data.slots.indices.contains($0) ? $0:nil} ?? fixed
        let stats=selected.map{data.slots[$0]} ?? data.summary
        HStack {
            Metric(label:selected.map{wlDate(data.date($0))} ?? "有效样本",value:stats.n>0 ? "\(stats.n) 条":"无采样")
            Metric(label:"最低",value:show(stats.n>0 ? stats.lo:nil))
            Metric(label:"平均",value:show(stats.average),color:.lilac)
            Metric(label:"最高",value:show(stats.n>0 ? stats.hi:nil))
        }
        GeometryReader {geo in
            let axis=HistoryScale(data,signal:signal,size:geo.size)
            HistoryBackdrop(data:data,signal:signal,axis:axis)
                .overlay {
                    if let i=selected {PlotGuide(x:axis.x(i),y:stats.average.map(axis.y))}
                }
                .overlay(PlotPointer(preview:{hover=$0.flatMap(axis.index(at:))},select:{x in
                    guard let i=axis.index(at:x),data.slots[i].n>0 else {return}
                    pinned=fixed==i ? nil:data.date(i)
                }))
        }.frame(height:196)
        HStack {
            Text(wl(wlDate(data.date(0))))
            Spacer()
            if fixed != nil {
                Button(wl("取消固定")){pinned=nil}.buttonStyle(.plain).foregroundStyle(Color.blueInk)
            } else {
                Text(wl(data.slots.count>1 ? "移动查看时段，点按固定":"只有一个时段 · 继续采样中"))
            }
            Spacer()
            Text(wl(data.slots.count>1 ? wlDate(data.date(data.slots.count-1)):""))
        }.font(.system(size:11.5).monospacedDigit()).foregroundStyle(Color.muted)
    }
}

struct CapacityHistory:View {
    let days:[DayLog]
    var body:some View {
        let ordered=days.reversed().filter{$0.ratio != nil && $0.cycle != nil}
        if let first=ordered.first,let last=ordered.last {
            Card("容量与循环","arrow.triangle.2.circlepath"){
                if let a=first.cycle,let b=last.cycle,b>=a,last.id>first.id,first.design==last.design {
                    HStack{
                        Metric(label:"期初循环",value:"\(a) 次")
                        Metric(label:"期末循环",value:"\(b) 次")
                        Metric(label:"满充容量比变化",value:capacityDelta([last,first]).map{signedDecimal($0)+" 个百分点"} ?? "—")
                    }
                }
                ForEach([95,90,85,80],id:\.self){limit in
                    if let d=ordered.first(where:{($0.ratio ?? 100)<Double(limit)}) {
                        HStack{
                            Text(wl("容量比低于 \(limit)%")).foregroundStyle(Color.muted)
                            Spacer();Text(wl(d.id.formatted(.dateTime.year().month().day())))
                            Text(wl("·   \(d.cycle ?? 0) 次循环")).frame(width:138,alignment:.trailing)
                        }
                    }
                }
                Note("按所选周期内第一次观察到的日期列出。估算值可能波动，开始记录前的真实跨越时间未知。")
            }
        }
    }
}
