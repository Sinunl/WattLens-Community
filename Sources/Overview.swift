import SwiftUI
import AppKit

struct TraceBox:View {
    @ObservedObject var m:Monitor
    let chart:TracePair
    var height:CGFloat=65
    var body:some View {
        let labels=chart.measures.map{$0.show(m)}
        return VStack(alignment:.leading,spacing:11) {
            HStack {
                ForEach(0..<2,id:\.self){i in
                    let v=chart.measures[i]
                    HStack(spacing:6) {
                        PlotLegendMark(column:i==0)
                        Text(wl(v.rawValue)).font(.system(size:12)).foregroundStyle(Color.muted)
                        Text(wl(labels[i])).font(.system(size:13,weight:.semibold,design:.rounded)).monospacedDigit()
                    }.lineLimit(1).minimumScaleFactor(0.75)
                    if i==0 {Spacer(minLength:6)}
                }
            }
            TwinPlot(series:chart.series(m,60)).frame(height:height)
        }
    }
}
struct Overview:View {
    @ObservedObject var m:Monitor
    var body:some View {
        GeometryReader { geo in
            let plotHeight=max(63,min(157,(geo.size.height-438)/2))
            ScrollView {
                VStack(spacing:12) {
                    HStack(spacing:12) {
                        PowerSummary(m:m).frame(width:(geo.size.width-14)*0.405)
                        MachineSummary(m:m)
                    }.frame(height:124)
                    warnings
                    HStack(spacing:12){
                        LiveCard(m:m,chart:.energy,height:plotHeight)
                        LiveCard(m:m,chart:.thermal,height:plotHeight)
                    }
                    HStack(spacing:12){
                        LiveCard(m:m,chart:.network,height:plotHeight)
                        LiveCard(m:m,chart:.disk,height:plotHeight)
                    }
                    shortcuts
                }.padding(1)
            }
        }
    }
    @ViewBuilder private var warnings:some View {
        if let bad=m.hardware.ports.first(where:{$0.active && $0.warning}) {
            Button {m.choosePort(bad.id);m.detailTab=2;m.page = .ports} label:{
                Label(wl(bad.name+"  ·  "+bad.headline+"　查看接口诊断"),systemImage:"exclamationmark.triangle")
                    .foregroundStyle(Color.orangeInk)
            }.buttonStyle(.plain)
        }
        if let screen=m.hardware.screens.first(where:{$0.warning}) {
            Button {m.page = .display} label:{
                Label(wl(screen.name+"  ·  "+screen.result+"　查看显示器"),systemImage:"display").foregroundStyle(Color.orangeInk)
            }.buttonStyle(.plain)
        }
    }
    private var shortcuts:some View {
        let high=m.workloads.filter{$0.watts != nil}.max{($0.watts ?? 0)<($1.watts ?? 0)}
        let port=m.hardware.ports.first{$0.active && !($0.topology ?? []).isEmpty} ?? m.inputPort ?? m.port
        return HStack(spacing:12) {
            Button {m.performanceTab=0;m.page = .performance} label:{
                HStack(spacing:7){
                    Image(systemName:"chart.bar.fill").foregroundStyle(Color.blueInk)
                    Text(wl("CPU 能耗最高")).foregroundStyle(Color.muted)
                    Text(wl(high?.id ?? "采集中")).truncationMode(.middle)
                    Spacer(minLength:1)
                    Text(wl(high?.watts.map{decimal($0,places:2)+" W"} ?? "—")).monospacedDigit().fixedSize()
                    arrow
                }.stripStyle()
            }
            Button {
                if let port {m.choosePort(port.id)}
                m.detailTab=port?.inputRail == true ? 0:1
                m.page = .ports
            } label:{
                HStack(spacing:6) {
                    Image(systemName:"cable.connector").foregroundStyle(Color.jade)
                    Text(wl(port?.name ?? "物理接口"))
                    Spacer(minLength:1)
                    // A unique input rail reuses a system sample from a
                    // different polling cycle. Never present it as a second meter.
                    Text(wl(port?.inputRail == true ? "供电详情" : port?.active == true ? "设备详情":"接口详情"))
                        .foregroundStyle(Color.muted)
                    arrow
                }.stripStyle()
            }.frame(width:216)
            Button {m.recordTab=2;m.page = .records} label:{
                HStack(spacing:8){
                    Image(systemName:"calendar").foregroundStyle(Color.jade)
                    Text(wl("硬件周报"))
                    Spacer()
                    arrow
                }.stripStyle()
            }.frame(width:145)
        }.buttonStyle(.plain).font(.system(size:12.5,weight:.medium)).lineLimit(1)
    }
    private var arrow:some View {Image(systemName:"chevron.right").font(.caption).foregroundStyle(Color.muted)}
}
private extension View {
    func stripStyle()->some View {
        padding(.horizontal,13).frame(maxWidth:.infinity).frame(height:43).panelStyle().contentShape(Rectangle())
    }
}

private struct LiveCard:View {
    @ObservedObject var m:Monitor
    let chart:TracePair
    let height:CGFloat

    private var title:String {
        switch chart {
        case .energy: return m.systemOnly ? "系统供电":"功率走势"
        case .thermal: return "温度与散热"
        case .network: return "网络吞吐"
        case .disk: return "内置硬盘"
        case .chip: return "芯片负载"
        }
    }
    private var fields:[(String,LensValue)] {
        switch chart {
        case .energy: return m.systemOnly ? [("CPU 估算",.cpuW),("GPU",.gpuW)] : [("容量比",.health),("循环",.cycles)]
        case .thermal:
            let items:[(String,LensValue)]=[("风扇",.fan),("电池",.batteryTemp),("SSD",.ssdTemp)]
            return items.filter{m.metrics.supports($0.1)}
        case .network: return [("今日上传",.upTotal),("下载",.downTotal)]
        case .disk: return [("今日写入",.today),("耐久已用",.wear)]
        case .chip: return [("CPU",.cpu),("GPU",.gpu)]
        }
    }
    private var link:String {
        switch chart {
        case .energy:return m.systemOnly ? "电源详情":"电池健康"
        case .thermal:return "热区详情"
        case .network:return "网络测速"
        case .disk:return "外置盘记录"
        case .chip:return "应用排行"
        }
    }
    private func open(_ more:Bool) {
        switch chart {
        case .energy:
            if more && !m.systemOnly {m.batteryTab=0;m.page = .battery}
            else {m.page = .home}
        case .thermal:m.page = .heat
        case .network:m.netTab=more ? 2:0;m.page = .network
        case .disk:
            if more {m.diskTab=3;m.page = .disks}
            else {m.openInternalDrive()}
        case .chip:m.performanceTab=0;m.page = .performance
        }
    }
    private func legend(_ value:LensValue)->some View {
        let name:String
        switch value {
        case .cpuTemp: name="CPU"
        case .gpuTemp: name="GPU"
        case .input: name=m.latest?.external == false ? "外接已断开":"外接"
        case .power: name="整机"
        case .read: name="读取"
        case .write: name="写入"
        case .up: name="↑"
        case .down: name="↓"
        default: name=value.rawValue
        }
        let reading=value.show(m)
        return HStack(spacing:4) {
            PlotLegendMark(column:value==chart.measures[0]).opacity(reading=="—" ? 0.4:1)
            Text(wl(name)).foregroundStyle(Color.muted)
            if value != .input || m.latest?.external != false {
                Text(wl(reading)).fontWeight(.semibold).monospacedDigit()
            }
        }.font(.system(size:12)).help(wl(value.rawValue+"  "+reading))
    }

    private func trace(_ series:TraceSeries)->some View {
        let count=series.count
        let valid=series.hasFirst || series.hasSecond || series.hasBattery
        return VStack(spacing:4) {
            TwinPlot(series:series).frame(height:height)
                .overlay {
                    if count<2 || !valid {
                        Text(wl(!valid && count>=2 ? "当前没有有效读数":"等待下一次采样"))
                            .font(.system(size:12)).foregroundStyle(Color.muted)
                            .padding(.horizontal,10).padding(.vertical,4).background(Color.panel,in:Capsule())
                    }
                }
            HStack {
                if let start=series.start {
                    Text(wl(count>=13 ? Dashboard.clock.string(from:start) : "已采集 "+String(count)+" 次"))
                    Spacer()
                    if let w=series.battery.last ?? nil {
                        Text(wl("电池 "+signedDecimal(w)+" W")).foregroundStyle(w<0 ? Color.orangeInk:.jade)
                        Spacer()
                    }
                    Text(wl(Dashboard.clock.string(from:Date(timeIntervalSinceReferenceDate:series.end))))
                }
            }.font(.system(size:10.5,design:.rounded).monospacedDigit())
                .frame(height:13).foregroundStyle(Color.muted)
        }
    }

    var body:some View {
        let series=chart.series(m,60)
        let metrics=chart.measures
        return VStack(spacing:9) {
            Button {open(false)} label:{
                VStack(spacing:9) {
                    HStack(spacing:8) {
                        Label(wl(title),systemImage:metrics[0].page.icon)
                            .font(.system(size:14,weight:.semibold))
                        Spacer(minLength:0)
                        if series.hasFirst {legend(metrics[0])}
                        if series.hasSecond {legend(metrics[1])}
                    }.frame(height:20)
                    trace(series)
                }.contentShape(Rectangle())
            }.help(wl(chart.legend(m.systemOnly)+"。查看"+title+"详情 · 显示最近 "+String(series.count)+" 次采样，缺测时断开"))
            Divider()
            HStack(spacing:chart == .thermal ? 6:10) {
                ForEach(fields.indices,id:\.self) { i in
                    let item=fields[i]
                    HStack(spacing:4) {
                        Text(wl(item.0)).foregroundStyle(Color.muted)
                        Text(wl(item.1.show(m))).fontWeight(.medium).monospacedDigit()
                    }
                }
                Spacer(minLength:0)
                Button {open(true)} label:{
                    HStack(spacing:3) {Text(wl(link));Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold))}
                        .foregroundStyle(Color.blueInk).contentShape(Rectangle())
                }.fixedSize()
            }.font(.system(size:12)).frame(height:19)
        }.lineLimit(1).minimumScaleFactor(0.82).buttonStyle(.plain)
            .padding(14).frame(maxWidth:.infinity).panelStyle()
    }
}

enum Ranking:Int,CaseIterable,Identifiable {
    case energy,cpu,gpu,memory,write,read,totalWrite,totalEnergy
    var id:Int {rawValue}
    var name:String {["CPU 能耗","CPU 占用","GPU 活动","内存","写入速度","读取速度","今日写入","今日 CPU 能耗"][rawValue]}
    func sample(_ x:Workload)->Double? {
        switch self {
        case .energy:return x.watts
        case .cpu:return x.cpu
        case .gpu:return x.gpu
        case .memory:return x.memory
        case .write:return x.writes
        case .read:return x.reads
        default:return nil
        }
    }
    func fmt(_ n:Double)->String {
        switch self {
        case .energy:return decimal(n,places:3)+" W"
        case .cpu,.gpu:return decimal(n)+"%"
        case .memory:return memorySize(n)
        case .totalWrite:return diskSize(n)
        case .write,.read:return diskSize(n,rate:true)
        case .totalEnergy:return decimal(n,places:4)+" Wh"
        }
    }
}
struct AppRanking:View {
    @ObservedObject var m:Monitor
    @State var metric=Ranking.energy
    @State private var expanded:String?
    @State private var search=""
    var rows:[(String,Double)] {
        let vals:[(String,Double)]
        if metric == .totalWrite {vals=m.writes.map{($0.key,$0.value)}}
        else if metric == .totalEnergy {vals=m.energy.map{($0.key,$0.value)}}
        else {vals=m.workloads.compactMap{x in metric.sample(x).map{(x.id,$0)}}}
        return vals.filter{$0.1>0 && (search.isEmpty || $0.0.localizedCaseInsensitiveContains(search))}
            .sorted{$0.1==$1.1 ? $0.0<$1.0:$0.1>$1.1}
    }
    var body:some View {
        let list=rows,peak=list.first?.1 ?? 1
        Card("应用与进程排行","chart.bar.xaxis"){
            HStack(spacing:14){
                Picker(wl("排序"),selection:$metric){ForEach(Ranking.allCases){x in Text(wl(x.name)).tag(x)}}.frame(width:195)
                TextField(wl("搜索应用或进程"),text:$search).textFieldStyle(.roundedBorder).frame(maxWidth:235)
                Spacer()
                Note("可读 \(m.pulse.n) 个进程")
            }
            if let app=m.workloads.first(where:{$0.members.contains{$0.id==getpid()}}),let own=app.members.first(where:{$0.id==getpid()}) {
                HStack {
                    Label(wl("WattLens 本身"),systemImage:"waveform.path.ecg").fontWeight(.medium)
                    Spacer()
                    Text(wl("CPU "+pct(own.cpu)+"   ·   "+memorySize(own.memory)+"   ·   "+(own.wakeups.map{decimal($0)+" 次中断唤醒/秒"} ?? "等待第二次采样")))
                }.monospacedDigit().foregroundStyle(Color.muted)
            }
            if metric == .gpu {
                Note("按可读进程的 GPU 活动时间增量计算占比。这里的 100% 代表本次可归属的全部活动，整机 GPU 使用率见上方。")
            } else {
                Note("CPU 能耗为系统归属给可见进程的估计值。100% CPU 代表一个核心。辅助进程尽量按主应用合并，今日累计仅含本次运行，磁盘写入涵盖所有设备。")
            }
            if list.isEmpty {Note(search.isEmpty ? "等待有效的活动增量，未读到的项目不会计为零。":"未找到正在使用该资源的应用。")}
            LazyVStack(spacing:11) {
                ForEach(list.prefix(search.isEmpty ? 30:100),id:\.0){name,value in
                    HStack(spacing:14) {
                        Button {expanded=expanded==name ? nil:name} label:{
                            HStack(spacing:6){
                                Image(systemName:expanded==name ? "chevron.down":"chevron.right").frame(width:12)
                                Text(name).lineLimit(1).truncationMode(.middle)
                            }.frame(width:207,alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(wl("展开进程 · "+name))
                        LevelBar(fraction:value/peak, tint:.blueInk, track:Color.blueInk.opacity(0.09)).frame(height:7)
                        Text(wl(metric.fmt(value))).monospacedDigit().fontWeight(.medium).frame(width:110,alignment:.trailing)
                    }.font(.system(size:13))
                    if expanded==name {
                        if let app=m.workloads.first(where:{$0.id==name}) {
                            ProcessTable(members:app.members)
                        } else {Note("累计记录仍在，当前未观察到此进程。")}
                    }
                }
            }
        }
    }
}
struct ProcessTable:View {
    let members:[ProcessLine]
    var body:some View {
        VStack(spacing:7){
            ForEach(members.sorted{$0.id<$1.id}){p in
                HStack {
                    Text(wl(p.label)).lineLimit(1).truncationMode(.middle).frame(maxWidth:.infinity,alignment:.leading)
                    Text(wl("PID \(String(p.id))  ·  父 \(String(p.parent))")).frame(width:160)
                    Text(wl("CPU "+pct(p.cpu))).frame(width:95)
                    Text(wl(memorySize(p.memory))).frame(width:88)
                    Text(wl(p.start.map{wlDate($0)} ?? "启动时间未知")).help(wl("系统报告的启动时间"))
                }
            }
        }.font(.system(size:11.5)).monospacedDigit().padding(10).background(Color.muted.opacity(0.07),in:RoundedRectangle(cornerRadius:9))
    }
}
struct PerformanceWorkspace:View {
    @ObservedObject var m:Monitor
    var tab:Int {m.performanceTab}
    var body:some View {
        let p=m.pulse
        VStack(spacing:10) {
            HStack {
                Label(wl("系统状态"),systemImage:"cpu").font(.system(size:13,weight:.medium)).foregroundStyle(Color.muted)
                Spacer()
                Pill(text:m.journal.lowClock ? "可能热降频":"热压力 "+(m.latest?.thermalPressure ?? "未知"),tint:m.journal.lowClock ? .orangeInk:.jade)
                Pill(text:"内存压力 "+p.pressureLabel,tint:p.pressure==1 ? .jade:.orangeInk)
            }
            ScrollView {
                VStack(spacing:12) {
                    HStack(spacing:16){
                        Metric(label:"CPU 使用率",value:LensValue.cpu.show(m),color:.blueInk)
                        Metric(label:"GPU 使用率",value:LensValue.gpu.show(m),color:.jade)
                        Metric(label:"已用内存",value:memorySize(p.memory))
                        Metric(label:"交换空间",value:memorySize(p.swap))
                    }.padding(17).panelStyle()
                    if tab==0 {AppRanking(m:m)}
                    if tab==1 {
                        Card("硬件功耗","bolt.circle"){
                            HStack {
                                Metric(label:"整机功耗",value:wlW(m.latest?.load),color:.jade)
                                Metric(label:p.cpuW==nil ? "CPU · 可见进程估算":"CPU · 模型",value:wlW(p.cpuW ?? p.appW))
                                Metric(label:"GPU · 模型",value:wlW(p.gpuW))
                                Metric(label:"屏幕背光 · 估算",value:wlW(p.displayW))
                            }
                            HStack {
                                Metric(label:"内存 · 模型",value:wlW(p.memoryW))
                                Metric(label:"神经引擎 · 模型",value:wlW(p.aneW))
                                if !m.systemOnly {Metric(label:"电池净功率",value:wlW(m.latest?.battery))}
                                Metric(label:"输入功率",value:wlW(m.latest?.displayedInput))
                            }
                            Note("整机由 SMC 测量。芯片优先使用系统能耗模型，CPU 缺测时累计可读进程。各项覆盖范围不同，无法直接相加。横线表示缺少有效的独立计数。")
                        }
                        Card("CPU 与 GPU 活动频率","speedometer"){
                            HStack {
                                Metric(label:"GPU · MHz",value:p.gpuMHz.map{decimal($0,places:0)} ?? "—")
                                Metric(label:"性能核 · MHz",value:p.perf.map{decimal($0,places:0)} ?? "—",color:.blueInk)
                                Metric(label:"能效核 · MHz",value:p.efficiency.map{decimal($0,places:0)} ?? "—",color:.lilac)
                                Metric(label:"性能核最高档 · MHz",value:p.maximum.map{decimal($0,places:0)} ?? "—")
                            }
                            TwinPlot(series:TraceSeries(m.trend, limit:90, x:\.perf, y:\.efficiency)).frame(height:70)
                            Note("蓝柱为性能核，紫线为能效核。按各核心非空闲频率档位的停留时间加权。CPU 占用高于 65%、性能核低于最高档的 75% 且系统热压力较高，持续 12 秒才提示可能热降频。")
                        }
                        Card("CPU 与 GPU 使用率","chart.xyaxis.line"){TraceBox(m:m,chart:.chip)}
                    }
                    if tab==2 {
                        Card("内存构成","memorychip") {
                            HStack {
                                Metric(label:"物理内存",value:memorySize(p.total))
                                Metric(label:"固定内存",value:memorySize(p.wired))
                                Metric(label:"已压缩",value:memorySize(p.compressed))
                                Metric(label:"使用率",value:LensValue.memory.show(m),color:.blueInk)
                            }
                            MiniPlot(data:m.trend.map(\.memory),times:m.trend.map(\.time)).frame(height:55)
                            HStack {
                                Metric(label:"Swap 已用",value:memorySize(p.swap))
                                Metric(label:"Swap 当前分配",value:memorySize(p.swapTotal))
                                Metric(label:"换出速度",value:memorySize(p.swapOut,rate:true))
                            }
                            Note("已用内存估算包括不可清除的内部页面、固定内存和压缩器占用。内存趋势按实际读数范围缩放。")
                        }
                        AppRanking(m:m,metric:.memory)
                    }
                }.padding(1)
            }.id(tab)
        }
    }
}
