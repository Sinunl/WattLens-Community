import SwiftUI
import UniformTypeIdentifiers

func pct(_ x:Double?)->String {x.map{decimal($0)+"%"} ?? "—"}
func milli(_ v:Int?)->String {v.map{"\($0) mAh"} ?? "—"}
func capacityDelta(_ days:[DayLog])->Double? {
    let values=days.sorted{$0.id<$1.id}.compactMap(\.ratio)
    guard values.count>1,let a=values.first,let b=values.last else {return nil}
    return b-a
}
struct BatteryWorkspace:View {
    @ObservedObject var m:Monitor
    var body:some View {
        VStack(spacing:10){
            ScrollView {
                VStack(spacing:12){
                    switch m.batteryTab {
                    case 1: SleepReview(m:m)
                    case 2: RunList(m:m,manual:false)
                    case 3: RunList(m:m,manual:true)
                    case 4: ProfilesView(m:m)
                    default: HealthReview(m:m)
                    }
                }.padding(1)
            }.id(m.batteryTab)
        }
    }
}

struct HealthReview:View {
    @ObservedObject var m:Monitor
    @State private var period=30
    var body:some View {
        let r=m.latest
        let days=m.journal.recent(period)
        let now=m.journal.current
        let month=m.journal.days.filter{Calendar.current.isDate($0.id,equalTo:Date(),toGranularity:.month)}
        if let r {ChargeInsight(r:r,signals:abs(m.clock.timeIntervalSince(m.hardware.time))<=7 ? m.hardware.charging:nil,diagnosis:m.supply)}
        if r?.external==true {
            HStack {
                Note("只更换一项配件，按 A → B → A 各测 60 秒，核对差异能否重现。")
                Spacer()
                Button(wl("进入供电对比")){m.batteryTab=3}
                    .disabled(m.stale || r?.input==nil)
            }.padding(.horizontal,6)
        }
        Card("电池容量与循环","battery.75"){
            HStack {
                Metric(label:"满充 / 设计容量",value:pct(r?.capacityRatio),color:.jade)
                Metric(label:"满充容量",value:milli(r?.fullCapacity))
                Metric(label:"设计容量",value:milli(r?.design))
                Metric(label:"充放电循环",value:r?.cycles.map{"\($0) 次"} ?? "—")
            }
            Divider()
            HStack {
                Metric(label:"本月容量比变化",value:capacityDelta(month).map{signedDecimal($0)+" 个百分点"} ?? "—")
                Metric(label:"今日平均温度",value:tempText(now.mean))
                Metric(label:"今日最高温度",value:tempText(now.peakBattery))
                Metric(label:"今日放电",value:wh(now.drain))
            }
            Note("按电量计当前满充容量计算，受温度和校准影响，与系统电池健康度可能不同。按天记录最后有效值，观察长期变化。")
        }
        HStack(alignment:.top,spacing:12){
            Card("实际续航观察","clock"){
                let segments=m.archive.usage.filter{$0.connected==false && $0.observed>=5 && $0.outgoing>0 && $0.start>=Date().addingTimeInterval(-7*86400)}
                let secs=segments.reduce(0){$0+$1.observed}
                let energy=segments.reduce(0){$0+$1.outgoing}
                let meaningful=segments.filter{($0.initial ?? -1)-($0.final ?? 101)>=3}
                let dropped=meaningful.reduce(0){$0+max(0,($1.initial ?? 0)-($1.final ?? 0))}
                let duration=meaningful.reduce(0){$0+$1.observed}
                HStack {
                    Metric(label:"电池供电时长",value:wlDuration(secs))
                    Metric(label:"平均放电",value:secs>0 ? wlW(energy*3600/secs):"—")
                }
                Text(wl("推算满电续航    "+(dropped>0 ? wlDuration(duration*100/Double(dropped)):"等待有效放电"))).fontWeight(.medium)
                Note("近 7 天同负载参考。仅用电量下降至少 3 个百分点的放电段推算。")
            }
            Card("电芯一致性","square.stack.3d.up"){
                if let cells=r?.cellsMV,let low=cells.min(),let high=cells.max() {
                    Metric(label:"最大压差",value:"\(high-low) mV")
                    Text(wl(cells.map{String($0)}.joined(separator:"  /  ")+" mV")).monospacedDigit()
                    Note("单体电压受充放电状态、温度和采样时间影响。")
                } else {
                    Metric(label:"电池组电压",value:r?.voltage.map{decimal(Double($0)/1000,places:3)+" V"} ?? "—")
                    Text(wl("单体电压未报告")).fontWeight(.medium)
                    Note("本机本次只提供电池组读数，无法计算实际电芯压差。")
                }
            }
        }
        HabitView(days:days,period:period)
        CapacityHistory(days:days)
        Card("容量与温度趋势","chart.xyaxis.line"){
            HStack{
                FixedOptions(options:[(30,"30 天"),(90,"90 天"),(365,"一年")],value:$period).frame(width:238)
                Spacer()
                Note("按自然日统计   ·   \(days.count) 天有记录")
            }
            if days.count>=2 {
                HStack(spacing:22) {
                    VStack(alignment:.leading){Note("容量比"); MiniPlot(data:days.reversed().map(\.ratio),times:days.reversed().map(\.id),maxGap:36*3600).frame(height:50)}
                    VStack(alignment:.leading){Note("平均电池温度");MiniPlot(data:days.reversed().map(\.mean),times:days.reversed().map(\.id),maxGap:36*3600).frame(height:50)}
                }
                Note("同期变化可用于观察趋势。样本按日期排列，缺测日期留空，两个图独立缩放。")
            } else {Note("已开始记录。第二天起可以对比容量与温度趋势，缺测时间不补算。")}
            let assoc=HeatAssociation(days)
            if let r=assoc.coefficient {
                Note("电池日均温度与满充容量比日变化的相关系数为 "+decimal(r,places:2)+"（\(assoc.count) 组）。短期容量估算会波动，相关性不能确定衰减原因。")
            } else {
                Note("温度关联分析已积累 \(assoc.count) 组有效日变化。至少需要 7 组相邻日期的容量和温度变化，每天至少观察 20 分钟。")
            }
            let buckets=Dictionary(grouping:days){Calendar.current.dateComponents([.year,.month],from:$0.id)}
            let periods=buckets.values.sorted{($0.first?.id ?? .distantPast)>($1.first?.id ?? .distantPast)}
            ForEach(Array(periods.enumerated()),id:\.offset){_,data in
                if let d=data.first {
                    HStack{
                        Text(wl(d.id.formatted(.dateTime.year().month()))).fontWeight(.medium);Spacer()
                        Text(wl("月内容量比变化   "+(capacityDelta(data).map{signedDecimal($0)+" 个百分点"} ?? "待累计")))
                    }.foregroundStyle(Color.muted)
                }
            }
            LazyVStack(spacing:9) {
                ForEach(days){d in
                    HStack {
                        Text(wl(dayName(d.id))).frame(width:120,alignment:.leading)
                        Text(wl(milli(d.full)));Spacer();Text(wl(pct(d.ratio)));Spacer()
                        Text(wl("循环 "+(d.cycle.map{String($0)} ?? "—")));Spacer()
                        Text(wl("平均 "+tempText(d.mean)+"  ·  最高 "+tempText(d.peakBattery)))
                    }.font(.system(size:12)).monospacedDigit()
                }
            }
        }
    }
}
struct SleepReview:View {
    @ObservedObject var m:Monitor
    var body:some View {
        let list=m.journal.naps
        SleepPanel(m:m)
        SleepStateView()
        Card("唤醒记录","clock.arrow.circlepath"){
            if list.isEmpty {Note("保持 WattLens 运行，下一次 Mac 睡眠并唤醒后会自动生成第一条记录。仅关闭显示器不会生成睡眠记录。")}
            ForEach(list.prefix(100)){n in
                HStack {
                    Text(wl(wlDate(n.start)+" → "+wlDate(n.end))).monospacedDigit()
                    Spacer();Pill(text:n.label,tint:n.externalBefore==false ? .jade:.blueInk)
                    Text(wl(wlDuration(n.elapsed)))
                }
                HStack {
                    Text(wl("睡前 "+(n.from.map{"\($0)%"} ?? "—")+"   ·   醒后 "+(n.to.map{"\($0)%"} ?? "—")))
                    Spacer()
                    Text(wl(n.perHour.map{"每小时掉电 "+decimal($0)+" 个百分点"} ?? "不计入掉电率"))
                }.foregroundStyle(Color.muted)
                if let wake=n.wakeSignal {Note("醒后系统报告    "+wake)}
                if let x=n.assertions {
                    Note("睡前整机断言    "+(x.system.isEmpty ? "无":x.system.joined(separator:"、"))+"    ·    显示器    "+(x.display.isEmpty ? "无":x.display.joined(separator:"、")))
                }
                Divider()
            }
            Note("30 分钟内唤醒至少 3 次或长时间睡眠掉电超出设定阈值时，写入异常记录。")
        }
    }
}
extension PowerRun {
    func menuTitle(today:Date)->String {
        let time=start.formatted(.dateTime.hour(.twoDigits(amPM:.omitted)).minute().second().locale(Locale(identifier:"en_GB")))
        let day=Calendar.current.isDate(start,inSameDayAs:today) ? "" : start.formatted(
            .dateTime.month(.twoDigits).day(.twoDigits).locale(Locale(identifier:"en_US")))+" "
        return day+time+"  "+name
    }
    var fullTitle:String {wlDate(start)+"  "+name}
}

struct RunList:View {
    @ObservedObject var m:Monitor
    let manual:Bool
    @State private var name=""
    @State private var reports=RunSelection()
    var body:some View {
        let rows=m.journal.runs.filter{$0.manual==manual}
        let running=manual ? m.journal.test:m.journal.charge
        if manual {
            Card("充电器与线缆对比","cable.connector"){
                HStack {
                    TextField(wl(m.cableLabel ?? "给本次组合命名"),text:$name).textFieldStyle(.roundedBorder).disabled(running != nil)
                    if let run=running {
                        ProgressView(value:min(1,run.elapsed/60)).frame(width:145)
                        Text(wl("\(Int(run.elapsed)) / 60 秒")).monospacedDigit()
                        Button(wl("提前结束")){m.stopTrial()}
                    } else {
                        Button(wl("开始 60 秒测试")){m.beginTrial(name);name=""}.buttonStyle(.borderedProminent).tint(Color.jade)
                            .disabled(m.latest?.external != true || m.latest?.input==nil || m.stale)
                    }
                }
                Note("接入电源后，保持相近的电量与负载，各测试一次。只记录自然用电，不改变系统负载或充电方式。建议给同型号线缆起不同名称。")
            }
        }
        if let running {RunCard(run:running)}
        if manual {RepeatPanel(rows:rows,m:m)}
        if !rows.isEmpty {
            HStack {
                Note("已保存 "+String(rows.count)+" 份报告")
                Spacer()
                Button(wl("导出报告 CSV")) {
                    let panel=NSSavePanel()
                    panel.allowedContentTypes=[.commaSeparatedText]
                    panel.nameFieldStringValue=manual ? "WattLens-Tests.csv":"WattLens-Charging.csv"
                    if panel.runModal() == .OK,let url=panel.url {
                        do {try PowerRun.csv(rows).write(to:url,atomically:true,encoding:.utf8);m.notice="已保存至 "+url.path}
                        catch {m.notice="导出失败 "+error.localizedDescription}
                    }
                }
            }.padding(.horizontal,5)
        }
        if rows.count>=2 {
            Card("对比两份报告","arrow.left.arrow.right"){
                if reports.isPinned {Button(wl("使用最近两份")){reports=RunSelection()}.controlSize(.small)}
                if let pair=reports.resolve(rows,count:2,chronological:false) {
                    let a=pair[0],b=pair[1]
                    HStack(spacing:18){
                        choose("A",rows,pair,0);choose("B",rows,pair,1)
                        ReportMenu(m:m,title:"导出对比"){ShareReport.compare(a,b)}.disabled(a.id==b.id)
                    }
                    if a.id==b.id {Note("请选择两份不同的记录。")}
                    else {
                        HStack {
                            Metric(label:"平均输入差 · A − B",value:difference(a.avgInput,b.avgInput,"W"))
                            Metric(label:"平均电池净功率差",value:difference(a.netW,b.netW,"W"))
                            Metric(label:"电池温升差",value:difference(a.rise,b.rise,"°C"))
                            Metric(label:"整机负载差",value:difference(a.avgLoad,b.avgLoad,"W"))
                        }
                        if a.from==nil || b.from==nil || a.avgLoad==nil || b.avgLoad==nil || a.netW==nil || b.netW==nil {
                            Note("关键条件或带符号电池读数缺失，不能可靠比较充电速度。")
                        } else if abs((a.from ?? 0)-(b.from ?? 0))>10 || abs((a.avgLoad ?? 0)-(b.avgLoad ?? 0))>3 {
                            Note("两次起始电量相差超过 10 个百分点或平均负载相差超过 3 W，建议在相近条件下复测。")
                        }
                    }
                } else {Note("所选记录已过期，请重新选择。")}
            }
        }
        if rows.isEmpty && running==nil {
            Card(manual ? "等待第一份测试报告":"自动充电报告","doc.text"){
                Note(manual ? "接入充电器并开始测试。完成两次后可直接对比输入功率、充电、温升和负载。":"从升级后下一次实际充电开始，自动保存充电曲线、能量、峰值和温度。旧版的分段记录仍在「历史」。")
            }
        }
        LazyVStack(spacing:12){ForEach(rows){x in RunCard(run:x)}}
    }
    func difference(_ a:Double?,_ b:Double?,_ unit:String)->String {
        guard let a,let b else {return "—"}
        return signedDecimal(a-b,places:2)+" "+unit
    }
    func choose(_ label:String,_ rows:[PowerRun],_ pair:[PowerRun],_ index:Int)->some View {
        let today=Date()
        return Picker(wl(label),selection:Binding(get:{pair[index].id},set:{reports.select($0,at:index,in:pair)})){
            ForEach(rows){r in Text(r.menuTitle(today:today)).tag(r.id)}
        }.help(pair[index].fullTitle).accessibilityValue(Text(pair[index].fullTitle))
    }
}
struct RunCard:View {
    let run:PowerRun
    var body:some View {
        let r=run
        VStack(alignment:.leading,spacing:11){
            HStack {
                Text(r.name).font(.headline).lineLimit(1)
                if let w=r.rated {Pill(text:"\(w) W 充电器",tint:.blueInk)}
                Spacer();Text(wl(wlDate(r.start))).foregroundStyle(Color.muted);Pill(text:r.reason ?? "实时记录")
            }
            HStack {
                Metric(label:"记录时长",value:wlDuration(r.elapsed))
                Metric(label:"电量变化",value:(r.from.map{"\($0)%"} ?? "—")+" → "+(r.to.map{"\($0)%"} ?? "—"))
                Metric(label:"累计充入",value:r.span>0 ? decimal(r.stored,places:4)+" Wh":"—",color:.jade)
                Metric(label:"输入能量",value:r.railSpan>0 ? wh(r.incoming):"—")
                Metric(label:"充入占比",value:pct(r.share))
            }
            HStack{
                Metric(label:"输入均值",value:wlW(r.avgInput),color:.blueInk)
                Metric(label:"输入峰值",value:wlW(r.inputPeak))
                Metric(label:"平均充入功率",value:wlW(r.avg))
                Metric(label:"充电峰值",value:r.span>0 ? wlW(r.peak):"—")
                Metric(label:"平均负载",value:wlW(r.avgLoad))
            }
            HStack {
                Metric(label:"电池净变化",value:r.netChange.map{signedDecimal($0,places:4)+" Wh"} ?? "未记录",color:.lilac)
                Metric(label:"平均电池净功率",value:r.netW.map{signedDecimal($0,places:2)+" W"} ?? "未记录")
                Metric(label:"有效电池时长",value:wlDuration(r.span))
                Metric(label:"有效输入时长",value:wlDuration(r.railSpan))
            }
            MiniPlot(data:r.points.map{Optional($0)},mode:r.manual ? .magnitude:.battery).frame(height:49)
            HStack {
                Note(r.manual ? "输入功率走势":"电池净功率 · 绿充橙放")
                Spacer()
                if let low=r.minV,let high=r.maxV {Note("电压峰峰值 "+decimal((high-low)*1000)+" mV")}
                Note("温升 "+(r.rise.map{signedDecimal($0)+" °C"} ?? "—")+"   ·   最高 "+tempText(r.peakTemp)+"   ·   错误增量 \(r.faultCount)")
            }
            Note("累计充入只计正向能量，净变化包含放电。充入占比为电池正向能量占整机直流输入的比例，受整机负载影响，无法单独计算充电器的转换效率。")
        }.padding(17).panelStyle()
    }
}
