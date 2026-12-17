import SwiftUI

extension CheckState {
    var color:Color {
        switch self {case .ok:return .jade;case .attention:return .orangeInk;case .info:return .blueInk;case .unknown:return .muted}
    }
    var symbol:String {
        switch self {case .ok:return "checkmark.circle.fill";case .attention:return "exclamationmark.triangle.fill";case .info:return "info.circle.fill";case .unknown:return "questionmark.circle"}
    }
}
struct FindingView:View {
    let f:Finding
    init(_ f:Finding){self.f=f}
    var body:some View {
        HStack(alignment:.top,spacing:9) {
            Image(systemName:f.state.symbol).foregroundStyle(f.state.color)
            VStack(alignment:.leading,spacing:5) {
                Text(wl(f.title)).font(.system(size:13,weight:.semibold)).fixedSize(horizontal:false,vertical:true)
                Note(f.advice)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(11)
            .background(f.state.color.opacity(0.075),in:RoundedRectangle(cornerRadius:10))
    }
}

extension CheckItem.Area {
    var title:String {
        switch self {
        case .power:return "充电";case .capacity:return "电池容量";case .thermal:return "温度"
        case .memory:return "内存";case .drive:return "内置盘";case .port:return "接口";case .sleep:return "睡眠"
        }
    }
}
extension Monitor {
    var supply:SupplyDiagnosis {SupplyDiagnosis(history,hw:hardware,now:clock,after:supplySince)}
    var checkup:Checkup {
        let cable=inputPort.flatMap{p in inspections[p.id].map{CableDiagnosis(p,session:$0,book:archive.cables,now:clock)}}
        return Checkup(history:history,hw:hardware,port:cable,pulse:pulse,drive:internalDrive,
            days:journal.days,naps:journal.naps,settings:config.thresholds,since:supplySince,now:clock)
    }
    func showDetail(_ area:CheckItem.Area) {
        showCheckup=false
        switch area {
        case .power,.capacity:batteryTab=0;navigate(to:.battery)
        case .thermal:navigate(to:.heat)
        case .memory:prepareDetail(for:.memory);navigate(to:.performance)
        case .drive:prepareDetail(for:.disk);diskTab=0;navigate(to:.disks)
        case .port:
            let p=hardware.ports.first{$0.active && ($0.warning || $0.liquid==true)} ?? inputPort ?? hardware.ports.first{$0.active}
            if let p {choosePort(p.id);cableTab=0;navigate(to:.cables)}
            else {detailTab=0;navigate(to:.ports)}
        case .sleep:batteryTab=1;navigate(to:.battery)
        }
    }
}
struct CheckupPanel:View {
    @ObservedObject var m:Monitor
    @ObservedObject var storage:DiskMonitor
    var body:some View {
        let data=m.checkup
        VStack(spacing:0) {
            HStack(spacing:12) {
                Label(wl("硬件体检"),systemImage:"stethoscope").font(.system(size:17,weight:.semibold))
                Spacer()
                ReportMenu(m:m,title:"导出体检"){data.report}
                Button(wl("完成")){m.showCheckup=false}.keyboardShortcut(.cancelAction)
            }.padding(18)
            Divider()
            ScrollView {
                VStack(spacing:13) {
                    HStack {
                        VStack(alignment:.leading,spacing:4) {
                            Text(wl(data.summary)).font(.system(size:20,weight:.semibold)).foregroundStyle(data.alerts>0 ? Color.orangeInk:Color.ink)
                            Note("共 \(data.items.count) 项 · \(data.missing) 项数据不足 · "+Dashboard.clock.string(from:data.date))
                        }
                        Spacer()
                        if storage.refreshing {ProgressView().controlSize(.small)}
                        Button {m.refresh();storage.rescan()} label:{Label(wl("重新检测"),systemImage:"arrow.clockwise")}
                            .disabled(storage.refreshing)
                    }
                    VStack(spacing:0) {
                        ForEach(data.items){item in
                            Button {m.showDetail(item.id)} label:{
                                HStack(alignment:.center,spacing:11) {
                                    Image(systemName:item.finding.state.symbol).foregroundStyle(item.finding.state.color).frame(width:18)
                                    Text(wl(item.id.title)).fontWeight(.medium).frame(width:WLStrings.english ? 86:64,alignment:.leading)
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(wl(item.finding.title)).fontWeight(.semibold)
                                        Note(item.finding.advice)
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                    Text(wl(item.detail)).monospacedDigit().foregroundStyle(Color.muted).fixedSize()
                                    Image(systemName:"chevron.right").font(.caption).foregroundStyle(Color.muted)
                                }.padding(.vertical,10).padding(.horizontal,13).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityIdentifier("check."+item.id.rawValue)
                            if item.id != data.items.last?.id {Divider().padding(.leading,40)}
                        }
                    }.panelStyle()
                    Note("依据当前可读传感器、系统状态与本地记录。点击项目查看详情。缺少读数时无法排除故障。")
                }.padding(18)
            }.background(Color.page)
        }.frame(width:674,height:575).background(Color.panel).foregroundStyle(Color.ink)
    }
}

struct SleepPanel:View {
    @ObservedObject var m:Monitor
    @State private var days=7
    var body:some View {
        let threshold=m.config.thresholds.sleepRate
        let report=SleepAnalysis(m.journal.naps,days:days,now:m.clock,threshold:threshold)
        let s=report.current
        Card("睡眠与唤醒","moon.stars") {
            HStack {
                FixedOptions(options:[(7,"近 7 天"),(30,"近 30 天"),(90,"近 90 天")],value:$days).frame(width:230)
                Spacer()
                Note("有效 \(s.eligible) / \(s.all) 次唤醒")
            }
            HStack {
                Metric(label:"两端电池 · 有效时长",value:wlDuration(s.seconds))
                Metric(label:"累计下降 · 百分点",value:s.eligible==0 ? "—":String(s.loss))
                Metric(label:"百分点 / 小时",value:s.rate.map{decimal($0,places:2)} ?? "—")
                Metric(label:"较前期 · 每小时",value:report.change.map{signedDecimal($0,places:2)} ?? "—",color:.blueInk)
            }
            Divider()
            if let n=s.worst,let rate=n.perHour {
                HStack {
                    Pill(text:"掉电偏快 \(s.fast) / \(s.long) 次长睡眠",tint:s.fast>0 ? .orangeInk:.jade)
                    Text(wl("最快 "+decimal(rate,places:2)+" 个百分点 / 小时")).monospacedDigit()
                    Spacer();Note(wlDate(n.start)+" · "+wlDuration(n.elapsed))
                }
            } else {Note("还没有两端均为电池、时长至少 30 分钟的有效记录。")}
            if !s.frequentSignals.isEmpty {
                Text(wl("掉电偏快时多次出现的睡前断言")).fontWeight(.medium)
                Note(s.frequentSignals.prefix(5).map{$0.0+" × "+String($0.1)}.joined(separator:"    ")+"。仅用于排查，不能确定耗电归因。")
            }
            Note("按唤醒时间分组。两端均用电池且至少 5 分钟才计算掉电率，电量上升或缺测的记录不计。两期各满 1 小时才比较。长睡眠提醒阈值为每小时 "+decimal(threshold)+" 个百分点。睡眠中途供电变化和未通知应用的唤醒可能无法识别。")
        }
    }
}


struct CompareSupplies:View {
    let profiles:[ChargerProfile]
    @State private var first:String?
    @State private var second:String?
    private func label(_ p:ChargerProfile)->String {
        (p.rated.map{"\($0) W"} ?? "未报告")+" · "+String(p.id.prefix(6)).uppercased()
    }
    private func gap(_ a:Double?,_ b:Double?,_ unit:String)->String {
        guard let a,let b else {return "—"}
        return signedDecimal(a-b)+unit
    }
    private func row(_ name:String,_ a:String,_ b:String,_ delta:String="—")->some View {
        HStack {
            Text(wl(name)).frame(width:124,alignment:.leading).foregroundStyle(Color.muted)
            Text(wl(a)).frame(maxWidth:.infinity,alignment:.leading)
            Text(wl(b)).frame(maxWidth:.infinity,alignment:.leading)
            Text(wl(delta)).frame(width:100,alignment:.trailing).foregroundStyle(Color.blueInk)
        }.monospacedDigit()
    }
    var body:some View {
        if let a=profiles.first(where:{$0.id==first}) ?? profiles.first,
           let b=profiles.first(where:{$0.id==second && $0.id != a.id}) ?? profiles.first(where:{$0.id != a.id}) {
            let pair=ChargerDiff(a:a,b:b)
            Card("充电器对比","arrow.left.arrow.right"){
                HStack {
                    Picker(wl("A"),selection:Binding(get:{a.id},set:{id in
                        if id==b.id {second=a.id};first=id
                    })){ForEach(profiles){p in Text(wl(label(p))).tag(p.id)}}
                    Button {first=b.id;second=a.id} label:{Image(systemName:"arrow.left.arrow.right")}
                        .help(wl("交换两组"))
                    Picker(wl("B"),selection:Binding(get:{b.id},set:{second=$0})){
                        ForEach(profiles.filter{$0.id != a.id}){p in Text(wl(label(p))).tag(p.id)}
                    }
                }
                row("观测项目","A","B","A − B").fontWeight(.semibold)
                Divider()
                row("有效输入时长",wlDuration(a.seconds),wlDuration(b.seconds),signedDecimal((a.seconds-b.seconds)/60)+" min")
                row("平均输入",wlW(a.mean),wlW(b.mean),pair.meanDelta.map{signedDecimal($0)+" W"} ?? "—")
                row("观测峰值",wlW(a.peak),wlW(b.peak),gap(a.peak,b.peak," W"))
                row("电池最高温度",tempText(a.peakTemp),tempText(b.peakTemp),gap(a.peakTemp,b.peakTemp," °C"))
                row("接口异常增量",String(a.faults),String(b.faults),signedDecimal(Double(a.faults-b.faults),places:0))
                Note("共同档位 \(pair.commonOptions.count) 个 · 共同线缆特征 \(pair.commonCables) 种。"+pair.recommendation)
            }
        } else {Note("记录两种不同的充电器规格后，可在这里选择两组并排比较。")}
    }
}
struct DrivePanel:View {
    let disk:DriveInfo
    let summary:DriveDiagnosis
    var body:some View {
        Card(disk.ssd==true ? "SSD 诊断":"磁盘诊断","internaldrive") {
            FindingView(summary.result)
            if let date=summary.baseline,!summary.reset {
                Note("与近 30 天内同一内置盘最早的有效记录比较 · "+wlDate(date))
                HStack {
                    Metric(label:"新增写入",value:diskSize(summary.written))
                    Metric(label:"耐久度已用变化",value:summary.wear.map{"+\($0) pp"} ?? "—")
                    Metric(label:"新增介质错误",value:summary.errors.map{String($0)} ?? "—")
                    Metric(label:"新增异常关机",value:summary.stops.map{String($0)} ?? "—")
                }
            } else if disk.smart != nil && !summary.reset {
                Note(disk.location==true && disk.healthKey != nil ? "积累同一块盘的跨日记录后显示写入、耐久度与错误增量。":"未匹配到可连续追踪的内置盘。只显示本次读数。")
            }
        }
    }
}

struct RepeatPanel:View {
    let rows:[PowerRun]
    @State private var kind=0
    @State private var chosen=RunSelection()
    private func select(_ title:String,_ index:Int,_ values:[PowerRun])->some View {
        let today=Date()
        return Picker(wl(title),selection:Binding(get:{values[index].id},set:{chosen.select($0,at:index,in:values)})) {
            ForEach(rows){r in Text(r.menuTitle(today:today)).tag(r.id)}
        }.frame(maxWidth:.infinity)
            .help(values[index].fullTitle).accessibilityValue(Text(values[index].fullTitle))
    }
    private func context(_ r:PowerRun)->String {
        let level=r.from.map{"\($0)%"} ?? "—"
        let temp=r.initialTemp.map{decimal($0)+" °C"} ?? "—"
        let load=r.avgLoad.map{decimal($0)+" W"} ?? "—"
        return level+"  ·  "+temp+"  ·  "+load
    }
    var body:some View {
        Card("A → B → A 复测","repeat") {
            Note("同一台 Mac、同一接口，保持负载接近。先测 A，只更换一项测 B，再换回 A。每次测满 60 秒。")
            if rows.count>=3 {
                HStack {
                    FixedOptions(options:[(0,"只换线缆"),(1,"只换充电器")],value:$kind).frame(width:270)
                    Spacer()
                    if chosen.isPinned {Button(wl("使用最近三次")){chosen=RunSelection()}.controlSize(.small)}
                }
                if let values=chosen.resolve(rows,count:3,chronological:true) {
                    HStack {
                        select("A₁",0,values);select("B",1,values);select("A₂",2,values)
                    }
                    let result=Retest(a:values[0],b:values[1],again:values[2],change:kind==0 ? .cable:.charger)
                    FindingView(result.finding)
                    HStack {
                        ForEach(Array(values.enumerated()),id:\.offset){i,r in
                            VStack(alignment:.leading,spacing:5) {
                                Metric(label:["A₁","B","A₂"][i]+" · 净功率",value:r.netW.map{signedDecimal($0,places:2)+" W"} ?? "未记录")
                                Text(context(r)).font(.system(size:11).monospacedDigit()).foregroundStyle(Color.muted)
                                    .lineLimit(1).minimumScaleFactor(0.78)
                            }
                        }
                    }
                    HStack {
                        Note("下行依次为起始电量、起始温度和平均负载。")
                        Spacer()
                        ReportMenu(m:m,title:"导出复测"){result.report}
                    }
                } else {Note("所选记录已过期，请重新选择。")}
            } else {Note("已记录 \(rows.count) / 3 份手动测试。完成三次后可选择记录。")}
        }
    }
    @ObservedObject var m:Monitor
}
